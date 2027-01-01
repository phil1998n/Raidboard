// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import RaidSSH

/// Only created inside SSHSession's serial executor. lstat avoids following
/// existing links. SFTP v3 cannot make a directory traversal race-free.
struct NativeSFTP: ShareIO {
    let channel: OpaquePointer
    let current: () -> Bool

    private func check() throws {
        try Task.checkCancellation()
        guard current() else { throw SSHFailure.blocked }
    }

    func info(_ path: String) throws -> (kind: ShareEntry.Kind, size: UInt64?)? {
        try check()
        var attributes = LIBSSH2_SFTP_ATTRIBUTES()
        let status = libssh2_sftp_stat_ex(channel, path, UInt32(path.utf8.count), LIBSSH2_SFTP_LSTAT, &attributes)
        if status != 0 {
            if status == LIBSSH2_ERROR_SFTP_PROTOCOL, libssh2_sftp_last_error(channel) == LIBSSH2_FX_NO_SUCH_FILE { return nil }
            throw ShareFileError.unreadable
        }
        guard attributes.flags & UInt(LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0 else { throw ShareFileError.unreadable }
        let kind: ShareEntry.Kind
        switch attributes.permissions & 0o170000 {
        case 0o100000: kind = .file
        case 0o040000: kind = .directory
        case 0o120000: kind = .link
        default: kind = .other
        }
        let sized = attributes.flags & UInt(LIBSSH2_SFTP_ATTR_SIZE) != 0
        return (kind, sized && kind == .file ? attributes.filesize : nil)
    }

    func modified(_ path: String) throws -> Date? {
        try check()
        var attributes = LIBSSH2_SFTP_ATTRIBUTES()
        guard libssh2_sftp_stat_ex(channel, path, UInt32(path.utf8.count), LIBSSH2_SFTP_LSTAT, &attributes) == 0,
              attributes.flags & UInt(LIBSSH2_SFTP_ATTR_ACMODTIME) != 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(attributes.mtime))
    }

    func list(_ path: String) throws -> [String] {
        try check()
        guard let handle = libssh2_sftp_open_ex(channel, path, UInt32(path.utf8.count), 0, 0,
                                                LIBSSH2_SFTP_OPENDIR) else { throw ShareFileError.unreadable }
        defer { libssh2_sftp_close_handle(handle) }
        var result = [String]()
        var name = [CChar](repeating: 0, count: 4096)
        while true {
            try check()
            let size = libssh2_sftp_readdir_ex(handle, &name, 4096, nil, 0, nil)
            if size == 0 { return result }
            guard size > 0 else { throw ShareFileError.unreadable }
            guard result.count < 10_000 else { throw ShareFileError.tooLarge }
            guard size <= 255, let text = String(bytes: name.prefix(Int(size)).map({ UInt8(bitPattern: $0) }),
                                                  encoding: .utf8), text != ".", text != ".." else { continue }
            result.append(text)
        }
    }

    func read(_ path: String, limit: Int) throws -> Data {
        var data = Data()
        try stream(path) { chunk in
            guard data.count + chunk.count <= limit else { throw ShareFileError.tooLarge }
            data.append(chunk)
        }
        return data
    }

    func stream(_ path: String, receive: (Data) throws -> Void) throws {
        try check()
        guard let handle = libssh2_sftp_open_ex(channel, path, UInt32(path.utf8.count), UInt(LIBSSH2_FXF_READ), 0,
                                                LIBSSH2_SFTP_OPENFILE) else { throw ShareFileError.unreadable }
        defer { libssh2_sftp_close_handle(handle) }
        var attrs = LIBSSH2_SFTP_ATTRIBUTES()
        guard libssh2_sftp_fstat_ex(handle, &attrs, 0) == 0, attrs.permissions & 0o170000 == 0o100000 else {
            throw ShareFileError.outside
        }
        var block = [CChar](repeating: 0, count: 32768)
        while true {
            try check()
            let count = libssh2_sftp_read(handle, &block, 32768)
            guard count >= 0 else { throw ShareFileError.unreadable }
            if count == 0 { return }
            try block.withUnsafeBytes { try receive(Data($0.prefix(count))) }
        }
    }

    func create(_ path: String) throws {
        try check()
        guard libssh2_sftp_mkdir_ex(channel, path, UInt32(path.utf8.count), 0o700) == 0 else {
            throw ShareFileError.conflict
        }
    }

    func remove(_ path: String, directory: Bool) throws {
        try check()
        guard path.contains("/.Raidboard-Trash/") else { throw ShareFileError.protected }
        let status = directory ? libssh2_sftp_rmdir_ex(channel, path, UInt32(path.utf8.count))
                               : libssh2_sftp_unlink_ex(channel, path, UInt32(path.utf8.count))
        guard status == 0 else { throw ShareFileError.changed }
    }

    // Only called after successfully creating this exact random staging file.
    // The owning actor still holds the channel even when its task was cancelled.
    func discardPart(_ path: String) {
        let parts = path.components(separatedBy: "/")
        let prefix = ".raidboard-part-"
        guard parts.starts(with: ["", "mnt", "user"]), parts.count >= 5, let name = parts.last,
              name.hasPrefix(prefix), UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
              let parent = try? SharePath(Array(parts.dropFirst(3).dropLast())) else { return }
        for length in 0...parent.parts.count {
            let ancestor = (["/mnt/user"] + parent.parts.prefix(length)).joined(separator: "/")
            var attrs = LIBSSH2_SFTP_ATTRIBUTES()
            guard libssh2_sftp_stat_ex(channel, ancestor, UInt32(ancestor.utf8.count), LIBSSH2_SFTP_LSTAT, &attrs) == 0,
                  attrs.permissions & 0o170000 == 0o040000 else { return }
        }
        _ = libssh2_sftp_unlink_ex(channel, path, UInt32(path.utf8.count))
    }

    func putNew(_ path: String, data: Data) throws {
        var pending: Data? = data
        try writeNew(path) { defer { pending = nil }; return pending }
    }

    func writeNew(_ path: String, next: () throws -> Data?) throws {
        try check()
        let flags = UInt(LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL)
        guard let handle = libssh2_sftp_open_ex(channel, path, UInt32(path.utf8.count), flags, 0o600,
                                                LIBSSH2_SFTP_OPENFILE) else { throw ShareFileError.conflict }
        do {
            while let data = try next() {
                try data.withUnsafeBytes { bytes in
                    var offset = 0
                    while offset < bytes.count {
                        try check()
                        let start = bytes.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                        let count = libssh2_sftp_write(handle, start, min(bytes.count - offset, 32768))
                        guard count > 0 else { throw ShareFileError.changed }
                        offset += count
                    }
                }
            }
        } catch {
            libssh2_sftp_close_handle(handle)
            discardPart(path)
            throw error
        }
        guard libssh2_sftp_close_handle(handle) == 0 else {
            discardPart(path)
            throw ShareFileError.changed
        }
    }

    func renameExclusive(_ source: String, _ destination: String) throws {
        try check()
        // The convenience macro requests overwrite. SFTP v3 with zero
        // flags must fail if another client has already created the name.
        guard libssh2_sftp_rename_ex(channel, source, UInt32(source.utf8.count),
                                     destination, UInt32(destination.utf8.count), 0) == 0 else {
            if try info(destination) != nil { throw ShareFileError.conflict }
            throw ShareFileError.changed
        }
    }
}
