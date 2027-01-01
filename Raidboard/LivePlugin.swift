// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

@MainActor @Observable
private final class PluginLogin: SSHModel {
    var stage: SSHStage = .connecting
    let port = 443
    weak var owner: LivePlugin?
    private var pending: CheckedContinuation<Data, Error>?

    init(_ owner: LivePlugin) { self.owner = owner }
    func ask(rejected: Bool) async throws -> Data {
        guard owner != nil, !Task.isCancelled else { throw CancellationError() }
        return try await withCheckedThrowingContinuation {
            pending = $0
            stage = .login(rejected: rejected)
        }
    }
    func signIn(password: String) {
        guard let pending else { return }
        self.pending = nil
        stage = .connecting
        pending.resume(returning: Data(password.utf8))
    }
    func close() { owner?.cancelChange() }
    func invalidate() {
        owner = nil
        pending?.resume(throwing: CancellationError())
        pending = nil
    }
    // HTTPS uses the API's verified endpoint. No host or port edits.
    func connect() {}
    func use(port: Int) {}
    func trustHost() {}
}

@MainActor @Observable
final class LivePlugin: PluginModel {
    typealias Read = @Sendable () async throws -> PluginReading
    typealias Write = @Sendable (PluginChange, Data) async throws -> Void
    private(set) var state: PluginStage = .loading
    private(set) var histories = [HistoryPeriod: PluginHistory]()
    private(set) var busy = false
    private(set) var problem: String?
    private var prompt: PluginLogin?
    var signIn: (any SSHModel)? { prompt }
    @ObservationIgnored private var read: Read?
    @ObservationIgnored private var write: Write?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    private let approve: @Sendable () async -> Bool
    private static var unconfirmed: String { String(localized: "The server did not confirm the change. Check the current values before trying again.") }

    init(approve: @escaping @Sendable () async -> Bool = SSHGate.deviceApproval) { self.approve = approve }

    func connect(read: @escaping Read, write: @escaping Write) {
        stop()
        self.read = read
        self.write = write
        reload()
        refresh = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                guard let self else { return }
                self.reload()
            }
        }
    }

    func stop() {
        refresh?.cancel()
        refresh = nil
        cancelChange()
        read = nil
        write = nil
        state = .loading
        histories = [:]
        problem = nil
    }

    fileprivate func cancelChange() {
        work?.cancel()
        work = nil
        prompt?.invalidate()
        prompt = nil
        busy = false
    }

    private func consume(_ result: PluginReading) {
        histories = [:]
        switch result {
        case .state(.absent): state = .missing
        case .state(.needsUpdate): state = .appTooOld
        case .state: state = .unreadable
        case .active(let values):
            let page = values.page(now: Int64(Date().timeIntervalSince1970))
            state = .ready(page)
            if page.works(.history) { histories = values.report.histories }
        }
    }

    func reload() {
        guard let read, !busy else { return }
        busy = true
        problem = nil
        work = Task { [weak self] in
            do {
                let result = try await read()
                guard !Task.isCancelled else { return }
                self?.consume(result)
            } catch {
                guard !Task.isCancelled else { return }
                self?.histories = [:]
                self?.state = error as? ReadFailure == .invalid || error as? ReadFailure == .partial ? .unreadable : .failed
            }
            self?.busy = false
        }
    }

    func load(_ period: HistoryPeriod) { if histories[period] == nil { reload() } }
    func set(_ function: PluginFunction.Kind, on: Bool) { change(.setting(function, on)) }
    func save(_ plan: PlannedAction) { change(.save(plan)) }
    func skip(_ plan: PlannedAction, _ skip: Bool) { change(.skip(plan, skip)) }
    func enable(_ plan: PlannedAction, _ on: Bool) { change(.enable(plan, on)) }
    func remove(_ plan: PlannedAction) { change(.remove(plan)) }

    private func change(_ request: PluginChange.Request) {
        guard !busy, let read, let write, case .ready(let page) = state else { return }
        guard !ToolEnvironment.viewOnly else {
            problem = String(localized: "View only is on. You can turn it off in the settings.")
            return
        }
        guard let change = try? PluginChange(request, page: page) else { problem = Self.unconfirmed; return }
        problem = nil
        busy = true
        let login = PluginLogin(self)
        prompt = login
        work = Task { [weak self, approve] in
            guard await approve(), !Task.isCancelled else {
                if !Task.isCancelled { self?.cancelChange() }
                return
            }
            var rejected = false
            do {
                while true {
                    var bytes = try await login.ask(rejected: rejected)
                    defer { bytes.resetBytes(in: bytes.startIndex..<bytes.endIndex) }
                    try Task.checkCancellation()
                    guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
                    do { try await write(change, bytes); break }
                    catch SSHFailure.rejected { rejected = true }
                }
                try Task.checkCancellation()
                login.invalidate()
                self?.prompt = nil
                // Only reads can repeat, never the action.
                for i in 0..<4 {
                    if i != 0 { try await Task.sleep(for: .seconds(1)) }
                    let result = try await read()
                    try Task.checkCancellation()
                    self?.consume(result)
                    if case .ready(let page) = self?.state, change.confirmed(by: page) {
                        self?.busy = false
                        return
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                // A lost response is ambiguous. Re-read without replaying the POST.
                login.invalidate()
                self?.prompt = nil
                let result = try? await read()
                guard !Task.isCancelled else { return }
                if let result { self?.consume(result) }
                else { self?.histories = [:]; self?.state = .failed }
            }
            self?.problem = Self.unconfirmed
            self?.busy = false
        }
    }
}
