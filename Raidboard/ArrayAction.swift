// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Deliberately exclude changing progress, speed and temperatures. A different
/// disk set, encryption mode or parity run invalidates the displayed intent.
struct ArrayTarget: Equatable, Sendable {
    private struct Device: Equatable, Sendable {
        let id: String
        let device, fs, status: String?
    }
    let id: String?
    let state, phase: String
    private let disks, pools, parities: [Device]
    private let date: ReadingTimestamp?
    private let correcting: Bool?
    private let consistent: Bool

    init(_ raw: ArrayReply.Storage) {
        func devices(_ values: [ArrayReply.Storage.Drive]) -> [Device] {
            values.filter { $0.status != "DISK_NP" }.map {
                Device(id: $0.id, device: $0.device, fs: $0.fsType, status: $0.status)
            }
        }
        id = raw.id
        state = raw.state
        disks = devices(raw.disks)
        pools = devices(raw.caches)
        parities = devices(raw.parities)
        let check = raw.parityCheckStatus
        phase = check.status
        date = ReadingTimestamp(check.date).flatMap { $0.date <= Date() ? $0 : nil }
        correcting = ["RUNNING", "PAUSED"].contains(check.status) ? check.correcting : nil
        // A broken date on a completed historical check is not an
        // identifier for a current run and must not hide valid readings.
        consistent = (!["RUNNING", "PAUSED"].contains(check.status) || check.date == nil || date != nil) &&
            (check.running != true || ["RUNNING", "PAUSED"].contains(check.status)) &&
            (check.paused != true || check.status == "PAUSED") &&
            !(check.status == "RUNNING" && check.running == false) &&
            !(check.status == "PAUSED" && check.paused == false)
    }

    var encrypted: Bool { (disks + pools + parities).contains { $0.fs?.lowercased().hasPrefix("luks:") == true } }
    var active: Bool { phase == "RUNNING" || phase == "PAUSED" }

    func permits(_ operation: ArrayAction) -> Bool {
        guard consistent, let id, Overview.validIDs([id]),
              Overview.validIDs((disks + pools + parities).map(\.id)) else { return false }
        let inactive = ["NEVER_RUN", "COMPLETED", "CANCELLED", "FAILED"].contains(phase)
        if operation == .start { return state == "STOPPED" && inactive }
        guard state == "STARTED" else { return false }
        if operation == .stop { return active || inactive }
        guard !parities.isEmpty else { return false }
        switch operation {
        case .check, .correct: return inactive
        case .pause: return phase == "RUNNING"
        case .resume: return phase == "PAUSED"
        case .cancel: return active
        default: return false
        }
    }
}

enum ArrayAction: CaseIterable, Sendable {
    case start, stop, check, correct, pause, resume, cancel

    var needsConfirmation: Bool { self != .pause && self != .resume }
    var special: Bool { self == .start || self == .stop }
    var operation: String {
        switch self {
        case .start, .stop: "SetArrayState"
        case .check, .correct: "ParityStart"
        case .pause: "ParityPause"
        case .resume: "ParityResume"
        case .cancel: "ParityCancel"
        }
    }
    var resultField: String {
        switch self {
        case .check, .correct: "start"
        case .pause: "pause"
        case .resume: "resume"
        case .cancel: "cancel"
        case .start, .stop: "setState"
        }
    }

    static func validPassword(_ input: String) -> Bool {
        input.utf8.count <= 4096 && input.utf8.allSatisfy { (32...126).contains($0) }
    }

    func request(_ target: ArrayTarget, endpoint: ServerEndpoint, key: String, password: String) throws -> URLRequest {
        guard endpoint.url.scheme == "https", target.permits(self), Self.validPassword(password),
              password.isEmpty || (self == .start && target.encrypted) else { throw ReadFailure.denied }
        let selection: String
        var variables = [String: Any]()
        var name = operation
        switch self {
        case .start where !password.isEmpty:
            name = "StartEncryptedArray"
            selection = "($password: String!) { array { setState(input: { desiredState: START, decryptionPassword: $password }) { id state } } }"
            variables["password"] = password
        case .start, .stop:
            selection = "($state: ArrayStateInputState!) { array { setState(input: { desiredState: $state }) { id state } } }"
            variables["state"] = self == .start ? "START" : "STOP"
        case .check, .correct:
            selection = "($correct: Boolean!) { parityCheck { start(correct: $correct) } }"
            variables["correct"] = self == .correct
        case .pause, .resume, .cancel:
            selection = "{ parityCheck { \(resultField) } }"
        }
        return try endpoint.graphQL(name, document: "mutation \(name) \(selection)", variables: variables, key: key)
    }

    func validate(_ data: Data, for target: ArrayTarget) throws {
        if special {
            struct Response: Decodable {
                struct Payload: Decodable {
                    struct Container: Decodable {
                        struct State: Decodable { let id, state: String }
                        let setState: State
                    }
                    let array: Container
                }
                let data: Payload
            }
            let result = try JSONDecoder().decode(Response.self, from: data).data.array.setState
            guard result.id == target.id, result.state == (self == .stop ? "STOPPED" : "STARTED") else {
                throw ReadFailure.invalid
            }
        } else {
            // The schema declares JSON, not Boolean. Unknown replies require
            // checking the refreshed status rather than claiming success.
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let fields = payload?["data"] as? [String: Any]
            let parity = fields?["parityCheck"] as? [String: Any]
            let result = parity?[resultField]
            let body = result as? [String: Any]
            guard body?["error"] == nil, let flag = (body?["success"] ?? result) as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue else { throw ReadFailure.invalid }
        }
    }
}

struct StopImpact: Equatable, Sendable {
    let containers: [String]?
    let machines: [String]?

    init(containers: [Overview.Service]?, machines: [Overview.Service]?) {
        self.containers = containers?.filter { $0.state != .stopped }.map(\.id).sorted()
        self.machines = machines?.filter { $0.running || $0.state == .paused }.map(\.id).sorted()
    }

    init(_ value: Overview) {
        self.init(containers: value.dockerAvailable ? value.containers : nil,
                  machines: value.vmsAvailable ? value.machines : nil)
    }
}
