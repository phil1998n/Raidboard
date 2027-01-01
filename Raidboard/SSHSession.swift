// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Darwin
import Foundation
import RaidSSH

extension SSHGate {
    /// Production entry point. The UI provides two separate, cancellable prompts.
    func connect(review: @Sendable (SSHHost, SSHKey) async -> Bool,
                 password: @Sendable () async throws -> Data) async throws -> SSHSession {
        let session = SSHSession(current: current)
        try await start(session, approve: Self.deviceApproval, review: review, password: password)
        return session
    }
}

private enum SSHRuntime {
    static let ready = libssh2_init(0) == 0
}

/// Lives for one call of the library on its own queue.
private final class SSHSigner {
    let login: SSHLogin
    var failed = false
    init(_ login: SSHLogin) { self.login = login }
}

private func signForSSH(_ session: OpaquePointer?, _ signature: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
                        _ length: UnsafeMutablePointer<Int>?, _ data: UnsafePointer<UInt8>?, _ count: Int,
                        _ abstract: UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> Int32 {
    guard let signature, let length, let data, let owner = abstract?.pointee else { return -1 }
    let signer = Unmanaged<SSHSigner>.fromOpaque(owner).takeUnretainedValue()
    // The library frees the copy.
    guard let value = try? signer.login.sign(Data(bytes: data, count: count)), !value.isEmpty,
          let copy = malloc(value.count)?.assumingMemoryBound(to: UInt8.self) else {
        signer.failed = true
        return -1
    }
    value.copyBytes(to: copy, count: value.count)
    signature.pointee = copy
    length.pointee = value.count
    return 0
}

/// Owned by one dedicated serial executor. Blocking libssh2 calls never
/// occupy the UI or the cooperative Swift task pool.
private final class SSHHandles {
    var fd: Int32 = -1
    var session, channel, sftp: OpaquePointer?

    func close() {
        if fd >= 0 { _ = shutdown(fd, SHUT_RDWR) }
        if let session { libssh2_session_set_blocking(session, 1) }
        if let sftp { libssh2_sftp_shutdown(sftp) }
        if let channel { libssh2_channel_free(channel) }
        if let session { libssh2_session_free(session) }
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
        session = nil
        channel = nil
        sftp = nil
    }
    deinit { close() }
}

protocol ToolChannel: SSHHandshake {
    func read() async throws -> Data?
    func write(_ data: Data) async throws
    func resize(columns: Int, rows: Int) async throws
    func files(_ job: ShareJob, confirmed: Bool) async throws -> ShareResult
    /// Writes the whole output next to the running session. Throws unless it is complete.
    func export(_ destination: SSHDestination, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws
}

extension ToolChannel {
    func export(_ destination: SSHDestination, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        throw SSHFailure.invalid
    }
}

actor SSHSession: ToolChannel {
    private nonisolated let queue = DispatchSerialQueue(label: "Raidboard.SSH", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let handles = SSHHandles()
    private let current: @Sendable () -> Bool
    private enum Phase { case new, negotiated, authenticated, terminal, logs, files, closed }
    private var phase = Phase.new
    private let user: String
    /// Unraid only has root. A local test signs in as somebody else.
    init(current: @escaping @Sendable () -> Bool, user: String = "root") {
        self.current = current
        self.user = user
    }

    static var version: String? {
        guard SSHRuntime.ready, let raw = libssh2_version(0) else { return nil }
        return String(cString: raw)
    }

    private func check() throws {
        try Task.checkCancellation()
        guard current(), !UserDefaults.standard.bool(forKey: "server.viewOnly") else {
            disconnect()
            throw SSHFailure.blocked
        }
    }

    private func dial(_ host: SSHHost) throws -> Int32 {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        hints.ai_flags = AI_NUMERICSERV
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host.name, String(host.port), &hints, &head) == 0, let head else {
            throw SSHFailure.disconnected
        }
        defer { freeaddrinfo(head) }
        var refused = false
        var node: UnsafeMutablePointer<addrinfo>? = head
        let end = ContinuousClock.now + .seconds(10)
        while let address = node?.pointee, ContinuousClock.now < end {
            node = address.ai_next
            try check()
            let fd = socket(address.ai_family, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else { continue }
            var keep = false
            defer { if !keep { Darwin.close(fd) } }
            var flag: Int32 = 1
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, length) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { continue }
            if Darwin.connect(fd, address.ai_addr, address.ai_addrlen) != 0 {
                guard errno == EINPROGRESS else { refused = refused || errno == ECONNREFUSED; continue }
                var item = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                while ContinuousClock.now < end && poll(&item, 1, 100) == 0 { try check() }
                var error: Int32 = 0
                guard item.revents != 0, getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { continue }
                if error != 0 { refused = refused || error == ECONNREFUSED; continue }
                guard item.revents & Int16(POLLOUT) != 0 else { continue }
            }
            keep = true
            return fd
        }
        throw refused ? SSHFailure.refused : SSHFailure.disconnected
    }

    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        try check()
        guard phase == .new, SSHRuntime.ready, let session = libssh2_session_init_ex(nil,nil,nil,nil) else {
            throw SSHFailure.incompatible
        }
        handles.session = session
        libssh2_session_set_timeout(session, 12_000)
        libssh2_session_set_blocking(session, 1)
        let rsa = "rsa-sha2-512,rsa-sha2-256"
        let preferred = pinned.map { $0.algorithm == "ssh-rsa" ? rsa : $0.algorithm }
        let supported = ["ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521", rsa]
        let keys = ([preferred].compactMap { $0 } + supported.filter { $0 != preferred }).joined(separator: ",")
        let cipher = "aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes128-ctr"
        let mac = "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,hmac-sha2-256"
        let kex = "curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,diffie-hellman-group14-sha256"
        for (kind, list) in [(LIBSSH2_METHOD_KEX,kex), (LIBSSH2_METHOD_HOSTKEY,keys),
                             (LIBSSH2_METHOD_CRYPT_CS,cipher), (LIBSSH2_METHOD_CRYPT_SC,cipher),
                             (LIBSSH2_METHOD_MAC_CS,mac), (LIBSSH2_METHOD_MAC_SC,mac)] {
            guard libssh2_session_method_pref(session, kind, list) == 0 else { throw SSHFailure.incompatible }
        }
        handles.fd = try dial(host)
        try check()
        var size = 0
        guard libssh2_session_handshake(session, handles.fd) == 0,
              let bytes = libssh2_session_hostkey(session, &size, nil), (12...8192).contains(size) else {
            throw SSHFailure.disconnected
        }
        let key = try SSHKey(Data(bytes: bytes, count: size))
        phase = .negotiated
        return key
    }

    func authenticate(_ password: Data) throws {
        try check()
        guard phase == .negotiated, let session = handles.session else { throw SSHFailure.invalid }
        let result = password.withUnsafeBytes { bytes in
            libssh2_userauth_password_ex(session, user, UInt32(user.utf8.count), bytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                                         UInt32(bytes.count), nil)
        }
        guard result == 0, libssh2_userauth_authenticated(session) == 1 else { throw SSHFailure.rejected }
        phase = .authenticated
    }

    /// The library first asks whether the server knows the key. iOS only asks
    /// for Face ID or the passcode once it does.
    func authenticate(_ login: SSHLogin) throws {
        try check()
        guard phase == .negotiated, let session = handles.session else { throw SSHFailure.invalid }
        // The time for Face ID counts as well.
        libssh2_session_set_timeout(session, 90_000)
        defer { libssh2_session_set_timeout(session, 12_000) }
        let signer = SSHSigner(login)
        let owner = Unmanaged.passRetained(signer)
        defer { owner.release() }
        var abstract: UnsafeMutableRawPointer? = owner.toOpaque()
        let blob = [UInt8](login.blob)
        let result = libssh2_userauth_publickey(session, user, blob, blob.count, signForSSH, &abstract)
        if signer.failed { throw SSHFailure.blocked }
        try check()
        guard result == 0, libssh2_userauth_authenticated(session) == 1 else {
            throw result == LIBSSH2_ERROR_AUTHENTICATION_FAILED || result == LIBSSH2_ERROR_PUBLICKEY_UNVERIFIED
                ? SSHFailure.rejected : SSHFailure.disconnected
        }
        phase = .authenticated
    }

    func open(_ destination: SSHDestination) throws {
        try check()
        guard phase == .authenticated, let session = handles.session else { throw SSHFailure.invalid }
        if destination == .files {
            guard let sftp = libssh2_sftp_init(session) else { throw SSHFailure.incompatible }
            handles.sftp = sftp
            phase = .files
            return
        }
        let command = try destination.command()
        guard let channel = libssh2_channel_open_ex(session, "session", 7, 2_097_152, 32_768, nil, 0) else {
            throw SSHFailure.disconnected
        }
        handles.channel = channel
        guard libssh2_channel_handle_extended_data2(channel, LIBSSH2_CHANNEL_EXTENDED_DATA_MERGE) == 0 else {
            throw SSHFailure.incompatible
        }
        // Output only, without a terminal.
        let logs = switch destination {
        case .logs, .fullLog, .usage, .key: true
        default: false
        }
        if !logs {
            guard libssh2_channel_request_pty_ex(channel, "xterm-256color", 14, nil, 0, 80, 24, 0, 0) == 0 else {
                throw SSHFailure.incompatible
            }
        }
        try check()
        let status = command.map { libssh2_channel_process_startup(channel, "exec", 4, $0, UInt32($0.utf8.count)) }
            ?? libssh2_channel_process_startup(channel, "shell", 5, nil, 0)
        guard status == 0 else { throw SSHFailure.disconnected }
        phase = logs ? .logs : .terminal
    }

    func disconnect() {
        phase = .closed
        handles.close()
    }

    /// Empty data means no bytes are available yet. nil means EOF.
    func read() throws -> Data? {
        try check()
        guard let session = handles.session, let channel = handles.channel else { throw SSHFailure.disconnected }
        libssh2_session_set_blocking(session, 0)
        defer { libssh2_session_set_blocking(session, 1) }
        var bytes = Data(count: 32_768)
        let n = bytes.withUnsafeMutableBytes { raw in
            libssh2_channel_read_ex(channel, 0, raw.baseAddress?.assumingMemoryBound(to: CChar.self), raw.count)
        }
        if n == LIBSSH2_ERROR_EAGAIN { return Data() }
        guard n >= 0 else { throw SSHFailure.disconnected }
        if n == 0 && libssh2_channel_eof(channel) != 0 { return nil }
        return bytes.prefix(n)
    }

    func export(_ destination: SSHDestination, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        try check()
        guard phase == .logs, case .fullLog = destination, let command = try destination.command(), let session = handles.session,
              let channel = libssh2_channel_open_ex(session, "session", 7, 2_097_152, 32_768, nil, 0) else {
            throw SSHFailure.disconnected
        }
        // Closing the connection during a pause already frees every channel.
        defer { if handles.session == session { libssh2_channel_free(channel) } }
        guard libssh2_channel_process_startup(channel, "exec", 4, command, UInt32(command.utf8.count)) == 0 else {
            throw SSHFailure.disconnected
        }
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw SSHFailure.invalid
        }
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var total: Int64 = 0, reported = ContinuousClock.now
        var bytes = [CChar](repeating: 0, count: 32_768)
        while true {
            try check()
            guard handles.session == session else { throw SSHFailure.disconnected }
            libssh2_session_set_blocking(session, 0)
            let n = libssh2_channel_read_ex(channel, 0, &bytes, bytes.count)
            libssh2_session_set_blocking(session, 1)
            if n > 0 {
                try bytes.withUnsafeBytes { try output.write(contentsOf: $0.prefix(n)) }
                total += Int64(n)
                if ContinuousClock.now - reported > .milliseconds(300) { reported = .now; progress(total) }
                // The running session and a close get their turn.
                await Task.yield()
            } else if n == LIBSSH2_ERROR_EAGAIN { try await Task.sleep(for: .milliseconds(15)) }
            else if n == 0, libssh2_channel_eof(channel) != 0 { break }
            else if n == 0 { try await Task.sleep(for: .milliseconds(15)) }
            else { throw SSHFailure.disconnected }
        }
        guard handles.session == session, libssh2_channel_close(channel) == 0,
              libssh2_channel_get_exit_status(channel) == 0 else { throw SSHFailure.disconnected }
    }

    func write(_ data: Data) throws {
        guard phase == .terminal, let channel = handles.channel, data.count <= 65_536 else { throw SSHFailure.invalid }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                try check()
                let start = raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                let n = libssh2_channel_write_ex(channel, 0, start, raw.count - offset)
                guard n > 0 else { throw SSHFailure.disconnected }
                offset += n
            }
        }
    }

    func resize(columns: Int, rows: Int) throws {
        try check()
        guard phase == .terminal, let channel = handles.channel,
              (1...1024).contains(columns), (1...512).contains(rows) else { throw SSHFailure.invalid }
        guard libssh2_channel_request_pty_size_ex(channel, Int32(columns), Int32(rows), 0, 0) == 0 else {
            throw SSHFailure.disconnected
        }
    }

    func files(_ job: ShareJob, confirmed: Bool = false) throws -> ShareResult {
        try check()
        guard phase == .files, let channel = handles.sftp else { throw SSHFailure.invalid }
        let valid = { [current] in current() && !UserDefaults.standard.bool(forKey: "server.viewOnly") }
        let io = NativeSFTP(channel: channel, current: valid)
        let result = try ShareOperations(io: io, current: valid).run(job, confirmed: confirmed)
        try check()
        return result
    }

    #if DEBUG && targetEnvironment(simulator)
    static func fixtureHandshake(port: Int) async throws -> SSHKey {
        let session = SSHSession(current: { true })
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://127.0.0.1"),
            fingerprint: Array(repeating: "AA", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let profile = try SavedServer(name: "Fixture", certificate: cert, identity: .init(id: "example", hostname: "Fixture"))
        let host = try SSHHost(ReadingTarget(profile), port: port)
        do {
            let value = try await session.negotiate(host, pinned: nil)
            await session.disconnect()
            return value
        } catch {
            await session.disconnect()
            throw error
        }
    }

    /// Signed in to a local test service with a key.
    static func fixtureSession(port: Int, user: String, identity: SSHIdentity) async throws -> SSHSession {
        let session = SSHSession(current: { true }, user: user)
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://127.0.0.1"),
            fingerprint: Array(repeating: "AA", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let profile = try SavedServer(name: "Fixture", certificate: cert, identity: .init(id: "example", hostname: "Fixture"))
        do {
            _ = try await session.negotiate(SSHHost(ReadingTarget(profile), port: port), pinned: nil)
            try await session.authenticate(identity.login)
            return session
        } catch {
            await session.disconnect()
            throw error
        }
    }

    static func fixtureKeyLogin(port: Int, user: String, identity: SSHIdentity) async throws -> String {
        let session = try await fixtureSession(port: port, user: user, identity: identity)
        do {
            try await session.open(.key(.check))
            var text = Data()
            let end = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < end, let part = try await session.read() {
                text += part
                if part.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            }
            await session.disconnect()
            return String(decoding: text, as: UTF8.self)
        } catch {
            await session.disconnect()
            throw error
        }
    }
    #endif
}
