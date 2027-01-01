// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

@MainActor @Observable
final class ServerAccess {
    enum ReadMode { case guest, save(String), enroll, saved, replace, attach, renew(Review) }
    let store: any ProfileStorage
    let automaticEnrollment: Bool
    private(set) var selected: SavedServer?
    private(set) var issue: ProfileIssue?
    private(set) var replacing = false
    private(set) var stored = false

    private let observe: ServerPathWatch.Source?
    private let pathTimeout: Duration
    @ObservationIgnored private var watch: ServerPathWatch?
    /// Reuse the exact verified read's route. Only the access owner stops it.
    var toolsPath: ServerPathWatch? { value != nil && watch?.valid == true ? watch : nil }

    init(store: any ProfileStorage = DeviceKeychain.serverStore,
         observe: ServerPathWatch.Source? = ServerPathWatch.immediate,
         pathTimeout: Duration = .seconds(5), automaticEnrollment: Bool = false) {
        self.automaticEnrollment = automaticEnrollment
        self.store = store
        self.observe = observe
        self.pathTimeout = pathTimeout
    }

    struct OtherAddress: Equatable {
        let id = UUID()
        let profile: SavedServer
        let alternate: Bool
        let origin: String
    }

    private(set) var otherAddress: OtherAddress?

    @ObservationIgnored private var recheckingTrust = false
    private var canSuggest: Bool {
        selected?.alternate != nil && linking == nil && !replacing && renewal == nil &&
        !recheckingTrust && review == nil && issue == nil && failure == nil && !loginFailed
    }

    private func offerOtherAddress() {
        guard let selected, let alternate = selected.alternate else { return }
        otherAddress = OtherAddress(profile: selected, alternate: !usingAlternate,
                                    origin: usingAlternate ? selected.origin : alternate.origin)
    }

    func chooseOther(_ choice: OtherAddress) {
        guard choice == otherAddress, choice.profile == selected else { return }
        do { try choose(choice.profile, alternate: choice.alternate) }
        catch { issue = .from(error) }
    }

    private(set) var usingAlternate = false
    private(set) var linking: SavedServer?

    func choose(_ server: SavedServer, alternate: Bool = false) throws {
        reset()
        endpoint = try server.target(alternate: alternate)
        selected = server
        usingAlternate = alternate
    }

    /// The new target has no saved credential until its own verified read succeeds.
    func prepareAlternate(_ server: SavedServer, target: ServerEndpoint) throws {
        reset()
        guard target.url.scheme == "https", server.alternate == nil,
              try !server.target().sameAuthority(as: target) else { throw ProfileIssue.changed }
        endpoint = target
        linking = server
    }

    func startReplacement() {
        guard selected != nil, renewal == nil, verified != nil, currentPath(), attempt == nil, value == nil, login == nil else { return }
        key = ""
        failure = nil
        issue = nil
        replacing = true
    }

    typealias Probe = @Sendable (ServerEndpoint, ServerCertificate?) async throws -> ProbeResult
    struct Review: Equatable {
        let id = UUID()
        let certificate: ServerCertificate
        let previous: String?

        init(certificate: ServerCertificate, previous: String? = nil) {
            self.certificate = certificate
            self.previous = previous
        }
    }

    private(set) var endpoint: ServerEndpoint?
    private(set) var verified: VerifiedServer?
    private(set) var review: Review?
    private(set) var renewal: Review?
    var value: Overview? { navigation.value }
    private(set) var failure: ReadFailure?
    private(set) var path: UUID? {
        didSet {
            if path == nil {
                watch?.stop()
                watch = nil
            }
        }
    }
    private(set) var attempt: UUID?
    @ObservationIgnored private var pending: Task<Void, Never>?
    var compared = false
    var allowControl = true
    var key = ""
    private(set) var login: ServerLogin?
    private(set) var loginFailed = false
    private(set) var diagnosis: ConnectionDiagnostic?

    @discardableResult
    func beginLogin() -> ServerLogin? {
        guard selected == nil || replacing || renewal != nil, let verified, verified.certificate.endpoint == endpoint, currentPath(), attempt == nil,
              value == nil, login == nil else { return nil }
        key = ""
        failure = nil
        guard let fresh = try? ServerLogin(certificate: verified.certificate, allowControl: allowControl), fresh.valid else {
            clear()
            failure = .tls
            return nil
        }
        loginFailed = false
        diagnosis = nil
        login = fresh
        return fresh
    }

