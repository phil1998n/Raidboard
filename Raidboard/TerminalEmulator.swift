// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

/// Streaming VT parser. Control strings are consumed here and never handed to UIKit.
struct TerminalEmulator: Sendable {
    private typealias Run = TerminalFrame.Run
    private typealias Line = TerminalFrame.Line
    private struct Row: Sendable {
        var id: Int
        var cells = [Run]()
        var line: Line {
            var runs = [Run]()
            for c in cells {
                if let p = runs.last, p.foreground == c.foreground, p.background == c.background,
                   p.bold == c.bold, p.underline == c.underline { runs[runs.count - 1].text += c.text }
                else { runs.append(c) }
            }
            return Line(id: id, runs: runs)
        }
    }
    private struct Screen: Sendable {
        var rows = [Row]()
        var x = 0, y = 0, top = 0, bottom = 0
        var saved = (0, 0)
    }
    private var screen = Screen()
    private var main: Screen?
    private var history = [Line]()
    private var next = 0
    private var style = Run(text: " ")
    private var inverse = false, hidden = false, wrap = true, insert = false
    private var application = false, bracketed = false
    private var width = 80, height = 24
    private enum State { case normal, escape, charset, csi, discard, string, stringEscape }
    private var state = State.normal
    private var parameters = ""
    private var partial = [UInt8]()
    private var expected = 0

    init(columns: Int = 80, rows: Int = 24) { resize(columns: columns, rows: rows) }

    var frame: TerminalFrame {
        let cursor = TerminalFrame.Cursor(line: screen.rows[screen.y].id, column: min(screen.x, width - 1))
        return TerminalFrame(lines: (main == nil ? history : []) + screen.rows.map(\.line), cursor: hidden ? nil : cursor)
    }

    private mutating func blank() -> Row {
        defer { next += 1 }
        return Row(id: next)
    }

    mutating func resize(columns: Int, rows: Int) {
        width = min(max(columns, 1), 512)
        height = min(max(rows, 1), 256)
        fit()
        if let prior = main {
            main = screen
            screen = prior
            fit()
            let resized = screen
            screen = main!
            main = resized
        }
    }

    private mutating func fit() {
        let cut = max(0, screen.y - height + 1)
        if cut > 0 {
            screen.rows.removeFirst(cut)
            screen.y -= cut
        }
        screen.rows = Array(screen.rows.prefix(height))
        while screen.rows.count < height { let row = blank(); screen.rows.append(row) }
        for i in screen.rows.indices where screen.rows[i].cells.count > width {
            screen.rows[i].cells.removeSubrange(width...)
        }
        screen.x = min(screen.x, width - 1)
        screen.top = 0
        screen.bottom = height - 1
    }

    private mutating func scroll(up: Bool, from: Int) {
        guard from <= screen.bottom else { return }
        let removed = screen.rows.remove(at: up ? from : screen.bottom)
        if up, from == 0, screen.bottom == height - 1, main == nil {
            history.append(removed.line)
            if history.count > 2000 { history.removeFirst(100) }
        }
        let index = up ? screen.bottom : from
        let row = blank()
        screen.rows.insert(row, at: index)
        // Reidentify displaced rows so IDs remain strictly increasing in display order.
        for i in (index + 1)..<height {
            screen.rows[i].id = next
            next += 1
        }
    }

    private mutating func advance(reverse: Bool = false) {
        if screen.y == (reverse ? screen.top : screen.bottom) { scroll(up: !reverse, from: screen.top) }
        else { screen.y = max(0, min(height - 1, screen.y + (reverse ? -1 : 1))) }
    }

    private mutating func put(_ scalar: Unicode.Scalar) {
        if CharacterSet.nonBaseCharacters.contains(scalar), screen.x > 0,
           screen.rows[screen.y].cells.count >= screen.x {
            let i = screen.x - 1
            if screen.rows[screen.y].cells[i].text.utf8.count < 64 {
                screen.rows[screen.y].cells[i].text.unicodeScalars.append(scalar)
            }
            return
        }
        if screen.x >= width {
            if wrap { screen.x = 0; advance() }
            else { screen.x = width - 1 }
        }
        let x = screen.x, y = screen.y
        while screen.rows[y].cells.count <= x { screen.rows[y].cells.append(Run(text: " ")) }
        var c = style
        if inverse {
            c.background = style.foreground ?? 0xeeeeee
            c.foreground = style.background ?? 0x111111
        }
        c.text = String(scalar)
        if insert {
            screen.rows[y].cells.insert(c, at: x)
            if screen.rows[y].cells.count > width { screen.rows[y].cells.removeLast() }
        } else { screen.rows[y].cells[x] = c }
        screen.x += 1
    }

