// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

#if DEBUG && targetEnvironment(simulator)
import Foundation
import Observation

/// Sample tools for the screens. They never open a connection and only exist
/// together with the offline server in the simulator.
@MainActor @Observable
final class SimulatorTools: ServerTools {
    nonisolated static var enabled: Bool {
        SimulatorServer.enabled && ProcessInfo.processInfo.arguments.contains("-RBSampleTools")
    }
    let offersTerminal = true, offersFiles = true, offersPower = true
    let wake: (any WakeModel)? = SampleWake()
    let plugin: (any PluginModel)? = SamplePlugin()
    let keyLogin: (any KeyLoginModel)? = SampleKeyLogin()
    func terminal(_ place: TerminalPlace) -> any TerminalModel { SampleTerminal(place) }
    func files() -> any FilesModel { SampleFiles() }
    func log(id: String, name: String) -> any LogModel { SampleLog() }
    let usage: (any UsageModel)? = SampleUsage()
    func power(_ action: ServerPower) -> any PowerModel { SampleAccess() }
    func end() {}
}

@MainActor @Observable
final class SampleKeyLogin: KeyLoginModel {
    private final class Access: SampleAccess {
        var done: () -> Void = {}
        override func opened() { done() }
    }
    private(set) var active = false
    private(set) var step = KeyLoginStep.idle
    private(set) var connection: (any SSHModel)?
    func refresh() {}
    func turnOn() {
        let access = Access()
        access.done = { [weak self] in self?.active = true; self?.close(); self?.step = .done }
        connection = access
        step = .working
        access.connect()
    }
    func turnOff() { forget() }
    func forget() { active = false; close(); step = .done }
    func close() { connection = nil; step = .idle }
}

/// Password "right" opens, every other one is rejected. The key is new.
@MainActor @Observable
class SampleAccess: PowerModel {
    var stage = SSHStage.connecting
    var port = 22
    private var trusted = false

    func connect() {
        stage = trusted ? .login(rejected: false)
            : .confirmHost(SSHFingerprint(text: "SHA256:uNiVztksCsDhcc0u9e8BgrJXVGDiV0KvF9XKqTPHuEY", algorithm: "ssh-rsa", changed: false))
    }
    func trustHost() { trusted = true; connect() }
    func signIn(password: String) {
        stage = password == "right" ? .open : .login(rejected: true)
        if stage == .open { opened() }
    }
    func use(port: Int) { self.port = port; connect() }
    func close() {}
    func opened() {}
}

@MainActor @Observable
final class SampleUsage: SampleAccess, UsageModel {
    override func close() { stage = .ended(noShell: false) }
    func reading(for item: Overview.Service) -> DockerStats? {
        stage == .open && item.running ? DockerStats(line: "0123456789ab;12.5%;100MiB / 4GiB;2.4%") : nil
    }
}

@MainActor @Observable
final class SampleLog: SampleAccess, LogModel {
    private(set) var entries: [LogEntry] = []
    private(set) var ended = false
    private(set) var saving: Int64?
    private static let words = ["Library scan finished", "WARNING: Disk cache is almost full", "GET /health 200 in 3 ms",
                                "ERROR: Connection to database lost, trying again", "Worker online"]
    override func opened() {
        entries = (0..<400).map { n in
            LogEntry(id: n, at: Date(timeIntervalSinceNow: Double(n - 400) * 60), text: Self.words[n % 5] + " #\(n)",
                     level: n % 5 == 1 ? .warning : n % 5 == 3 ? .error : .normal)
        }
    }
    func save() async -> SavedLog? {
        let file = FileManager.default.temporaryDirectory.appending(path: "sample.log")
        return (try? Data("Sample".utf8).write(to: file)) == nil ? nil : SavedLog(file: file, complete: false)
    }
}

@MainActor @Observable
final class SampleTerminal: SampleAccess, TerminalModel {
    var frame = TerminalFrame()
    private let prompt: String
    private var input = ""
    private var size = (80, 24)

    init(_ place: TerminalPlace) {
        prompt = if case .container = place { "/ # " } else { "root@Tower:~# " }
    }