    func endLogin(_ session: ServerLogin, callback: URL?, failed: Bool = false, diagnosis: ConnectionDiagnostic? = nil) {
        guard session.id == login?.id, session.certificate == verified?.certificate, currentPath() else { return }
        login = nil
        key = ""
        loginFailed = failed
        self.diagnosis = failed ? (diagnosis ?? ConnectionDiagnostic(.webTimeout)) : nil
        guard let callback, !failed else { return }
        guard let grant = session.key(from: callback) else {
            loginFailed = true
            self.diagnosis = ConnectionDiagnostic(.webCallback)
            return
        }
        key = grant
        if automaticEnrollment { submit() }
    }


    @discardableResult
    func submit() -> Task<Void, Never>? {
        if let renewal { return read(.renew(renewal)) }
        if linking != nil { return read(.attach) }
        return read(replacing ? .replace : .enroll)
    }

    func select(_ endpoint: ServerEndpoint) {
        reset()
        guard endpoint.url.scheme == "https" else { failure = .invalid; return }
        self.endpoint = endpoint
    }

    func reset() {
        clear()
        allowControl = true
        selected = nil
        linking = nil
        usingAlternate = false
        endpoint = nil
    }

    @ObservationIgnored private var seed = ServerPollPlan()
    private(set) var updates: ServerUpdates?
    private(set) var detail: ServerDetail?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    var checkingArea: Bool { updates?.checkingArea == true }
    var updatesID: UUID? { updates?.id }
    var updating: Bool { updates?.busy == true }
    private(set) var readAt: Date?
    private(set) var stale = false
    private(set) var navigation = ServerNavigation()

    private(set) var admin: AdminRequest?

    /// The owner of the root can keep the last readings on screen.
    @ObservationIgnored var willClear: (@MainActor () -> Void)?
    /// Pages to reopen with the first confirmed reading of the same server.
    @ObservationIgnored var pages: ServerNavigation?

    func beginAdmin(_ page: AdminPage) -> AdminRequest? {
        guard admin == nil, !stale, !checkingArea, canUpdate, detail == nil,
              let run = updates, !run.executing, run.confirmation == nil, !run.viewOnly,
              let path, let watch, watch.valid, let selected, let endpoint,
              let value, page.matches(value), page.url(on: endpoint) != nil else { return nil }
        let request = AdminRequest(access: self, page: page, profile: selected,
                                   endpoint: endpoint, path: path, watch: watch)
        admin = request
        return request
    }

    func endAdmin(_ id: UUID) {
        if admin?.id == id { admin = nil }
    }

    var canUpdate: Bool {
        guard value != nil, let selected, let endpoint, attempt == nil,
              (try? selected.target(alternate: usingAlternate)) == endpoint else { return false }
        return endpoint.url.scheme == "https"
    }

    @discardableResult
    func startUpdates(_ session: UUID, area: DashboardArea = .overview, probe: @escaping Probe) -> Task<Void, Never>? {
        guard session == path, updates == nil, canUpdate, currentPath(),
              let selected, let endpoint, let watch else { return nil }
        let run = ServerUpdates(owner: self, profile: selected, alternate: usingAlternate,
                                endpoint: endpoint, watch: watch, plan: seed, area: area, probe: probe)
        seed = ServerPollPlan()
        updates = run
        closeHiddenLogs(in: area)
        return run.start()
    }

    @discardableResult
    func showArea(_ area: DashboardArea, during run: UUID) -> Task<Void, Never>? {
        guard updatesID == run, currentPath() else { return nil }
        if updates?.area != area { admin?.close() }
        closeHiddenLogs(in: area)
        return updates?.show(area)
    }

    func stopUpdates(_ id: UUID) {
        guard let run = updates, run.id == id else { return }
        seed = run.plan.restarting()
        stale = stale || run.checkingArea || run.plan.suspended || run.plan.stale
        if stale, let detail { closeDetail(detail.id) }
        run.stop()
        updates = nil
        navigation.clearRates()
    }

