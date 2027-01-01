// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

// The contract between the screens and everything beyond the Unraid API.
// Screens only know these types. They never see a socket, a key or a path on
// disk. Whatever returns nil here has no button anywhere in the app.

/// One instance per connected server. It ends with the dashboard of it.
@MainActor
protocol ServerTools: AnyObject, Observable {
    var offersTerminal: Bool { get }
    var offersFiles: Bool { get }
    var offersPower: Bool { get }
    /// A new session for every opened page. The page calls `connect` once it
    /// is visible and `close` when it goes away.
    func terminal(_ place: TerminalPlace) -> any TerminalModel
    func files() -> any FilesModel
    func log(id: String, name: String) -> any LogModel
    func power(_ action: ServerPower) -> any PowerModel
    var wake: (any WakeModel)? { get }
    var plugin: (any PluginModel)? { get }
    /// nil hides the switch in the settings.
    var keyLogin: (any KeyLoginModel)? { get }
    /// One for the whole server. It keeps reading after its page has closed.
    var usage: (any UsageModel)? { get }
    /// Leaves the server for good: cancel all work and forget every secret.
    func end()
}

enum TerminalPlace: Hashable, Sendable {
    case server
    case container(id: String, name: String)
}

enum ServerPower: Hashable, Sendable { case restart, shutDown }

// MARK: Sign-in without a password

/// A key for terminal and files in place of the root password. Face ID, Touch
/// ID or the passcode unlocks it every time.
@MainActor
protocol KeyLoginModel: AnyObject, Observable {
    var active: Bool { get }
    var step: KeyLoginStep { get }
    /// The connection that sets up or removes the key, while `working`.
    var connection: (any SSHModel)? { get }
    func refresh()
    func turnOn()
    func turnOff()
    /// Turns it off only on this iPhone, for a server that does not answer.
    func forget()
    func close()
}

enum KeyLoginStep: Equatable, Sendable {
    case idle, working, done
    case failed(Problem)
    enum Problem: Sendable { case unsupported, notSaved, refused }
}

// MARK: Root connection

/// The common way to a root connection: compare the host, sign in, work.
/// Every stage may follow every other one. The page only draws `stage`.
@MainActor
protocol SSHModel: AnyObject, Observable {
    var stage: SSHStage { get }
    var port: Int { get }
    /// Starts or restarts. Never sends a password by itself.
    func connect()
    /// Only after the person compared the fingerprint on screen.
    func trustHost()
    /// The password is used once and never stored.
    func signIn(password: String)
    func use(port: Int)
    func close()
}

enum SSHStage: Equatable, Sendable {
    case connecting
    case confirmHost(SSHFingerprint)
    case login(rejected: Bool)
    /// The terminal, the files or the command is running.
    case open
    /// `noShell`: the container has no program for a console.
    case ended(noShell: Bool)
    case failed(SSHProblem)
}

struct SSHFingerprint: Equatable, Sendable {
    let text: String
    /// Algorithm as named by the server, for example `ssh-rsa`.
    let algorithm: String
    /// A different key than last time.
    let changed: Bool
}

enum SSHProblem: Equatable, Sendable {
    case unreachable, refused, incompatible, viewOnly, other(String)
}

// MARK: Terminal

@MainActor
protocol TerminalModel: SSHModel {
    var frame: TerminalFrame { get }
    func press(_ key: TerminalKey, control: Bool, alternate: Bool)
    func type(_ text: String, control: Bool, alternate: Bool)
    func paste(_ text: String)
    func resize(columns: Int, rows: Int)
}

enum TerminalKey: Hashable, Sendable {
    case escape, tab, enter, backspace, left, up, down, right, home, end, pageUp, pageDown
}

/// What the emulator currently shows, oldest line first, scrollback included.
struct TerminalFrame: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        var text: String
        /// 0xRRGGBB, nil for the default colours of the screen.
        var foreground: UInt32?
        var background: UInt32?
        var bold = false
        var underline = false
    }
    struct Line: Equatable, Identifiable, Sendable {
        /// Grows with every line and never repeats within a session.
        let id: Int
        var runs: [Run]
        var text: String { runs.map(\.text).joined() }
    }
    struct Cursor: Equatable, Sendable { var line: Int; var column: Int }
    var lines: [Line] = []
    /// `line` is a `Line.id`. nil hides the cursor.
    var cursor: Cursor?
}

// MARK: Containers