    mutating func feed(_ data: Data) {
        for byte in data {
            if state == .normal, expected != 0 {
                if (0x80...0xbf).contains(byte) {
                    partial.append(byte)
                    if partial.count == expected {
                        let decoded = String(decoding: partial, as: UTF8.self)
                        for scalar in decoded.unicodeScalars where scalar.value > 159 { put(scalar) }
                        partial.removeAll(keepingCapacity: true)
                        expected = 0
                    }
                    continue
                }
                partial.removeAll(keepingCapacity: true)
                expected = 0
                put("\u{fffd}")
            }
            switch state {
            case .string, .stringEscape:
                if byte == 7 || (state == .stringEscape && byte == 92) { state = .normal }
                else { state = byte == 27 ? .stringEscape : .string }
            case .charset: state = .normal
            case .discard:
                if (64...126).contains(byte) { state = .normal }
            case .csi:
                if (64...126).contains(byte) { control(byte); state = .normal }
                else if (32...63).contains(byte), parameters.utf8.count < 128 {
                    parameters.unicodeScalars.append(Unicode.Scalar(byte))
                } else { state = .discard }
            case .escape:
                state = .normal
                switch byte {
                case 91: parameters = ""; state = .csi
                case 80, 88, 93, 94, 95: state = .string
                case 35, 37, 40...43: state = .charset
                case 55: screen.saved = (screen.x, screen.y)
                case 56: restore()
                case 68: advance()
                case 69: screen.x = 0; advance()
                case 77: advance(reverse: true)
                case 99:
                    let offset = next
                    self = TerminalEmulator(columns: width, rows: height)
                    next += offset
                    for i in screen.rows.indices { screen.rows[i].id += offset }
                default: break
                }
            case .normal:
                switch byte {
                case 8: screen.x = max(0, screen.x - 1)
                case 9: screen.x = min(width - 1, (screen.x / 8 + 1) * 8)
                case 10...12: advance()
                case 13: screen.x = 0
                case 27: state = .escape
                case 32...126: put(Unicode.Scalar(byte))
                case 194...244:
                    partial = [byte]
                    expected = byte < 224 ? 2 : (byte < 240 ? 3 : 4)
                case 128...255: put("\u{fffd}")
                default: break
                }
            }
        }
    }

    private mutating func restore() {
        screen.x = min(width - 1, screen.saved.0)
        screen.y = min(height - 1, screen.saved.1)
    }

    private mutating func erase(_ mode: Int, display: Bool) {
        let y = screen.y, x = min(width - 1, screen.x)
        if display {
            if mode == 3 { history.removeAll(); return }
            for i in screen.rows.indices where mode == 2 || (mode == 0 && i > y) || (mode == 1 && i < y) {
                screen.rows[i].cells.removeAll()
            }
        }
        switch mode {
        case 0:
            if x < screen.rows[y].cells.count { screen.rows[y].cells.removeSubrange(x...) }
        case 1:
            for i in 0..<min(x + 1, screen.rows[y].cells.count) { screen.rows[y].cells[i] = style }
        case 2: screen.rows[y].cells.removeAll()
        default: break
        }
    }

    private mutating func control(_ byte: UInt8) {
        let privateMode = parameters.first == "?"
        let params = parameters.dropFirst(privateMode ? 1 : 0)
        guard params.allSatisfy({ $0.isNumber || $0 == ";" }) else { return }
        let p = params.split(separator: ";", omittingEmptySubsequences: false).map { min(65535, Int($0) ?? 0) }
        let first = p.first ?? 0, n = max(1, first), second = p.count >= 2 ? p[1] : 0
        let y = screen.y, x = min(screen.x, width - 1)
        switch Unicode.Scalar(byte) {
        case "A": screen.y = max(0, y - n)
        case "B", "e": screen.y = min(height - 1, y + n)
        case "C", "a": screen.x = min(width - 1, x + n)
        case "D": screen.x = max(0, x - n)
        case "E": screen.y = min(height - 1, y + n); screen.x = 0
        case "F": screen.y = max(0, y - n); screen.x = 0
        case "G", "\u{60}": screen.x = min(width, n) - 1
        case "H", "f": screen.y = min(height, n) - 1; screen.x = min(width, max(1, second)) - 1
        case "d": screen.y = min(height, n) - 1
        case "J": erase(first, display: true)
        case "K": erase(first, display: false)
        case "r":
            let last = second == 0 ? height : second
            if n < last, last <= height {
                screen.top = n - 1; screen.bottom = last - 1
                screen.x = 0; screen.y = 0
            }
        case "L", "M", "S", "T":
            let from = byte == 76 || byte == 77 ? y : screen.top
            guard (screen.top...screen.bottom).contains(from) else { return }
            for _ in 0..<min(n, screen.bottom - from + 1) { scroll(up: byte == 77 || byte == 83, from: from) }
        case "@", "P", "X":
            var cells = screen.rows[y].cells
            while cells.count < width { cells.append(style) }
            let end = min(width, x + n)
            if byte == 64 { cells.insert(contentsOf: repeatElement(style, count: end - x), at: x) }
            if byte == 80 { cells.removeSubrange(x..<end) }
            if byte == 88 { for i in x..<end { cells[i] = style } }
            screen.rows[y].cells = Array(cells.prefix(width))
        case "s": screen.saved = (x, y)
        case "u": restore()
        case "m": colors(p)
        case "h", "l":
            let on = byte == 104
            for number in p {
                if !privateMode { if number == 4 { insert = on }; continue }
                switch number {
                case 1: application = on
                case 7: wrap = on
                case 25: hidden = !on
                case 2004: bracketed = on
                case 47, 1047, 1049:
                    if on, main == nil { main = screen; screen = Screen(); fit() }
                    if !on, let saved = main { screen = saved; main = nil }
                default: break
                }
            }
        default: break
        }
    }

