// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Only a wire substitute. The tool factory, gate, prompt continuations,
/// emulator, folder controller and lifetime are the shipping implementations.
actor OfflineToolChannel: ToolChannel {
    private var sent = false
    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        guard host.name == "dashboard.invalid" else { throw SSHFailure.invalid }
        let algorithm = Data("ssh-ed25519".utf8)
        return try SSHKey(Data([0,0,0,11]) + algorithm + Data([0,0,0,32]) + Data(repeating: 3, count: 32))
    }
    func authenticate(_ password: Data) throws {
        guard !password.isEmpty else { throw SSHFailure.rejected }
    }
    func authenticate(_ login: SSHLogin) throws {
        guard try !login.sign(login.blob).isEmpty else { throw SSHFailure.rejected }
    }
    private var errand = false
    func open(_ destination: SSHDestination) throws {
        if case .key(let order) = destination { _ = try order.command(); errand = true }
    }
    func read() -> Data? {
        defer { sent = true }
        if errand { return sent ? nil : Data((SSHKeyOrder.done + "\n").utf8) }
        return sent ? Data() : Data("\u{1B}[32mTerminal lab\u{1B}[0m\r\n".utf8)
    }
    func write(_ data: Data) {}
    func resize(columns: Int, rows: Int) {}
    func disconnect() {}
    func files(_ job: ShareJob, confirmed: Bool) throws -> ShareResult {
        guard case .list(let path) = job else { throw ShareFileError.protected }
        if path.parts.isEmpty {
            return .entries([ShareEntry(path: try path.child("media"), kind: .directory, size: nil)])
        }
        return .entries([ShareEntry(path: try path.child("lab.txt"), kind: .file, size: 12)])
    }
}
#endif