/// The log of one container. After its end `stage` stays `.open`, so that
/// everything on screen remains readable.
@MainActor
protocol LogModel: SSHModel {
    var entries: [LogEntry] { get }
    /// Nothing more is coming.
    var ended: Bool { get }
    /// Bytes written so far while a file is being saved.
    var saving: Int64? { get }
    /// A temporary file, deleted in `close`. nil if nothing could be written.
    func save() async -> SavedLog?
}

struct SavedLog: Identifiable, Equatable, Sendable {
    let file: URL
    let complete: Bool
    var id: URL { file }
}

/// CPU and RAM over SSH, for a server whose API sends none.
@MainActor
protocol UsageModel: SSHModel {
    func reading(for item: Overview.Service) -> DockerStats?
}

// MARK: Files

@MainActor
protocol FilesModel: SSHModel {
    /// Names below `/mnt/user`. Empty is the list of shares. `open` changes it
    /// at once and sets `entries` to nil until the folder was read.
    var folder: [String] { get }
    /// nil while the folder is being read.
    var entries: [FileRow]? { get }
    var access: FileAccess { get }
    var problem: FileProblem? { get }
    var busy: Bool { get }
    var transfer: FileTransfer? { get }
    var notice: FileNotice? { get }
    /// nil while it is being read.
    var trash: [TrashRow]? { get }

    func open(_ folder: [String])
    func reload()
    func createFolder(_ name: String)
    func rename(_ row: FileRow, to name: String)
    /// Moves from `source` into the folder that is open now.
    func move(_ rows: [FileRow], from source: [String])
    func moveToTrash(_ rows: [FileRow])
    /// Uploads into the open folder. Never overwrites. The addresses come from
    /// the system picker: start and stop the security-scoped access here.
    func upload(_ files: [URL])
    /// Temporary copies for preview, sharing or saving. nil if it failed; the
    /// reason is in `problem`. The model deletes them in `close`.
    func download(_ rows: [FileRow]) async -> [URL]?
    func cancelTransfer()
    func openTrash()
    func restore(_ row: TrashRow)
    func deleteForever(_ rows: [TrashRow])
    /// Clears `notice` and `problem`.
    func dismissNotice()
}

struct FileRow: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case folder, file, link }
    let name: String
    let kind: Kind
    var size: Int64?
    var modified: Date?
    /// False if the name cannot be used safely. Such a row is only shown.
    var usable = true
    var id: String { name }
}

struct TrashRow: Identifiable, Hashable, Sendable {
    let id: String
    let share: String
    let name: String
    /// Folder it came from, below `/mnt/user`.
    let origin: [String]
    var isFolder = false
    var size: Int64?
    var deleted: Date?
}

/// What is allowed in the open folder.
enum FileAccess: Sendable {
    case change
    /// Container or VM data: allowed, with a warning.
    case care
    /// The list of shares, or a share Raidboard only shows.
    case readOnly
}

struct FileTransfer: Equatable, Sendable {
    let upload: Bool
    let name: String
    /// 1-based position of the current file.
    var index = 1
    var count = 1
    var done: Int64 = 0
    var total: Int64?
}

enum FileProblem: Equatable, Sendable {
    case notFound, exists, outside, notMounted, noSpace, protected, badName, otherDrive
    case changed, sizeMismatch, lost, phoneFull, folders, viewOnly, other(String)
}

enum FileNotice: Equatable, Sendable {
    case moved(Int), trashed(Int), uploaded(Int), restored(String), done
}

// MARK: Power

/// Restart or shut down. The page calls `connect` only after the slide.
/// `.open` means the server accepted the command.
@MainActor
protocol PowerModel: SSHModel {}

@MainActor
protocol WakeModel: AnyObject, Observable {
    var state: WakeStage { get }
    func wake()
}

enum WakeStage: Equatable, Sendable {
    /// No address known. Nothing is shown.
    case unavailable
    case ready, sending, waiting, noHomeNetwork, noAnswer
}

// MARK: Notifications

/// Looks for new warnings while the app is closed. One for the whole app, as
/// iOS wakes the app and not a single server. Only reads, and only directly
/// from the servers that were turned on here. Off for every server at first.
@MainActor
protocol ServerChecks: AnyObject, Observable {
    /// Whether iOS shows notifications of Raidboard. nil: not asked yet.
    var allowed: Bool? { get }
    /// Result of the last `test`, nil before.
    var tested: Bool? { get }
    func stage(of server: UUID) -> CheckStage
    /// Asks for the permission of iOS when needed. Without it the server stays
    /// on, and the page shows the way to the iPhone settings.
    func watch(_ server: SavedServer, _ on: Bool)
    /// A notification without any server.
    func test()
    /// The page is visible again: read the permission anew.
    func refresh()
}