    override func opened() {
        frame = TerminalFrame()
        add([.init(text: "Linux 6.12.24-Unraid", bold: true)])
        add([.init(text: "")])
        add([.init(text: prompt)])
        draw()
    }
    private func add(_ runs: [TerminalFrame.Run]) { frame.lines.append(.init(id: (frame.lines.last?.id ?? -1) + 1, runs: runs)) }
    private func draw() {
        guard let last = frame.lines.indices.last else { return }
        frame.lines[last].runs = [.init(text: prompt, foreground: 0x86CF8C), .init(text: input)]
        frame.cursor = .init(line: frame.lines[last].id, column: prompt.count + input.count)
    }
    func press(_ key: TerminalKey, control: Bool, alternate: Bool) {
        switch key {
        case .backspace: if !input.isEmpty { input.removeLast() }
        case .enter: run()
        default: break
        }
        draw()
    }
    private func run() {
        let command = input
        input = ""
        draw()
        frame.lines[frame.lines.count - 1].runs[1].text = command
        switch command {
        case "exit": stage = .ended(noShell: false); return
        case "ls": add([.init(text: "appdata  ", foreground: 0x7FB4FF, bold: true), .init(text: "notes.txt")])
        case "size": add([.init(text: "\(size.0) x \(size.1)")])
        case "": break
        default: add([.init(text: "-bash: \(command): command not found")])
        }
        add([.init(text: prompt)])
    }
    func type(_ text: String, control: Bool, alternate: Bool) {
        if control { input = "" } else { input += text }
        draw()
    }
    func paste(_ text: String) { type(text, control: false, alternate: false) }
    func resize(columns: Int, rows: Int) { size = (columns, rows) }
}

@MainActor @Observable
final class SampleFiles: SampleAccess, FilesModel {
    var folder: [String] = []
    var entries: [FileRow]?
    var problem: FileProblem?
    var busy = false
    var transfer: FileTransfer?
    var notice: FileNotice?
    var trash: [TrashRow]?
    private var bin: [TrashRow] = []
    private var work: Task<Void, Never>?
    private static let day = Date(timeIntervalSince1970: 1_798_621_200)
    private var tree: [[String]: [FileRow]] = [
        []: ["appdata", "domains", "media", "photos"].map { FileRow(name: $0, kind: .folder) },
        ["media"]: [
            FileRow(name: "Films", kind: .folder, modified: day),
            FileRow(name: "Series", kind: .folder, modified: day),
            FileRow(name: "notes.txt", kind: .file, size: 2_140, modified: day),
            FileRow(name: "Holiday 2026 in the mountains.mp4", kind: .file, size: 4_812_000_000, modified: day),
            FileRow(name: "cover.jpg", kind: .file, size: 812_000, modified: day),
            FileRow(name: "latest", kind: .link, modified: day),
        ],
        ["media", "Films"]: [FileRow(name: "2026", kind: .folder, modified: day)],
        ["photos"]: [FileRow(name: "lake.jpg", kind: .file, size: 3_400_000, modified: day)],
    ]

    var access: FileAccess {
        switch folder.first {
        case "appdata": .care
        case nil, "domains": .readOnly
        default: .change
        }
    }

