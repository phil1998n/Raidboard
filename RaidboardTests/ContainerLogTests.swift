// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

/// Sends the given parts, then waits or ends.
private actor ReplayChannel: ToolChannel {
    enum Export { case complete(String), broken }
    private var parts: [Data]
    private let ends: Bool
    private let exported: Export
    private(set) var opened: SSHDestination?
    private(set) var closed = false
    init(_ parts: [Data], ends: Bool, export: Export = .broken) { self.parts = parts; self.ends = ends; exported = export }
    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        try SSHKey(Data([0,0,0,11]) + Data("ssh-ed25519".utf8) + Data([0,0,0,32]) + Data(repeating: 5, count: 32))
    }
    func authenticate(_ password: Data) {}
    func authenticate(_ login: SSHLogin) throws { throw SSHFailure.rejected }
    func open(_ destination: SSHDestination) { opened = destination }
    func read() throws -> Data? {
        if closed { throw SSHFailure.disconnected }
        return parts.isEmpty ? (ends ? nil : Data()) : parts.removeFirst()
    }
    func add(_ text: String) { parts.append(Data(text.utf8)) }
    func write(_ data: Data) {}
    func resize(columns: Int, rows: Int) {}
    func files(_ job: ShareJob, confirmed: Bool) throws -> ShareResult { .entries([]) }
    func disconnect() { closed = true }
    func export(_ destination: SSHDestination, to file: URL, progress: @escaping @Sendable (Int64) -> Void) throws {
        guard case .fullLog = destination, case .complete(let text) = exported else { throw SSHFailure.disconnected }
        try Data(text.utf8).write(to: file)
    }
}

@MainActor
final class ContainerLogTests: XCTestCase {
    private let vault = DeviceKeychain(profileNamespace: UUID())
    private let id = "server:" + String(repeating: "0a", count: 32)

    private func environment(_ channel: ReplayChannel) async throws -> ToolEnvironment {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Logs", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await vault.write(saved, key: Data(UUID().uuidString.utf8), replacing: nil)
        return ToolEnvironment(target: try ReadingTarget(saved), vault: vault, approve: { true }, channel: { _ in channel })
    }

    override func tearDown() async throws {
        for row in try await vault.profiles() {
            await ServerToolbox.forget(row, in: vault)
            try await vault.removeProfile(row)
        }
    }

    private func wait(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", line: line)
        throw CancellationError()
    }

    private func enter(_ model: any SSHModel) async throws {
        model.connect()
        try await wait { if case .confirmHost = model.stage { return true }; return false }
        model.trustHost()
        try await wait { model.stage == .login(rejected: false) }
        model.signIn(password: UUID().uuidString)
        try await wait { model.stage == .open }
    }

    func testLinesSurviveAnySplitAndLoseTerminalCodes() async throws {
        let raw = Data("""
        2027-01-01T20:00:00.123456789Z \u{1B}[32mGrüße\u{1B}[0m aus Köln 🏔
        2027-01-01T20:00:01Z 10 %\r90 %\r100 %\r
        kein Zeitstempel\u{202E}\u{7}

        2027-01-01T20:00:02Z
        ohne Ende
        """.utf8)
        for size in [1, 2, 3, 7, raw.count] {
            let buffer = LogBuffer()
            for start in stride(from: 0, to: raw.count, by: size) { await buffer.add(raw[start..<min(raw.count, start + size)]) }
            var lines = await buffer.snapshot()
            XCTAssertEqual(lines.map(\.text), ["Grüße aus Köln 🏔", "100 %", "kein Zeitstempel", "", ""], "\(size)")
            await buffer.finish()
            lines = await buffer.snapshot()
            XCTAssertEqual(lines.last?.text, "ohne Ende")
            XCTAssertEqual(lines.map(\.id), Array(0..<6))
            XCTAssertEqual(lines.map { $0.at != nil }, [true, true, false, false, true, false])
        }
    }

    func testLevelsMatchAndroid() async {
        let samples: [(String, LogEntry.Level)] = [
            ("java.io.IOException: closed", .error), ("TypeError: x", .error), ("[E] gone", .error), ("2 errors", .error),
            ("0 errors", .normal), ("no error", .normal), ("error=0", .normal), ("terror", .normal), ("all fine", .normal),
            ("WARNING: hot", .warning), ("[WRN] low", .warning), ("warned", .normal), ("warn: error", .error)
        ]
        let buffer = LogBuffer()
        await buffer.add(Data((samples.map(\.0).joined(separator: "\n") + "\n").utf8))
        for (line, sample) in zip(await buffer.snapshot(), samples) { XCTAssertEqual(line.level, sample.1, sample.0) }
    }

    func testOnlyTheNewestLinesStayInMemory() async {
        let buffer = LogBuffer(maxLines: 50, maxCharacters: 300)
        await buffer.add(Data((0..<1000).map { "\($0)\n" }.joined().utf8))
        var lines = await buffer.snapshot()
        XCTAssertEqual(lines.count, 50)
        XCTAssertEqual(lines.last?.text, "999")
        await buffer.add(Data((String(repeating: "x", count: 290) + "\nlast\n").utf8))
        lines = await buffer.snapshot()
        XCTAssertEqual(lines.count, 4)
        await buffer.add(Data(String(repeating: "y", count: 50_000).utf8))
        await buffer.finish()
        lines = await buffer.snapshot()
        XCTAssertEqual(lines.count, 0)
    }

