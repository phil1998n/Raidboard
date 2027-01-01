// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

final class TerminalEmulatorTests: XCTestCase {
    func testSplitUTF8ControlsAndAttributes() {
        var vt = TerminalEmulator(columns: 18, rows: 4)
        for b in "ö\u{1b}[1;4;91;48;5;21mä\u{1b}[38;2;1;2;3m€\u{1b}[0m!".utf8 {
            vt.feed(Data([b]))
        }
        let line = vt.frame.lines[0]
        XCTAssertEqual(line.text, "öä€!")
        XCTAssertEqual(line.runs.count, 4)
        XCTAssertEqual(line.runs[1].foreground, 0xff0000)
        XCTAssertEqual(line.runs[1].background, 0x0000ff)
        XCTAssertTrue(line.runs[1].bold && line.runs[1].underline)
        XCTAssertEqual(line.runs[2].foreground, 0x010203)
        vt.feed(Data("\u{1b}]52;c;ignored\u{7}\u{1b}Pignored\u{1b}\\\u{1b}[2D\u{1b}[K".utf8))
        XCTAssertEqual(vt.frame.lines[0].text, "öä")
    }

    func testRegionAlternateScreenAndCursor() {
        var vt = TerminalEmulator(columns: 5, rows: 4)
        vt.feed(Data("a\r\nb\r\nc\r\nd\u{1b}[2;3r\u{1b}[3;1H\nx".utf8))
        XCTAssertEqual(vt.frame.lines.map(\.text), ["a","c","x","d"])
        let saved = vt.frame
        XCTAssertEqual(saved.cursor?.line, saved.lines[2].id)
        vt.feed(Data("\u{1b}[?1049h\u{1b}[?25ltop".utf8))
        XCTAssertNil(vt.frame.cursor)
        XCTAssertEqual(vt.frame.lines.first?.text, "top")
        vt.feed(Data("\u{1b}[?25h\u{1b}[?1049l".utf8))
        XCTAssertEqual(vt.frame, saved)
        vt.feed(Data(String(repeating: "\u{1b}[r\u{1b}[4;1H\r\n", count: 2101).utf8))
        let ids = vt.frame.lines.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.sorted(), ids)
        XCTAssertLessThanOrEqual(ids.count, 2004)
        XCTAssertEqual(vt.frame.cursor?.line, ids.last)
        vt.resize(columns: 1, rows: 1)
        vt.feed(Data("\u{1b}[999;999H\u{1b}[500Pz".utf8))
        XCTAssertEqual(vt.frame.lines.last?.text, "z")
    }

    func testApplicationKeysAndPaste() {
        var vt = TerminalEmulator()
        XCTAssertEqual(vt.key(.up, control: false, alternate: false), Data([27,91,65]))
        XCTAssertEqual(vt.typed("c", control: true, alternate: true), Data([27,3]))
        vt.feed(Data("\u{1b}[?1h\u{1b}[?2004h".utf8))
        XCTAssertEqual(vt.key(.up, control: false, alternate: false), Data([27,79,65]))
        XCTAssertEqual(vt.paste("a\u{1b}[201~b"), Data("\u{1b}[200~a[201~b\u{1b}[201~".utf8))
    }

    func testOnlyFullContainerIDsReachShell() throws {
        let id = String(repeating: "b", count: 64)
        let good = TerminalPlace.container(id: "docker:container:" + id, name: "test")
        XCTAssertEqual(good.destination, .shell(id: id, name: "test"))
        for bad in ["", "docker:a", "name;" + id, "docker:" + id + "\n", " bad:" + id] {
            XCTAssertNil(TerminalPlace.container(id: bad, name: "test").destination)
        }
    }
}