    override func opened() { open([]) }
    override func close() { work?.cancel(); stage = .ended(noShell: false) }
    func open(_ folder: [String]) {
        self.folder = folder
        problem = nil
        entries = nil
        work?.cancel()
        work = Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { entries = tree[folder] ?? [] }
        }
    }
    func reload() { open(folder) }
    private func change(_ rows: [FileRow]) { tree[folder] = rows; entries = rows }
    private func taken(_ name: String) -> Bool {
        guard tree[folder]?.contains(where: { $0.name == name }) == true else { return false }
        problem = .exists
        return true
    }
    func createFolder(_ name: String) {
        if !taken(name) { change((tree[folder] ?? []) + [FileRow(name: name, kind: .folder, modified: Self.day)]); notice = .done }
    }
    func rename(_ row: FileRow, to name: String) {
        guard !taken(name) else { return }
        change((tree[folder] ?? []).map { $0 == row ? FileRow(name: name, kind: $0.kind, size: $0.size, modified: $0.modified) : $0 })
        notice = .done
    }
    func move(_ rows: [FileRow], from source: [String]) {
        tree[source]?.removeAll { rows.contains($0) }
        change((tree[folder] ?? []) + rows)
        notice = .moved(rows.count)
    }
    func moveToTrash(_ rows: [FileRow]) {
        bin += rows.map { TrashRow(id: UUID().uuidString, share: folder[0], name: $0.name, origin: folder, isFolder: $0.kind == .folder,
                                   size: $0.size, deleted: Self.day) }
        change((tree[folder] ?? []).filter { !rows.contains($0) })
        notice = .trashed(rows.count)
    }
    func upload(_ files: [URL]) {
        transfer = FileTransfer(upload: true, name: files[0].lastPathComponent, count: files.count, done: 1, total: 2)
    }
    func download(_ rows: [FileRow]) async -> [URL]? {
        transfer = FileTransfer(upload: false, name: rows[0].name, count: rows.count, done: (rows[0].size ?? 0) / 3, total: rows[0].size)
        let end = Date().addingTimeInterval((rows[0].size ?? 0) > 50_000_000 ? 20 : 0.3)
        while transfer != nil, Date() < end {
            try? await Task.sleep(for: .milliseconds(100))
            transfer?.done += (rows[0].size ?? 0) / 400
        }
        guard transfer != nil else { return nil }
        transfer = nil
        return rows.compactMap { row in
            let url = FileManager.default.temporaryDirectory.appending(path: "sample-" + row.name)
            return (try? Data("Sample".utf8).write(to: url)) == nil ? nil : url
        }
    }
    func cancelTransfer() { transfer = nil }
    func openTrash() { trash = bin }
    func restore(_ row: TrashRow) {
        bin.removeAll { $0 == row }
        trash = bin
        tree[row.origin, default: []].append(FileRow(name: row.name, kind: row.isFolder ? .folder : .file, size: row.size, modified: row.deleted))
        if folder == row.origin { entries = tree[folder] }
        notice = .restored(row.origin.joined(separator: "/"))
    }
    func deleteForever(_ rows: [TrashRow]) { bin.removeAll { rows.contains($0) }; trash = bin }
    func dismissNotice() { notice = nil; problem = nil }
}

@MainActor @Observable
final class SampleWake: WakeModel {
    var state = WakeStage.ready
    func wake() { state = .waiting }
}

@MainActor @Observable
final class SampleChecks: ServerChecks {
    private(set) var allowed: Bool?
    private(set) var tested: Bool?
    private var servers: [UUID: CheckStage] = [:]
    func stage(of server: UUID) -> CheckStage { servers[server] ?? .off }
    func watch(_ server: SavedServer, _ on: Bool) {
        if on, allowed == nil { allowed = !ProcessInfo.processInfo.arguments.contains("-RBDeniedAlerts") }
        servers[server.id] = on ? .waiting : nil
    }
    func test() { tested = allowed != false }
    func refresh() {}
}

@MainActor @Observable
final class SamplePlugin: PluginModel {
    var state = PluginStage.loading
    var histories: [HistoryPeriod: PluginHistory] = [:]
    let busy = false
    var problem: String?
    var signIn: (any SSHModel)?
    private var page: PluginPage { didSet { state = .ready(page) } }