    func testLogStaysReadableAfterItsEndAndSavesEverything() async throws {
        let channel = ReplayChannel([Data("one\ntw".utf8), Data("o\nthree".utf8)], ends: true, export: .complete("zero\none\ntwo\nthree\n"))
        let log = RemoteLog(try await environment(channel), id: id, name: "web.app")
        try await enter(log)
        try await wait { log.ended }
        XCTAssertEqual(log.stage, .open)
        XCTAssertEqual(log.entries.map(\.text), ["one", "two", "three"])
        let opened = await channel.opened
        XCTAssertEqual(opened, .logs(id: String(repeating: "0a", count: 32), name: "web.app"))
        let result = await log.save(), saved = try XCTUnwrap(result)
        XCTAssertTrue(saved.complete)
        XCTAssertEqual(try String(contentsOf: saved.file, encoding: .utf8), "zero\none\ntwo\nthree\n")
        XCTAssertTrue(saved.file.lastPathComponent.hasPrefix("web.app-20"))
        XCTAssertNil(log.saving)
        log.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.file.path))
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testBrokenExportKeepsTheVisibleLinesAndSaysSo() async throws {
        let log = RemoteLog(try await environment(ReplayChannel([Data("one\ntwo\n".utf8)], ends: false)), id: id, name: "web")
        try await enter(log)
        try await wait { log.entries.count == 2 }
        XCTAssertFalse(log.ended)
        let result = await log.save(), saved = try XCTUnwrap(result)
        XCTAssertFalse(saved.complete)
        XCTAssertEqual(try String(contentsOf: saved.file, encoding: .utf8), "one\ntwo\n")
        log.close()
    }

    func testUsageOverSSHFollowsTheRightContainersUntilItIsClosed() async throws {
        let channel = ReplayChannel([Data("0a0a0a0a0a0a;210.50%;1.5GiB / 62.7GiB;2.3".utf8), Data("9%\nbbbbbbbbbbbb;--;-- / --;--\n\n".utf8)], ends: false)
        let usage = RemoteUsage(try await environment(channel))
        let on = Overview.Service(id: id, name: "A", state: .running, update: false)
        let off = Overview.Service(id: id, name: "A", state: .stopped, update: false)
        let other = Overview.Service(id: "server:" + String(repeating: "b", count: 64), name: "B", state: .running, update: false)
        XCTAssertNil(usage.reading(for: on))
        try await enter(usage)
        try await wait { usage.reading(for: on) != nil }
        XCTAssertEqual(usage.reading(for: on)?.cpuPercent, 210.5)
        XCTAssertEqual(usage.reading(for: on).flatMap { DockerStats.used($0.memUsage) }, 1_610_612_736)
        XCTAssertNil(usage.reading(for: off))
        XCTAssertNil(usage.reading(for: other))
        usage.close()
        XCTAssertNil(usage.reading(for: on))
        XCTAssertNotEqual(usage.stage, .open)
    }

    func testCommandsOnlyNameAnExactContainer() throws {
        let plain = String(repeating: "0a", count: 32)
        XCTAssertEqual(SSHDestination.container(id), plain)
        XCTAssertEqual(try SSHDestination.fullLog(id: plain, name: "web").command(), "docker logs --timestamps \(plain) 2>&1")
        for wrong in ["docker:1", id + "; reboot", "$(x):" + plain] { XCTAssertNil(SSHDestination.container(wrong)) }
        XCTAssertThrowsError(try SSHDestination.fullLog(id: plain, name: "a b").command())
    }

    /// Only together with a local test service, see Scripts/ssh-key-loopback.py.
    func testRealServiceDeliversLogFileAndUsageOverOneConnection() async throws {
        let setup = ProcessInfo.processInfo.environment
        guard let port = setup["RB_SSH_PORT"].flatMap(Int.init), let user = setup["RB_SSH_USER"], let keys = setup["RB_SSH_KEYS"] else {
            throw XCTSkip("No local SSH service")
        }
        let identity = try SSHIdentity.create(), plain = String(repeating: "0a", count: 32)
        try Data((identity.line + "\n").utf8).write(to: URL(fileURLWithPath: keys))
        let session = try await SSHSession.fixtureSession(port: port, user: user, identity: identity)
        try await session.open(.logs(id: plain, name: "web"))
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let save = Task { try await session.export(.fullLog(id: plain, name: "web"), to: file) { _ in } }
        // The live log goes on while the file is being written.
        var live = Data()
        let end = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < end, !String(decoding: live, as: UTF8.self).contains("tick 5\n") {
            let part = try await session.read()
            live += try XCTUnwrap(part)
            if part?.isEmpty == true { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await save.value
        XCTAssertTrue(String(decoding: live, as: UTF8.self).hasPrefix("tail\n"))
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 200_001)
        XCTAssertEqual(lines.last, "on stderr")
        // Not complete without the end of the command.
        do {
            try await session.export(.fullLog(id: String(repeating: "0b", count: 32), name: "web"), to: file) { _ in }
            XCTFail("A failed command counted as complete")
        } catch { XCTAssertEqual(error as? SSHFailure, .disconnected) }
        // Closing in the middle of an export.
        let endless = String(repeating: "0c", count: 32)
        let late = Task { try await session.export(.fullLog(id: endless, name: "web"), to: file) { _ in } }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(try Data(contentsOf: file).count, 1000)
        await session.disconnect()
        let outcome = await late.result
        XCTAssertThrowsError(try outcome.get())

        let second = try await SSHSession.fixtureSession(port: port, user: user, identity: identity)
        try await second.open(.usage)
        var text = ""
        while ContinuousClock.now < end, text.components(separatedBy: "0a0a0a0a0a0a;").count < 3 {
            text += String(decoding: try await second.read() ?? Data(), as: UTF8.self)
            try await Task.sleep(for: .milliseconds(50))
        }
        await second.disconnect()
        XCTAssertNotNil(DockerStats(line: text.components(separatedBy: "\n")[0]))
        XCTAssertGreaterThanOrEqual(text.components(separatedBy: "0a0a0a0a0a0a;").count, 3)
    }
}
