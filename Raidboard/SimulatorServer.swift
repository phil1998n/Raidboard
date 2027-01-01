// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

#if DEBUG && targetEnvironment(simulator)
import Foundation

/// XCUITest-only. No URLSession is created in this mode, including on errors.
enum SimulatorServer {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-RBOfflineServer") }

    private static func rotated(_ host: String) -> Bool {
        host == "rotate.invalid" && ProcessInfo.processInfo.arguments.contains("-RBChangedLeaf")
    }

    private static func fixtureKey(_ host: String) -> String {
        if rotated(host) { return "renewed-test" }
        return host == "vpn.invalid" ? "remote-test" : "synthetic"
    }

    static func probe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        if let local = target.home {
            guard local.origin == "https://192.168.10.12:5443" else { throw ReadFailure.connectionLost }
            let cert = ServerCertificate(endpoint: target, fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"),
                                         expiry: Date(timeIntervalSince1970: 2_208_988_800), system: false)
            guard let expected else { return .review(cert) }
            guard expected == cert else { throw ReadFailure.certificateChanged }
            return .ready(VerifiedServer(certificate: cert, transfer: { request in
                guard request.url == target.url else { throw ReadFailure.identity }
                var copy = request
                copy.url = URL(string: "https://lab.invalid/graphql")
                let response = try await reply(copy)
                return ServerReply(url: target.url, status: response.status, mime: response.mime, data: response.data)
            }))
        }
        guard let host = target.url.host, host.hasSuffix(".invalid") else { throw ReadFailure.invalid }
        if host == "delayed.invalid" { try await Task.sleep(for: .seconds(8)) }
        if host == "mismatch.invalid" { throw ReadFailure.tlsName }
        if host == "unresolved.invalid" { throw ReadFailure.resolution }
        if host == "issuer.invalid" { throw ReadFailure.tlsIssuer }
        if host == "policy.invalid" { throw ReadFailure.tlsPeriod }
        let custom = host == "private.invalid"
        let fingerprint: String
        if rotated(host) { fingerprint = Array(repeating: "CD", count: 32).joined(separator: ":") }
        else if host == "vpn.invalid" { fingerprint = Array(repeating: "AB", count: 32).joined(separator: ":") }
        else { fingerprint = String(repeating: "E9:A5:8B:32:", count: 7) + "AB:B7:67:11" }
        let leaf = ServerCertificate(endpoint: target, fingerprint: fingerprint,
                                     expiry: Date(timeIntervalSince1970: 2_208_988_800), system: !custom)
        if custom && expected == nil { return .review(leaf) }
        guard expected == nil || expected == leaf else { throw ReadFailure.certificateChanged }
        let body = host == "html.invalid" ? "<html>" : #"{"data":{"__typename":"Query"}}"#
        try ServerProbe.validate(ServerReply(url: target.url, status: host == "redirect.invalid" ? 307 : 200,
                                             mime: "application/json", data: Data(body.utf8)), for: target)
        return .ready(VerifiedServer(certificate: leaf, transfer: { request in
            if custom { throw ReadFailure.certificateChanged }
            return try await reply(request)
        }))
    }

    actor UpdateFixture {
        private var first = true

        func probe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
            if target.url.host == "oldcheck.invalid" { throw ReadFailure.unavailable }
            if target.url.host == "pulse.invalid", first {
                first = false
                throw ReadFailure.unavailable
            }
            let result = try await SimulatorServer.refreshProbe(target, expected: expected)
            if target.url.host == "parity.invalid", case .ready(let channel) = result {
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    return await self.paritySample(reply)
                }))
            }
            if target.url.host == "lists.invalid", case .ready(let channel) = result {
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    let data = String(decoding: reply.data, as: UTF8.self)
                    if data.contains("Archived event") || data.contains("media") {
                        try await Task.sleep(for: .seconds(4))
                    }
                    return reply
                }))
            }
            if target.url.host == "pages.invalid", case .ready(let channel) = result {
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    return try await self.detailSample(reply, request)
                }))
            }
            if target.url.host == "focus.invalid", case .ready(let channel) = result {
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    let data = String(decoding: reply.data, as: UTF8.self)
                    if data.contains("Lab Guest") { try await Task.sleep(for: .seconds(4)) }
                    let body = data.replacingOccurrences(of: "Lab Guest", with: "Current Guest")
                        .replacingOccurrences(of: "vm:1", with: "vm:2")
                        .replacingOccurrences(of: "docker:1", with: "docker:3")
                        .replacingOccurrences(of: "lab/image:v3", with: "lab/image:v4")
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
                }))
            }
            guard target.url.host == "dashboard.invalid", case .ready(let channel) = result else { return result }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                if let result = try await self.notificationReply(request) { return result }
                if let result = try await self.arrayReply(request) { return result }
                if let result = try await self.vmReply(request) { return result }
                let reply = try await channel.transfer(request)
                guard let body = request.httpBody,
                      let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                      fields["operationName"] as? String == "Network" else { return reply }
                return await self.traffic(reply)
            }))
        }

        private var archived = Set<String>()
        private func notificationReply(_ request: URLRequest) throws -> ServerReply? {
            guard let url = request.url, let body = request.httpBody,
                  let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let op = fields["operationName"] as? String else { return nil }
            let ids = ["n1","n2","n3"]
            let variables = fields["variables"] as? [String: Any]
            let data: [String: Any]
            switch op {
            case "NotificationList":
                let past = variables?["type"] as? String == "ARCHIVE"
                let items = ids.filter { archived.contains($0) == past }.map { id in
                    ["id": id, "title": "Alert " + id, "subject": "Storage", "description": "Lab",
                     "type": past ? "ARCHIVE" : "UNREAD", "importance": "WARNING"]
                }
                data = ["notifications": ["list": items]]
            case "NotificationArchive":
                guard let id = variables?["id"] as? String, ids.contains(id),
                      archived.insert(id).inserted else { throw ReadFailure.invalid }
                data = ["archiveNotification": ["id": id]]
            case "NotificationArchiveAll":
                archived = Set(ids)
                data = ["archiveAll": ["unread": ["total": 0]]]
            default: return nil
            }
            return ServerReply(url: url, status: 200, mime: "application/json",
                               data: try JSONSerialization.data(withJSONObject: ["data": data]))
        }

        private var parityPhase: String?
        private var stopped = false
        private func arrayReply(_ request: URLRequest) throws -> ServerReply? {
            guard let url = request.url, let body = request.httpBody,
                  let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let op = fields["operationName"] as? String else { return nil }
            let variables = fields["variables"] as? [String: String]
            switch op {
            case "Array" where stopped:
                let raw = #"{"data":{"array":{"id":"a1","state":"STOPPED","disks":[{"id":"d3","fsType":"luks:xfs"}],"caches":[],"parities":[{"id":"p1"}],"parityCheckStatus":{"status":"COMPLETED","errors":0}}}}"#
                return ServerReply(url: url, status: 200, mime: "application/json", data: Data(raw.utf8))
            case "Array" where parityPhase != nil:
                let reply = try SimulatorServer.dashboard(url, op: op, variables: nil)
                guard let phase = parityPhase else { throw ReadFailure.invalid }
                let status = #"{"status":"\#(phase)","errors":0,"correcting":false,"date":"2026-01-01T10:00:00.123456789Z"}"#
                let updated = String(decoding: reply.data, as: UTF8.self)
                    .replacingOccurrences(of: #"{"status":"COMPLETED","errors":0}"#, with: status)
                return ServerReply(url: url, status: 200, mime: "application/json", data: Data(updated.utf8))
            case "ParityStart", "ParityPause", "ParityResume", "ParityCancel":
                let field: String
                switch (op, parityPhase) {
                case ("ParityStart", nil) where (fields["variables"] as? [String: Bool])?["correct"] == false:
                    field = "start"; parityPhase = "RUNNING"
                case ("ParityPause", "RUNNING"): field = "pause"; parityPhase = "PAUSED"
                case ("ParityResume", "PAUSED"): field = "resume"; parityPhase = "RUNNING"
                case ("ParityCancel", "RUNNING"): field = "cancel"; parityPhase = "CANCELLED"
                default: throw ReadFailure.invalid
                }
                let raw = #"{"data":{"parityCheck":{"\#(field)":true}}}"#
                return ServerReply(url: url, status: 200, mime: "application/json", data: Data(raw.utf8))
            case "SetArrayState" where variables?["state"] == "STOP": stopped = true
            case "StartEncryptedArray" where variables?["password"] == "fixture-pass": stopped = false
            default: return nil
            }
            let state = stopped ? "STOPPED" : "STARTED"
            let raw = #"{"data":{"array":{"setState":{"id":"a1","state":"\#(state)"}}}}"#
            return ServerReply(url: url, status: 200, mime: "application/json", data: Data(raw.utf8))
        }

        private var vmState = "SHUTOFF"
        private func vmReply(_ request: URLRequest) throws -> ServerReply? {
            guard let url = request.url, let body = request.httpBody,
                  let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let op = fields["operationName"] as? String else { return nil }
            let payload: String
            if op == "VirtualMachines" {
                payload = #""vms":{"domains":[{"id":"vm:1","name":"Lab Guest","state":"\#(vmState)"}]}"#
            } else if let action = VMAction(rawValue: op) {
                guard (fields["variables"] as? [String: String])?["id"] == "vm:1" else { throw ReadFailure.invalid }
                switch action {
                case .start, .resume, .restart: vmState = "RUNNING"
                case .stop, .forceStop: vmState = "SHUTOFF"
                case .pause: vmState = "PAUSED"
                }
                payload = #""vm":{"\#(action.field)":true}"#
            } else { return nil }
            return ServerReply(url: url, status: 200, mime: "application/json", data: Data(#"{"data":{\#(payload)}}"#.utf8))
        }

        private var counts: [String: Int] = [:]

        private func paritySample(_ reply: ServerReply) -> ServerReply {
            let data = String(decoding: reply.data, as: UTF8.self)
            guard data.contains(SimulatorServer.runningCheck) else { return reply }
            counts["parity", default: 0] += 1
            let check = counts["parity"] == 1
                ? #"{"status":"PAUSED","progress":48,"speed":"138.9","correcting":true,"errors":0}"#
                : #"{"status":"FAILED","progress":48,"speed":"138.9","correcting":true,"errors":2,"date":"2026-11-24T11:00:00Z"}"#
            let changed = data.replacingOccurrences(of: SimulatorServer.runningCheck, with: check)
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(changed.utf8))
        }

        // Only a second read of this particular section replaces the target.
        private func detailSample(_ reply: ServerReply, _ request: URLRequest) throws -> ServerReply {
            guard let body = request.httpBody, let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let op = fields["operationName"] as? String else { throw ReadFailure.invalid }
            let kind = (fields["variables"] as? [String: Any])?["type"] as? String
            let key = op + (kind ?? "")
            counts[key, default: 0] += 1
            let replaced = counts[key, default: 0] > 1
            var data = String(decoding: reply.data, as: UTF8.self)
            switch op {
            case "Network":
                data = replaced ? #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#
                    : data.replacingOccurrences(of: "192.0.2.10", with: "192.0.2.11")
            case "Ups":
                data = data.replacingOccurrences(of: "Lab UPS", with: replaced ? "Spare UPS" : "Lab UPS")
                    .replacingOccurrences(of: #""currentPower":90"#, with: #""currentPower":103"#)
            case "NotificationList":
                data = data.replacingOccurrences(of: "Laboratory event", with: "Check array cables")
                    .replacingOccurrences(of: #""n1""#, with: replaced ? #""n9""# : #""n1""#)
            case "Array":
                data = data.replacingOccurrences(of: #""numErrors":"4""#, with: #""numErrors":"7""#)
                    .replacingOccurrences(of: #""d3""#, with: replaced ? #""d9""# : #""d3""#)
            case "Shares":
                data = data.replacingOccurrences(of: "4000000", with: "3000000")
                    .replacingOccurrences(of: #""s3""#, with: replaced ? #""s9""# : #""s3""#)
            default: break
            }
            return ServerReply(url: reply.url, status: reply.status, mime: reply.mime, data: Data(data.utf8))
        }

        private var samples = 0

        private func traffic(_ reply: ServerReply) -> ServerReply {
            samples += 1
            if samples > 3 {
                let denied = #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#
                return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(denied.utf8))
            }
            let received = [420_000, 20_420_000, 50_420_000][samples - 1]
            let sent = [80_000, 5_080_000, 15_080_000][samples - 1]
            let stamp = "2026-12-01T10:00:\(samples * 10)Z"
            let data = String(decoding: reply.data, as: UTF8.self)
                .replacingOccurrences(of: #""bytesReceived":"420000","bytesSent":"80000""#,
                    with: #""bytesReceived":"\#(received)","bytesSent":"\#(sent)","lastUpdated":"\#(stamp)""#)
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(data.utf8))
        }
    }

    // A second snapshot with less free space and revoked VM permissions.
    // The change is scoped to the refresh task, even for the same host as a guest.
    static func refreshProbe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        if target.url.host == "pause.invalid" { try await Task.sleep(for: .seconds(10)) }
        let result = try await probe(target, expected: expected)
        guard target.url.host == "refresh.invalid" || target.url.host == "pulse.invalid",
              case .ready(let channel) = result else { return result }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
            let original = try await channel.transfer(request)
            let body = String(decoding: original.data, as: UTF8.self)
                .replacingOccurrences(of: #",{"resource":"VMS","actions":["READ_ANY"]}"#, with: "")
                .replacingOccurrences(of: #""free":"1953125000","used":"1953125000""#,
                                      with: #""free":"976562500","used":"2929687500""#)
            return ServerReply(url: original.url, status: original.status, mime: original.mime, data: Data(body.utf8))
        }))
    }

    static let noLogAccount = #"""
    {"data":{"me":{"roles":["VIEWER"],"permissions":[
    {"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]},
    {"resource":"DOCKER","actions":["READ_ANY"]},{"resource":"VMS","actions":["READ_ANY"]},
    {"resource":"NETWORK","actions":["READ_ANY"]},{"resource":"SHARE","actions":["READ_ANY"]},
    {"resource":"NOTIFICATIONS","actions":["READ_ANY"]},{"resource":"UPS","actions":["READ_ANY"]}]}}}
    """#

    static func logRefresh(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        guard case .ready(let channel) = try await probe(target, expected: expected) else { throw ReadFailure.tls }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
            try await fixtureReply(request, repeatLogs: true)
        }))
    }

    private static func logReply(_ url: URL, variables: [String: Any]?, refreshed: Bool) async throws -> ServerReply {
        guard let id = variables?["id"] as? String, ["docker:1", "docker:2"].contains(id),
              variables?["tail"] as? Int == 300, variables?.count == 2 else { throw ReadFailure.invalid }
        if url.host == "slowlogs.invalid", id == "docker:1" { try await Task.sleep(for: .seconds(8)) }
        let partial = url.host == "badlogs.invalid" && !refreshed
        let latest = partial ? "PRIVATE" : refreshed ? "Queue cleared" : "Worker online"
        let lines = id == "docker:2" ? [] : [
            ["timestamp": "2027-01-01T10:15:30Z", "message": "Sync completed"],
            ["timestamp": "2027-01-01T10:15:35Z", "message": latest]
        ]
        let page: [String: Any] = ["containerId": id, "lines": lines]
        var payload: [String: Any] = ["data": ["docker": ["id": "docker:lab", "logs": page]]]
        if partial { payload["errors"] = [["message": "PRIVATE"]] }
        return ServerReply(url: url, status: 200, mime: "application/json",
                           data: try JSONSerialization.data(withJSONObject: payload))
    }

    static func reply(_ request: URLRequest) async throws -> ServerReply {
        try await fixtureReply(request, repeatLogs: false)
    }

    private static func fixtureReply(_ request: URLRequest, repeatLogs: Bool) async throws -> ServerReply {
        guard let url = request.url, let host = url.host, host.hasSuffix(".invalid"),
              request.value(forHTTPHeaderField: "x-api-key") == fixtureKey(host),
              let data = request.httpBody, let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = fields["operationName"] as? String else { throw ReadFailure.invalid }
        if host == "slow.invalid" { try await Task.sleep(for: .seconds(8)) }
        if host == "denied.invalid" { throw ReadFailure.denied }
        if ["dashboard.invalid", "focus.invalid", "pages.invalid", "lists.invalid",
            "parity.invalid", "oldcheck.invalid", "noruns.invalid", "badruns.invalid", "longruns.invalid",
            "badsizes.invalid", "slowsizes.invalid", "badlogs.invalid", "slowlogs.invalid", "nologs.invalid"].contains(host) {
            if op == "Me", host == "nologs.invalid" {
                return ServerReply(url: url, status: 200, mime: "application/json", data: Data(noLogAccount.utf8))
            }
            if op == "ContainerLogs" {
                return try await logReply(url, variables: fields["variables"] as? [String: Any], refreshed: repeatLogs)
            }
            if op == "ContainerSizes", host == "slowsizes.invalid" { try await Task.sleep(for: .seconds(8)) }
            if op == "ParityHistory", host == "longruns.invalid" { try await Task.sleep(for: .seconds(8)) }
            return try dashboard(url, op: op, variables: fields["variables"] as? [String: Any])
        }
        let info = #""info":{"id":"info:local","os":{"hostname":"Test Lab"},"versions":{"core":{"unraid":"7.2.0","api":"4.37.5"}}}"#
        let row: String
        switch op {
        case "Identity": row = info
        case "Me":
            row = #""me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]},{"resource":"VMS","actions":["READ_ANY"]}]}"#
        case "System": row = info + #","metrics":{"cpu":{"percentTotal":12.5}}"#
        case "Array" where host == "vpn.invalid":
            row = #""array":{"state":"STARTED","capacity":{"kilobytes":{"total":"3906250000","free":"976562500","used":"2929687500"}},"disks":[],"parities":[],"caches":[],"parityCheckStatus":{"status":"NEVER_RUN"}}"#
        case "Array":
            row = #""array":{"state":"STARTED","capacity":{"kilobytes":{"total":"3906250000","free":"1953125000","used":"1953125000"}},"disks":[],"parities":[],"caches":[],"parityCheckStatus":{"status":"NEVER_RUN"}}"#
        case "VirtualMachines": row = #""vms":{"domains":[{"id":"vm:test","name":"Lab VM","state":"RUNNING"}]}"#
        default: throw ReadFailure.invalid
        }
        return ServerReply(url: url, status: 200, mime: "application/json", data: Data(#"{"data":{\#(row)}}"#.utf8))
    }

    private static let runningCheck = #"{"status":"RUNNING","progress":37,"speed":"138.9","correcting":false,"errors":0}"#

    // Deliberately reuse demo identifiers and names. A real server may return
    // these exact values, but must never acquire demo capabilities through them.
    private static func dashboard(_ url: URL, op: String, variables: [String: Any]?) throws -> ServerReply {
        let info = #""info":{"id":"info:lab","os":{"hostname":"Lab North"},"versions":{"core":{"unraid":"7.3.1","api":"4.37.6"}}}"#
        if StoreSamples.enabled, let row = StoreSamples.row(op) {
            return ServerReply(url: url, status: 200, mime: "application/json", data: Data(#"{"data":{\#(row)}}"#.utf8))
        }
        let row: String
        switch op {
        case "Identity": row = info
        case "Me": row = #""me":{"roles":["ADMIN"]}"#
        case "CheckForUpdates": row = #""refreshDockerDigests":true"#
        case "ContainerRestart" where variables?["id"] as? String == "docker:1":
            row = #""docker":{"restart":{"id":"docker:1"}}"#
        case "System": row = info.replacingOccurrences(of: #""hostname":"Lab North""#, with: #""hostname":"Lab North","uptime":"2026-12-15T00:00:00Z""#) + #","metrics":{"cpu":{"percentTotal":37.5},"memory":{"total":"16000000000","available":"10000000000","percentTotal":37.5}}"#
        case "Array":
            let check = ["parity.invalid", "oldcheck.invalid"].contains(url.host ?? "")
                ? runningCheck : #"{"status":"COMPLETED","errors":0}"#
            row = #"""
            "array":{"id":"a1","state":"STARTED","capacity":{"kilobytes":{"total":"3906250000","used":"976562500","free":"2929687500"}},
            "disks":[{"id":"d3","name":"disk3","fsSize":"3906250000","fsUsed":"976562500","fsFree":"2929687500","numErrors":"4","temp":42,"isSpinning":true}],
            "parities":[{"id":"p1","name":"parity","size":"3906250000","isSpinning":false}],
            "caches":[{"id":"c1","name":"lab-cache","fsSize":"500000000","fsFree":"300000000","fsUsed":"200000000"}],
            "parityCheckStatus":\#(check)}
            """#
        case "Temperatures":
            row = #""metrics":{"temperature":{"sensors":[{"type":"CPU_PACKAGE","current":{"value":51,"unit":"CELSIUS"}}]}}"#
        case "ContainerSizes":
            row = #"""
            "docker":{"id":"docker:lab","containers":[
            {"id":"docker:2","sizeRootFs":null,"sizeRw":null,"sizeLog":"2000000"},
            {"id":"docker:1","sizeRootFs":"1500000000","sizeRw":24000000,"sizeLog":0}]}
            """#
            if url.host == "badsizes.invalid" {
                let partial = #"{"errors":[{"message":"PRIVATE"}],"data":{\#(row)}}"#
                return ServerReply(url: url, status: 200, mime: "application/json", data: Data(partial.utf8))
            }
        case "Containers", "ContainersBasic":
            row = #"""
            "docker":{"containers":[
            {"id":"docker:1","names":["/notes"],"state":"RUNNING","image":"lab/image:v3","isUpdateAvailable":true,
             "autoStart":true,"status":"Up 12 minutes","webUiUrl":"https://notes.invalid/",
             "ports":[{"privatePort":8080,"publicPort":9000,"type":"TCP"}]},
            {"id":"docker:2","names":["/archive"],"state":"EXITED","image":"lab/storage:v2","isUpdateAvailable":false}]}
            """#
        case "VirtualMachines": row = #""vms":{"domains":[{"id":"vm:1","name":"Lab Guest","state":"SHUTOFF"}]}"#
        case "Network":
            row = #"""
            "info":{"id":"info:lab","networkInterfaces":[{"name":"eth2","speed":1000,"ipAddress":"192.0.2.10"},{"name":"docker0","speed":10000}]},
            "metrics":{"network":[{"id":"n1","name":"eth2","operstate":"up","bytesReceived":"420000","bytesSent":"80000"},
            {"id":"n2","name":"docker0","operstate":"up","bytesReceived":"100","bytesSent":"200"}]}
            """#
        case "Ups":
            row = #""upsDevices":[{"name":"Lab UPS","status":"ONLINE","battery":{"chargeLevel":82,"estimatedRuntime":1800},"power":{"loadPercentage":30,"currentPower":90}}]"#
        case "Shares": row = #""shares":[{"id":"s3","name":"media","free":"4000000","used":"2000000","cache":true}]"#
        case "ParityHistory" where url.host == "noruns.invalid":
            let body = #"{"errors":[{"message":"Parity history file not found: /fake","extensions":{"code":"INTERNAL_SERVER_ERROR"}}]}"#
            return ServerReply(url: url, status: 200, mime: "application/json", data: Data(body.utf8))
        case "ParityHistory" where url.host == "badruns.invalid":
            let body = #"{"errors":[{"message":"PRIVATE"}],"data":{"parityHistory":[]}}"#
            return ServerReply(url: url, status: 200, mime: "application/json", data: Data(body.utf8))
        case "ParityHistory":
            row = #"""
            "parityHistory":[
                {"date":"2026-03-15T07:15:00Z","status":"COMPLETED","errors":0,"duration":26000,"speed":"153200000"},
                {"date":"2026-11-24T11:00:00Z","status":"FAILED","errors":2,"duration":3600,"speed":"128.5 MB/s"}]
            """#
        case "NotificationList" where url.host == "lists.invalid" && variables?["type"] as? String == "ARCHIVE":
            row = #""notifications":{"list":[{"id":"a2","title":"Previous alert","subject":"Library","description":"Archived event","type":"ARCHIVE","importance":"INFO"}]}"#
        case "NotificationList":
            row = variables?["type"] as? String == "UNREAD"
                ? #""notifications":{"list":[{"id":"n1","title":"Array alert","subject":"Check disk3","description":"Laboratory event","type":"UNREAD","importance":"ALERT"}]}"#
                : #""notifications":{"list":[]}"#
        default: throw ReadFailure.invalid
        }
        let payload = Data(#"{"data":{\#(row)}}"#.utf8)
        return ServerReply(url: url, status: 200, mime: "application/json", data: payload)
    }
}
#endif