    func acceptUpdate(_ id: UUID, value next: Overview?, stale: Bool) {
        guard updatesID == id, value != nil, currentPath() else { return }
        if let admin, stale || next.map(admin.page.matches) != true ||
            next?.visibleResources != value?.visibleResources || next?.controlAreas != value?.controlAreas {
            admin.close()
        }
        self.stale = stale
        updates?.revalidate(stale ? nil : next)
        if let detail {
            let replaced: Bool = switch detail.request {
            case .history: next?.parities.map(\.id) != value?.parities.map(\.id)
            case .usage(let item): next?.containers.contains(where: item.sameDetail) != true
            case .logs(let item): next?.canReadLogs != true || next?.containers.contains(where: item.sameDetail) != true
            }
            if stale || replaced || next?.visibleResources != value?.visibleResources {
                closeDetail(detail.id)
            }
        }
        if let next {
            navigation.publish(next)
            stored = false
            if !stale { readAt = Date() }
        } else {
            self.navigation.clearRates()
        }
    }

    /// Another tab leads with other readings. Nothing new was read.
    func showUpdate(_ id: UUID, stale: Bool) {
        guard updatesID == id, value != nil else { return }
        self.stale = stale
        updates?.revalidate(stale ? nil : value)
        if stale, let detail { closeDetail(detail.id) }
    }

    func failUpdate(_ id: UUID, error: Error) {
        guard updatesID == id else { return }
        let suggest = canSuggest
        clear()
        if error is ProfileIssue || error is VaultError { issue = .from(error) }
        else { report(error as? ReadFailure ?? .unavailable, suggest: suggest) }
    }

    private func clear() {
        willClear?()
        admin?.close()
        if let detail { closeDetail(detail.id) }
        if let updatesID { stopUpdates(updatesID) }
        seed = ServerPollPlan()
        readAt = nil
        stale = false
        otherAddress = nil
        recheckingTrust = false
        attempt = nil
        issue = nil
        stored = false
        replacing = false
        pending?.cancel()
        pending = nil
        login = nil
        loginFailed = false
        diagnosis = nil
        path = nil
        key = ""
        compared = false
        verified = nil
        review = nil
        renewal = nil
        navigation.clear()
        navigation = ServerNavigation()
        failure = nil
    }

    func cancel(_ token: UUID) {
        if attempt == token { clear() }
    }

    private func startPath() {
        let id = UUID()
        path = id
        guard let endpoint else { return }
        watch = ServerPathWatch(source: observe ?? ServerPathWatch.device(for: endpoint)) { [weak self] in
            Task { @MainActor [weak self] in self?.networkChanged(id) }
        }
    }

    private func currentPath() -> Bool {
        guard let path else { return false }
        guard watch?.valid == true else {
            networkChanged(path)
            return false
        }
        return true
    }

    func simulatePathChange(_ id: UUID) {
        #if DEBUG && targetEnvironment(simulator)
        guard id == path else { return }
        watch?.signal()
        #endif
    }

    func networkChanged(_ id: UUID) {
        guard id == path else { return }
        let suggest = canSuggest
        let stage: ConnectionDiagnostic.Stage = login != nil ? .pathLogin :
            (verified != nil || value != nil ? .pathRead : .pathCheck)
        clear()
        diagnosis = ConnectionDiagnostic(stage)
        failure = .connectionLost
        if suggest { offerOtherAddress() }
    }

    private func report(_ reason: ReadFailure, suggest: Bool) {
        failure = reason
        if suggest && (reason == .resolution || reason == .connectionLost) { offerOtherAddress() }
    }

    @discardableResult
    func refresh(_ session: UUID, probe: @escaping Probe) -> Task<Void, Never>? {
        guard session == path, value != nil, currentPath(), attempt == nil, let selected,
              let endpoint, (try? selected.target(alternate: usingAlternate)) == endpoint else { return nil }
        if let updates { return updates.request() }
        // Invalidate every open detail before starting the anonymous probe.
        // Never reuse a transfer closure, trust decision or in-memory key.
        clear()
        startPath()
        return begin(expected: nil, probe: probe, refreshing: true)
    }

