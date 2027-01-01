// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

enum ShareFileError: Error, Equatable { case invalid, outside, protected, missing, conflict, changed, tooLarge, unreadable, folders, sizeMismatch, noSpace }

struct SharePath: Sendable, Equatable {
    let parts: [String]
    var absolute: String { (["/mnt/user"] + parts).joined(separator: "/") }
    var name: String { parts.last ?? "" }
    var needsCare: Bool { parts.first == "appdata" || parts.first == "domains" }
    init(_ parts: [String] = []) throws {
        guard parts.count <= 100, parts.allSatisfy({ component in
            (1...255).contains(component.utf8.count) && ![".", "..", ".Raidboard-Trash"].contains(component) &&
                !component.hasPrefix(".raidboard-part-") && !component.contains("/") && !component.contains("\\") &&
                !component.contains("\u{fffd}") && !component.unicodeScalars.contains {
                    $0.properties.isDefaultIgnorableCodePoint || CharacterSet.controlCharacters.contains($0)
                }
        }), parts.reduce(10, { $0 + 1 + $1.utf8.count }) < 4096 else { throw ShareFileError.invalid }
        self.parts = parts
    }

    static func == (left: Self, right: Self) -> Bool { left.absolute.utf8.elementsEqual(right.absolute.utf8) }
    var parent: Self { get throws { try Self(Array(parts.dropLast())) } }

    func child(_ name: String) throws -> Self { try Self(parts + [name]) }

    func changeable(confirmed: Bool) throws {
        guard parts.count > 1, parts.first != "system", !needsCare || confirmed else { throw ShareFileError.protected }
    }

    func moving(to new: Self, confirmed: Bool) throws {
        try changeable(confirmed: confirmed)
        try new.changeable(confirmed: confirmed)
        guard !new.parts.starts(with: parts) else { throw ShareFileError.conflict }
    }

    func validate(directory: Bool, lookup: (String) throws -> ShareEntry.Kind?) throws {
        for depth in 0...parts.count {
            let item = (["/mnt/user"] + parts.prefix(depth)).joined(separator: "/")
            guard let found = try lookup(item) else { throw ShareFileError.missing }
            let expected: ShareEntry.Kind = depth < parts.count || directory ? .directory : .file
            guard found == expected else { throw ShareFileError.outside }
        }
    }
}

struct ShareEntry: Sendable, Equatable {
    enum Kind: Sendable { case file, directory, link, other }
    let path: SharePath
    let kind: Kind
    let size: UInt64?
    var modified: Date?
}