    init() {
        let now = Date()
        page = PluginPage(
            version: "2026.12.28", lastRun: now.addingTimeInterval(-90),
            functions: PluginFunction.Kind.allCases.map { .init(kind: $0, state: $0 == .discovery ? .off : .on) },
            updatesChecked: now.addingTimeInterval(-7_200),
            updates: [.init(name: "Community Applications", installed: "2026.11.02", available: "2026.12.20")],
            fans: [.init(name: "CPU fan", rpm: 820), .init(name: "Case fan 1", rpm: 0)],
            graphics: [.init(name: "NVIDIA GeForce RTX 3060", load: 34, memoryUsed: 2_100_000_000, memoryTotal: 12_000_000_000, celsius: 51, fanPercent: 30, watts: 62)],
            pools: [.init(name: "flash", state: "ONLINE", used: 412_000_000_000, size: 1_000_000_000_000, lastScan: now.addingTimeInterval(-500_000), scanErrors: 0),
                    .init(name: "backup", state: "DEGRADED", used: 1_200_000_000_000, size: 4_000_000_000_000, faultyDevices: 1)],
            cacheBytes: 8_400_000_000, cacheHitPercent: 97,
            forecasts: [.init(id: "array", days: 45, usedPercent: 86)],
            plans: [.init(id: "0011223344556677", action: .restart, target: "plex", minute: 270, days: [1, 4],
                          lastRun: now.addingTimeInterval(-200_000), lastResult: .done),
                    .init(id: "8899aabbccddeeff", action: .shutDown, minute: 1_380, days: Set(1...7))],
            zone: TimeZone(identifier: "Europe/Berlin") ?? .current)
        if StoreSamples.enabled {
            page.fans = [.init(name: "CPU fan", rpm: 820), .init(name: "Case fan 1", rpm: 640)]
            page.graphics = []
            page.pools = [.init(name: "cache", state: "ONLINE", used: 740_000_000_000, size: 2_000_000_000_000, lastScan: now.addingTimeInterval(-500_000), scanErrors: 0)]
            page.updates = []
            page.forecasts = []
            page.plans = [.init(id: "0011223344556677", action: .restart, target: "movies", minute: 270, days: [1, 4],
                                lastRun: now.addingTimeInterval(-200_000), lastResult: .done)]
        }
        for index in page.plans.indices { page.plans[index].next = page.plans[index].upcoming(after: now, in: page.zone) }
        state = .ready(page)
    }

    func reload() {}
    func load(_ period: HistoryPeriod) {
        let (step, count): (Int64, Int) = switch period {
        case .day: (300, 288)
        case .week: (1800, 336)
        case .weeks: (10_800, 448)
        }
        func wave(_ base: Double, _ swing: Double, gap: Bool = false) -> [Double?] {
            (0..<count).map { gap && (80..<120).contains($0) ? nil : base + swing * sin(Double($0) / 17) + swing / 3 * sin(Double($0) / 3) }
        }
        histories[period] = PluginHistory(schema: 1, step: step, start: Int64(Date().timeIntervalSince1970) - Int64(count) * step, series: [
            "cpu": wave(28, 14), "ram": wave(54, 5), "cpuTemp": wave(48, 6), "temp:disk1": wave(34, 3, gap: true),
            "temp:disk2": wave(36, 2), "use:array": (0..<count).map { 80 + Double($0) * 6 / Double(count) }, "gpuLoad:0": wave(30, 20),
        ])
    }
    /// Like on the server: a change first needs the root password.
    private func change(_ apply: @escaping (inout PluginPage) -> Void) {
        let access = SampleSignIn { [weak self] in
            guard let self else { return }
            var copy = page
            apply(&copy)
            page = copy
            signIn = nil
        } cancelled: { [weak self] in self?.signIn = nil }
        signIn = access
        access.connect()
    }
    func set(_ function: PluginFunction.Kind, on: Bool) {
        change { page in page.functions = page.functions.map { $0.kind == function ? .init(kind: $0.kind, state: on ? .waiting : .off) : $0 } }
    }
    func save(_ plan: PlannedAction) {
        change { page in
            var plan = plan
            plan.next = plan.upcoming(after: .now, in: page.zone)
            if let index = page.plans.firstIndex(where: { $0.id == plan.id }) { page.plans[index] = plan } else { page.plans.append(plan) }
        }
    }
    private func update(_ plan: PlannedAction, _ apply: @escaping (inout PlannedAction) -> Void) {
        change { page in if let index = page.plans.firstIndex(where: { $0.id == plan.id }) { apply(&page.plans[index]) } }
    }
    func skip(_ plan: PlannedAction, _ skip: Bool) { update(plan) { $0.skipped = skip } }
    func enable(_ plan: PlannedAction, _ on: Bool) { update(plan) { $0.enabled = on } }
    func remove(_ plan: PlannedAction) { change { $0.plans.removeAll { $0.id == plan.id } } }
}

@MainActor @Observable
final class SampleSignIn: SampleAccess {
    private let done, cancelled: () -> Void
    init(done: @escaping () -> Void, cancelled: @escaping () -> Void) { self.done = done; self.cancelled = cancelled }
    override func opened() { done() }
    override func close() { cancelled() }
}
#endif
