// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

extension TerminalPlace {
    var destination: SSHDestination? {
        switch self {
        case .server: return .server
        case .container(let id, let name):
            guard let id = SSHDestination.container(id) else { return nil }
            let target = SSHDestination.shell(id: id, name: name)
            guard (try? target.command()) != nil else { return nil }
            return target
        }
    }
}

@MainActor @Observable
final class RemoteTerminal: RootConnection, TerminalModel {
    private(set) var frame = TerminalFrame()
    @ObservationIgnored private var emulator = TerminalEmulator()
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var lastDraw = ContinuousClock.now
    @ObservationIgnored private var dirty = false
    private let container: Bool

    init(_ environment: ToolEnvironment, place: TerminalPlace) {
        container = place != .server
        super.init(environment, place.destination)
    }

    override func opened(_ channel: any ToolChannel, lease: ToolLease) {
        emulator = TerminalEmulator()
        frame = emulator.frame
        reader = Task { [weak self] in
            var received = false
            do {
                while lease.valid {
                    guard let data = try await channel.read() else { break }
                    guard lease.valid, let self else { return }
                    if !data.isEmpty {
                        received = true
                        self.emulator.feed(data)
                        self.dirty = true
                    }
                    if self.dirty, ContinuousClock.now - self.lastDraw >= .milliseconds(34) {
                        self.frame = self.emulator.frame
                        self.dirty = false
                        self.lastDraw = .now
                    }
                    if data.isEmpty { try await Task.sleep(for: .milliseconds(16)) }
                }
            } catch {
                if lease.valid { self?.lost() }
                return
            }
            if lease.valid, let self {
                let noShell = self.container && (!received || self.emulator.frame.lines.prefix(4).contains {
                    $0.text.contains("executable file not found") || $0.text.contains("exec failed")
                })
                self.close()
                self.stage = .ended(noShell: noShell)
            }
        }
    }

    private func lost() {
        close()
        if ToolEnvironment.viewOnly { stage = .failed(.viewOnly) }
    }

    override func cleanUp() {
        reader?.cancel()
        reader = nil
        writer?.cancel()
        writer = nil
        dirty = false
        emulator = TerminalEmulator()
        frame = TerminalFrame()
    }

    private func enqueue(_ operation: @escaping @Sendable (any ToolChannel) async throws -> Void) {
        guard let channel, stage == .open else { return }
        guard !ToolEnvironment.viewOnly else { lost(); return }
        writer = Task { [weak self, writer, lease] in
            await writer?.value
            guard lease.valid, !Task.isCancelled else { return }
            do {
                guard !ToolEnvironment.viewOnly else { throw SSHFailure.blocked }
                try await operation(channel)
            } catch { if lease.valid { self?.lost() } }
        }
    }

    private func send(_ bytes: Data) {
        enqueue { [lease] channel in
            for offset in stride(from: 0, to: bytes.count, by: 32768) {
                guard lease.valid, !ToolEnvironment.viewOnly else { throw SSHFailure.blocked }
                try await channel.write(bytes.subdata(in: offset..<min(bytes.count, offset + 32768)))
            }
        }
    }

    func press(_ key: TerminalKey, control: Bool, alternate: Bool) {
        send(emulator.key(key, control: control, alternate: alternate))
    }
    func type(_ text: String, control: Bool, alternate: Bool) {
        send(emulator.typed(text, control: control, alternate: alternate))
    }
    func paste(_ text: String) { send(emulator.paste(text)) }
    func resize(columns: Int, rows: Int) {
        guard stage == .open else { return }
        let w = min(512, max(1, columns)), h = min(256, max(1, rows))
        emulator.resize(columns: w, rows: h)
        dirty = true
        enqueue { try await $0.resize(columns: w, rows: h) }
    }
}