    private static func palette(_ index: Int) -> UInt32? {
        guard (0...255).contains(index) else { return nil }
        if index < 16 {
            return [0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x0000EE, 0xCD00CD, 0x00CDCD, 0xE5E5E5,
                    0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C5CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF][index]
        }
        if index > 231 { return UInt32(8 + (index - 232) * 10) * 0x010101 }
        let v = index - 16
        let levels: [UInt32] = [0, 95, 135, 175, 215, 255]
        return (levels[v / 36] << 16) | (levels[(v / 6) % 6] << 8) | levels[v % 6]
    }

    private mutating func colors(_ p: [Int]) {
        var i = 0
        while i < p.count {
            let code = p[i]
            i += 1
            switch code {
            case 0: style = Run(text: " "); inverse = false
            case 1, 22: style.bold = code == 1
            case 4, 24: style.underline = code == 4
            case 7, 27: inverse = code == 7
            case 30...37, 90...97: style.foreground = Self.palette(code < 90 ? code - 30 : code - 82)
            case 40...47, 100...107: style.background = Self.palette(code < 100 ? code - 40 : code - 92)
            case 39: style.foreground = nil
            case 49: style.background = nil
            case 38, 48:
                let color: UInt32?
                if i + 1 < p.count, p[i] == 5 {
                    color = Self.palette(p[i + 1])
                    i += 2
                } else if i + 3 < p.count, p[i] == 2, p[(i+1)...(i+3)].allSatisfy({ $0 < 256 }) {
                    color = UInt32(p[i + 1] * 65536 + p[i + 2] * 256 + p[i + 3])
                    i += 4
                } else { return }
                if code == 38 { style.foreground = color } else { style.background = color }
            default: break
            }
        }
    }

    func key(_ key: TerminalKey, control: Bool, alternate: Bool) -> Data {
        let esc = "\u{1b}"
        let cursor = application ? esc + "O" : esc + "["
        let value: String
        switch key {
        case .escape: value = esc
        case .tab: value = "\t"
        case .enter: value = "\r"
        case .backspace: value = control ? "\u{08}" : "\u{7f}"
        case .pageUp, .pageDown:
            value = esc + "[" + (key == .pageUp ? "5" : "6") + (control ? ";5~" : "~")
        default:
            let suffix: [TerminalKey: String] = [.left: "D", .right: "C", .up: "A", .down: "B", .home: "H", .end: "F"]
            value = (control ? esc + "[1;5" : cursor) + (suffix[key] ?? "")
        }
        return Data(((alternate ? esc : "") + value).utf8)
    }

    func typed(_ text: String, control: Bool, alternate: Bool) -> Data {
        var result = Data()
        if alternate { result.append(27) }
        for b in text.utf8 {
            if control && (b == 32 || (64...95).contains(b) || (97...122).contains(b)) { result.append(b & 31) }
            else if control && b == 63 { result.append(127) }
            else { result.append(b) }
        }
        return result
    }

    func paste(_ text: String) -> Data {
        // Embedded ESC/C1 must not let pasted text terminate the bracket early.
        let safe = text.unicodeScalars.filter { $0.value != 27 && $0.value != 155 }
        let value = String(safe)
        return Data((bracketed ? "\u{1b}[200~" + value + "\u{1b}[201~" : value).utf8)
    }
}
