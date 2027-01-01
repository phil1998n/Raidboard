// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

final class ShareFilesTests: XCTestCase {
    func testUnsafeComponentsAndReservedTrashCannotBecomePaths() throws {
        let share = try SharePath(["media"])
        for bad in ["..", ".", "", "x/y", "\u{0}", "a\nb", ".Raidboard-Trash", "\u{202e}txt",
                    "\u{fffd}", String(repeating: "ä", count: 128)] {
            XCTAssertThrowsError(try share.child(bad))
        }
        let nested = try share.child("Jan '27").child("Grüße.txt")
        XCTAssertEqual(nested.absolute, "/mnt/user/media/Jan '27/Grüße.txt")
        XCTAssertNotEqual(try share.child("é"), try share.child("e\u{301}"))
    }

    func testMoveBlocksSelfDescendantsAndProtectedShares() throws {
        let source = try SharePath(["media","photos"])
        for parts in [["media"], ["system","abc"], ["appdata","app"], ["domains","vm"],
                      ["media","photos"], ["media","photos","nested"]] {
            XCTAssertThrowsError(try source.moving(to: SharePath(parts), confirmed: false))
        }
        XCTAssertThrowsError(try SharePath(["system","abc"]).changeable(confirmed: true))
        try source.moving(to: SharePath(["media","photos2"]), confirmed: false)
        try source.moving(to: SharePath(["appdata","photos"]), confirmed: true)
    }

    func testSymlinkAtAnyAncestorIsRejectedBeforeOpeningFile() throws {
        let target = try SharePath(["media","photos","readme"])
        for path in ["/mnt/user","/mnt/user/media","/mnt/user/media/photos"] {
            var opened = [String]()
            XCTAssertThrowsError(try target.validate(directory: false) { key in
                opened.append(key)
                if key == path { return .other }
                return key == target.absolute ? .file : .directory
            })
            XCTAssertEqual(opened.last, path)
        }
    }
}