    @discardableResult
    func check(_ probe: @escaping Probe) -> Task<Void, Never>? {
        guard endpoint != nil, review == nil, attempt == nil, verified == nil, value == nil,
              failure != .certificateChanged else { return nil }
        clear()
        startPath()
        return begin(expected: nil, probe: probe)
    }

    @discardableResult
    func approve(_ prompt: Review, probe: @escaping Probe) -> Task<Void, Never>? {
        guard prompt == review, compared, attempt == nil, currentPath(),
              prompt.certificate.endpoint == endpoint else { return nil }
        review = nil
        compared = false
        guard prompt.certificate.expiry > Date() else { clear(); failure = .tls; return nil }
        failure = nil
        recheckingTrust = true
        return begin(expected: prompt.certificate, probe: probe, changing: prompt.previous == nil ? nil : prompt)
    }

    private func begin(expected: ServerCertificate?, probe: @escaping Probe, refreshing: Bool = false,
                       changing: Review? = nil) -> Task<Void, Never>? {
        guard let endpoint, let watch else { return nil }
        let token = UUID()
        attempt = token
        pending = Task {
            defer { finish(token) }
            do {
                try await watch.wait(for: pathTimeout)
                guard token == attempt else { return }
                var endpoint = endpoint
                if automaticEnrollment, selected == nil, linking == nil, expected == nil {
                    let profiles = try await store.profiles()
                    guard token == attempt, !Task.isCancelled else { return }
                    try watch.requireCurrent()
                    if let match = try SavedServer.registration(at: endpoint, in: profiles) {
                        // Only the canonical saved endpoint may receive its new key.
                        endpoint = match.endpoint
                        self.endpoint = endpoint
                        selected = match.server
                        usingAlternate = match.alternate
                        replacing = true
                    }
                }
                var expected = expected
                var result = try await probe(endpoint, expected)
                guard !Task.isCancelled, token == attempt else { return }
                try watch.requireCurrent()
                if let selected, changing == nil {
                    let certificate: ServerCertificate
                    let systemVerified: Bool
                    switch result {
                    case .review(let leaf): certificate = leaf; systemVerified = false
                    case .ready(let channel): certificate = channel.certificate; systemVerified = true
                    }
                    if !selected.matches(certificate, alternate: usingAlternate) {
                        // Only the first anonymous probe may offer a comparison.
                        // A second change during approval must stop the flow.
                        guard expected == nil, certificate.system == systemVerified,
                              (try? selected.binding(certificate, alternate: usingAlternate)) != nil else {
                            throw ReadFailure.certificateChanged
                        }
                        let previous = usingAlternate ? selected.alternate?.fingerprint : selected.fingerprint
                        await store.discardReading(for: selected, alternate: usingAlternate, after: ReadFailure.certificateChanged)
                        guard !Task.isCancelled, token == attempt else { return }
                        try watch.requireCurrent()
                        replacing = false
                        failure = .certificateChanged
                        review = Review(certificate: certificate, previous: previous)
                        return
                    }
                    // A stored local approval is valid only for this address and
                    // leaf. Recheck both before the vault can ever be opened.
                    if expected == nil, case .review(let leaf) = result,
                       !leaf.system, leaf.expiry > Date() {
                        expected = leaf
                        result = try await probe(endpoint, leaf)
                        guard !Task.isCancelled, token == attempt, self.selected == selected else { return }
                        try watch.requireCurrent()
                    }
                }
                switch result {
                case .review(let leaf):
                    guard expected == nil else { throw ReadFailure.certificateChanged }
                    guard leaf.endpoint == endpoint, !leaf.system, leaf.expiry > Date() else { throw ReadFailure.tls }
                    review = Review(certificate: leaf)
                case .ready(let channel):
                    let leaf = channel.certificate
                    guard leaf.endpoint == endpoint, leaf.expiry > Date() else { throw ReadFailure.tls }
                    if let expected {
                        guard expected == leaf else { throw ReadFailure.certificateChanged }
                    } else if !leaf.system { throw ReadFailure.tls }
                    if let changing {
                        guard let selected, changing.certificate == leaf,
                              (try? selected.binding(leaf, alternate: usingAlternate)) != nil else {
                            throw ReadFailure.certificateChanged
                        }
                        guard try await store.profiles().contains(selected) else { throw ProfileIssue.changed }
                        guard !Task.isCancelled, token == attempt, self.selected == selected else { return }
                        guard leaf.expiry > Date() else { throw ReadFailure.tls }
                        try watch.requireCurrent()
                        renewal = changing
                    }
                    verified = channel
                    // A saved private leaf has already passed both probes.
                    if refreshing {
                        await performRead(.saved, token: token, refreshing: true)
                    }
                }
            } catch {
                guard !Task.isCancelled, token == attempt else { return }
                if let selected {
                    await store.discardReading(for: selected, alternate: usingAlternate,
                                              after: (error as? ConnectionDiagnostic)?.reason ?? error)
                    guard !Task.isCancelled, token == attempt else { return }
                }
                path = nil
                if error is ProfileIssue || error is VaultError { issue = .from(error) }
                else {
                    let detail = error as? ConnectionDiagnostic
                    let reason = detail?.reason ?? error as? ReadFailure ?? .unavailable
                    diagnosis = detail ?? ConnectionDiagnostic(endpoint.home == nil ? .url : .probe, reason)
                    report(reason, suggest: expected == nil && canSuggest)
                }
            }
        }
        return pending
    }