enum CheckStage: Equatable, Sendable {
    case off
    /// On, but iOS has not started a check yet.
    case waiting
    case checked(Date)
    /// The last check got no answer. Normal away from home without a VPN.
    case unreachable(Date)
    /// Sign-in or certificate no longer fit. Needs the app.
    case failed(Date)
}

// MARK: Plugin

@MainActor
protocol PluginModel: AnyObject, Observable {
    var state: PluginStage { get }
    /// Filled by `load(_:)`. An empty series means: nothing measured yet.
    var histories: [HistoryPeriod: PluginHistory] { get }
    var busy: Bool { get }
    var problem: String? { get }
    /// Set while a change needs the root password. The page shows the sign-in
    /// and returns as soon as this is nil again.
    var signIn: (any SSHModel)? { get }

    func reload()
    func load(_ period: HistoryPeriod)
    func set(_ function: PluginFunction.Kind, on: Bool)
    func save(_ plan: PlannedAction)
    func skip(_ plan: PlannedAction, _ skip: Bool)
    func enable(_ plan: PlannedAction, _ on: Bool)
    func remove(_ plan: PlannedAction)
}

enum PluginStage: Equatable, Sendable {
    case loading, missing, unreadable, appTooOld, failed
    case ready(PluginPage)
}

struct PluginPage: Equatable, Sendable {
    struct Fan: Equatable, Sendable { let name: String; let rpm: Int }
    struct Graphics: Equatable, Sendable {
        let name: String
        var asleep = false
        var load: Double?
        var memoryUsed: Int64?
        var memoryTotal: Int64?
        var celsius: Double?
        var fanPercent: Int?
        var watts: Double?
    }
    struct Pool: Equatable, Sendable {
        let name: String
        /// As named by ZFS, for example `ONLINE` or `DEGRADED`.
        let state: String
        var used: Int64?
        var size: Int64?
        var faultyDevices = 0
        var dataErrors = false
        var deviceErrors = false
        var scanPercent: Double?
        var lastScan: Date?
        var scanErrors: Int?
        var healthy: Bool { state == "ONLINE" && faultyDevices == 0 && !dataErrors && !deviceErrors }
    }
    struct Update: Equatable, Sendable { let name, installed: String; let available: String? }

    let version: String
    let lastRun: Date
    /// Two missed runs. Nothing in here is current any more.
    var stale = false
    var functions: [PluginFunction] = []
    var updatesChecked: Date?
    var updates: [Update] = []
    var fans: [Fan] = []
    var graphics: [Graphics] = []
    var pools: [Pool] = []
    var cacheBytes: Int64?
    var cacheHitPercent: Double?
    var forecasts: [StorageForecast] = []
    var plans: [PlannedAction] = []
    /// Time zone of the server. Every planned time is in this zone.
    var zone: TimeZone = .current

    func works(_ kind: PluginFunction.Kind) -> Bool {
        functions.contains { $0.kind == kind && $0.state == .on }
    }
}

struct PluginFunction: Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case history, schedule, discovery, smart, updates, gpu, fans, zfs
        var switchable: Bool { [.history, .schedule, .discovery].contains(self) }
    }
    enum State: Sendable { case on, off, waiting, failing, unavailable }
    let kind: Kind
    let state: State
    var id: Kind { kind }
}

struct PlannedAction: Equatable, Identifiable, Sendable {
    enum Action: String, CaseIterable, Sendable {
        case start, stop, restart, reboot, shutDown
        var concernsServer: Bool { self == .reboot || self == .shutDown }
        /// The server refuses a shorter lead time.
        var leadMinutes: Int { concernsServer ? 15 : 5 }
    }
    enum Result: Sendable { case done, skipped, failed }
    /// 16 hexadecimal digits, chosen by the app.
    var id = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    var action = Action.restart
    /// Name of the container. Empty for the server.
    var target = ""
    /// Minutes after midnight on the clock of the server.
    var minute = 4 * 60
    /// 1 is Monday, 7 is Sunday. Empty for a single date.
    var days: Set<Int> = Set(1...7)
    /// Start of the day in the zone of the server, for a single date.
    var date: Date?
    var enabled = true
    var skipped = false
    var next: Date?
    var lastRun: Date?
    var lastResult: Result?

    /// As many as the plugin accepts.
    static let limit = 20
}