    @discardableResult
    func read(_ mode: ReadMode = .guest) -> Task<Void, Never>? {
        guard let verified, let endpoint, login == nil, attempt == nil, currentPath(), value == nil,
              verified.certificate.endpoint == endpoint else { return nil }
        guard verified.certificate.expiry > Date() else { clear(); failure = .tls; return nil }
        let profile = selected
        if let renewal {
            guard case .renew(let prompt) = mode, prompt == renewal, prompt.certificate == verified.certificate else { return nil }
        } else if profile?.matches(verified.certificate, alternate: usingAlternate) == false {
            clear()
            failure = .certificateChanged
            return nil
        }
        let name: String?
        switch mode {
        case .renew(let prompt):
            guard prompt == renewal, profile != nil, !replacing, !key.isEmpty else { return nil }
            name = nil
        case .attach:
            guard linking != nil, profile == nil, !key.isEmpty else { return nil }
            name = nil
        case .guest, .enroll:
            guard linking == nil, profile == nil, !key.isEmpty else { return nil }
            name = nil
        case .save(let input):
            guard linking == nil, profile == nil, !key.isEmpty else { return nil }
            guard let checked = try? SavedServer.checkedName(input), checked != key else { issue = .name; return nil }
            name = checked
        case .saved:
            guard profile != nil, !replacing, key.isEmpty else { return nil }
            name = nil
        case .replace:
            guard profile != nil, replacing, !key.isEmpty else { return nil }
            name = nil
        }
        let manual = Data(key.utf8)
        key = ""
        loginFailed = false
        diagnosis = nil
        issue = nil
        failure = nil
        let token = UUID()
        attempt = token
        pending = Task {
            defer { finish(token) }
            await performRead(mode, token: token, name: name, manual: manual)
        }
        return pending
    }

    private func performRead(_ mode: ReadMode, token: UUID, name: String? = nil,
                             manual: Data = Data(), refreshing: Bool = false) async {
        guard token == attempt, let watch, let verified, let endpoint, verified.certificate.endpoint == endpoint else { return }
        let profile = selected
        let parent = linking
        let trace = ReadingTrace()
        do {
            try Task.checkCancellation()
            try watch.requireCurrent()
            let secret: Data
            switch mode {
            case .saved:
                guard let profile else { throw ProfileIssue.changed }
                secret = usingAlternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
            case .renew(let prompt):
                guard let profile, renewal == prompt, try await store.profiles().contains(profile) else {
                    throw ProfileIssue.changed
                }
                secret = manual
            case .attach:
                guard let parent, try await store.profiles().contains(parent) else { throw ProfileIssue.changed }
                secret = manual
            case .enroll, .replace:
                let profiles = try await store.profiles()
                let bound = try SavedServer.registration(at: endpoint, in: profiles)
                guard bound?.server == profile, bound?.alternate == (profile == nil ? nil : usingAlternate) else {
                    throw ProfileIssue.changed
                }
                secret = manual
            default:
                secret = manual
            }
            guard !Task.isCancelled, token == attempt, selected == profile else { return }
            try watch.requireCurrent()
            guard verified.certificate.expiry > Date() else { throw ReadFailure.tls }
            let initial = ServerBatch(now: .zero)
            let reader = try ServerReader(endpoint: endpoint, key: secret, expected: (profile ?? parent)?.identity,
                                          batch: initial, trace: trace) { request in
                try watch.requireCurrent()
                guard verified.certificate.expiry > Date() else { throw ReadFailure.tls }
                let reply = try await verified.transfer(request)
                try watch.requireCurrent()
                return reply
            }
            let snapshot = try await reader.snapshot()
            guard !Task.isCancelled, token == attempt, selected == profile else { return }
            try watch.requireCurrent()
            guard verified.certificate.expiry > Date() else { throw ReadFailure.tls }
            var committed: SavedServer?
            if let parent {
                guard case .attach = mode else { throw ProfileIssue.changed }
                committed = try await store.changeAlternate(parent, .attach(verified.certificate, secret))
            } else if case .enroll = mode {
                let profiles = try await store.profiles()
                guard !Task.isCancelled, token == attempt else { return }
                try watch.requireCurrent()
                let label = try SavedServer.suggestedName(snapshot.identity.hostname, among: profiles)
                let entry = try SavedServer(name: label, certificate: verified.certificate, identity: snapshot.identity)
                try await store.enroll(entry, key: secret)
                committed = entry
            } else if let name {
                let entry = try SavedServer(name: name, certificate: verified.certificate, identity: snapshot.identity)
                try await store.write(entry, key: secret, replacing: nil)
                committed = entry
            } else if let profile {
                if case .renew(let prompt) = mode {
                    guard prompt == renewal, prompt.certificate == verified.certificate else { throw ProfileIssue.changed }
                    committed = try await store.changeCertificate(profile, alternate: usingAlternate,
                                                                  certificate: verified.certificate, key: secret)
                } else if case .replace = mode {
                    if usingAlternate {
                        committed = try await store.changeAlternate(profile, .replace(secret))
                    } else {
                        let entry = profile.renewed()
                        try await store.write(entry, key: secret, replacing: profile)
                        committed = entry
                    }
                } else {
                    guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
                }
            }
            guard !Task.isCancelled, token == attempt, selected == profile else { return }
            try watch.requireCurrent()
            guard verified.certificate.expiry > Date() else { throw ReadFailure.tls }
            if let entry = committed ?? profile {
                try await snapshot.remember(in: store, server: entry, alternate: parent != nil || usingAlternate, watch: watch, plan: initial.plan)
                guard !Task.isCancelled, token == attempt, selected == profile else { return }
                try watch.requireCurrent()
                guard verified.certificate.expiry > Date() else { throw ReadFailure.tls }
            }
            if let committed {
                if parent != nil { linking = nil; usingAlternate = true }
                selected = committed
                stored = true
            }
            self.verified = nil
            renewal = nil
            replacing = false
            navigation.publish(snapshot.value)
            if let pages { navigation.adopt(pages) }
            pages = nil
            if selected != nil { seed = initial.plan.restarting() }
            stale = initial.plan.stale
            readAt = snapshot.captured
        } catch {
            if case .saved = mode, let profile, token == attempt, !Task.isCancelled {
                await store.discardReading(for: profile, alternate: usingAlternate,
                                           after: (error as? ConnectionDiagnostic)?.reason ?? error)
            }
            guard !Task.isCancelled, token == attempt else { return }
            let suggest = canSuggest
            if renewal != nil { clear() }
            if error is ProfileIssue || error is VaultError {
                issue = .from(error)
                if refreshing || issue == .changed { self.verified = nil; path = nil }
                return
            }
            let detail = error as? ConnectionDiagnostic
            let reason = detail?.reason ?? error as? ReadFailure ?? .unavailable
            diagnosis = detail ?? ConnectionDiagnostic(.read, reason, field: reason == .invalid ? trace.field : nil)
            if refreshing || reason != .denied {
                self.verified = nil
                path = nil
            }
            report(reason, suggest: suggest)
        }
    }

    private func finish(_ token: UUID) {
        guard attempt == token else { return }
        recheckingTrust = false
        pending = nil
        if Task.isCancelled {
            clear()
        } else {
            attempt = nil
        }
    }
}

extension ServerAccess {
    var canReadHistory: Bool {
        canUpdate && !stale && !checkingArea && value?.parities.isEmpty == false
    }

    var canMeasure: Bool {
        canUpdate && !stale && !checkingArea && value?.canReadContainers == true && value?.dockerAvailable == true
    }

    var canOpenLogs: Bool {
        canMeasure && value?.canReadLogs == true && (updates == nil || updates?.area == .containers)
    }

    private func closeHiddenLogs(in area: DashboardArea) {
        // The dashboard retains inactive tab stacks. A retained container ID
        // does not mean that its log sheet may continue polling.
        if area != .containers, let detail, case .logs = detail.request { closeDetail(detail.id) }
    }

    private func showing(_ item: Overview.Service) -> Bool {
        canMeasure && navigation[.containers].last == .container(item.id) && value?.containers.contains(where: item.sameDetail) == true
    }

    @discardableResult
    func openLogs(_ session: UUID, item: Overview.Service, probe: @escaping Probe) -> Task<Void, Never>? {
        guard canOpenLogs, showing(item) else { return nil }
        return openDetail(session, .logs(item), probe: probe)
    }

    /// The visible log sheet owns its cadence. No background timer or cache.
    @discardableResult
    func refreshLogs(_ id: UUID, probe: @escaping Probe) -> Task<Void, Never>? {
        guard let sheet = detail, sheet.id == id, case .logs(let item) = sheet.request,
              detailTask == nil, !Task.isCancelled else { return nil }
        guard let path, canOpenLogs, showing(item), currentPath() else {
            closeDetail(id)
            return nil
        }
        // Hide the previous page before rechecking the profile and grants.
        sheet.output = nil
        return loadDetail(path, sheet, probe: probe)
    }

    @discardableResult
    func openUsage(_ session: UUID, item: Overview.Service, probe: @escaping Probe) -> Task<Void, Never>? {
        guard showing(item) else { return nil }
        return openDetail(session, .usage(item), probe: probe)
    }

    @discardableResult
    func openHistory(_ session: UUID, probe: @escaping Probe) -> Task<Void, Never>? {
        guard canReadHistory else { return nil }
        return openDetail(session, .history, probe: probe)
    }

    private func openDetail(_ session: UUID, _ request: ServerDetail.Request, probe: @escaping Probe) -> Task<Void, Never>? {
        guard detail == nil, !Task.isCancelled else { return nil }
        return loadDetail(session, ServerDetail(request), probe: probe)
    }

    private func loadDetail(_ session: UUID, _ sheet: ServerDetail, probe: @escaping Probe) -> Task<Void, Never>? {
        guard session == path, currentPath(), detailTask == nil,
              let selected, let endpoint, let watch, let value else { return nil }
        let request = sheet.request
        detail = sheet
        let alternate = usingAlternate
        detailTask = Task {
            defer {
                if detail === sheet {
                    detailTask = nil
                    if Task.isCancelled { closeDetail(sheet.id) }
                }
            }
            do {
                let output = try await ServerDetail.read(request, profile: selected, alternate: alternate,
                    endpoint: endpoint, store: store, watch: watch, previous: value, probe: probe)
                guard !Task.isCancelled, detail === sheet, session == path, currentPath() else { return }
                switch request {
                case .history: break
                case .usage(let item), .logs(let item):
                    guard showing(item) else { closeDetail(sheet.id); return }
                    if case .logs = request, !canOpenLogs { closeDetail(sheet.id); return }
                }
                sheet.output = output
            } catch {
                guard !Task.isCancelled, detail === sheet, session == path else { return }
                if error is CancellationError { closeDetail(sheet.id); return }
                // Failed verification invalidates the dashboard, unlike a malformed detail row.
                clear()
                if error is ProfileIssue || error is VaultError { issue = .from(error) }
                else { failure = error as? ReadFailure ?? .unavailable }
                await store.discardReading(for: selected, alternate: alternate, after: error)
            }
        }
        return detailTask
    }

    func closeDetail(_ id: UUID) {
        guard let detail, detail.id == id else { return }
        detailTask?.cancel()
        detailTask = nil
        detail.output = nil
        self.detail = nil
    }
}
