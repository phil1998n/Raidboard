// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

private extension Color {
    static let terminal = Color(red: 20 / 255, green: 18 / 255, blue: 18 / 255)
    static let terminalText = Color(red: 246 / 255, green: 244 / 255, blue: 243 / 255)
    static let terminalKey = Color(red: 45 / 255, green: 42 / 255, blue: 41 / 255)
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct TerminalScreen: View {
    let model: any TerminalModel
    let place: TerminalPlace
    let server: String
    @Environment(\.dismiss) private var dismiss

    private var title: Text {
        switch place {
        case .server: Text("Terminal")
        case .container(_, let name): Text(verbatim: name)
        }
    }

    var body: some View {
        if model.stage == .open {
            OpenTerminal(model: model, title: title, close: { dismiss() })
        } else {
            NavigationStack {
                SSHSteps(model: model, server: server, leave: { dismiss() })
                    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolClose { dismiss() } }
            }
        }
    }
}

private struct OpenTerminal: View {
    let model: any TerminalModel
    let title: Text
    let close: () -> Void
    @State private var typing = true
    /// The two switches apply to the next key only.
    @State private var control = false
    @State private var alternate = false

    private func press(_ key: TerminalKey) { press(key, control, alternate) }
    private func press(_ key: TerminalKey, _ control: Bool, _ alternate: Bool) {
        model.press(key, control: control, alternate: alternate)
        release()
    }
    private func type(_ text: String, _ hardControl: Bool = false, _ hardAlternate: Bool = false) {
        model.type(text, control: control || hardControl, alternate: alternate || hardAlternate)
        release()
    }
    private func release() { control = false; alternate = false }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: close) { RoundLabel(symbol: "xmark", fill: .terminalKey, tint: .terminalText, size: 48) }
                    .accessibilityLabel("Close").accessibilityIdentifier("closeTool")
                title.font(.raidSection).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button { typing.toggle() } label: {
                    RoundLabel(symbol: typing ? "keyboard.chevron.compact.down" : "keyboard", fill: .terminalKey,
                               tint: .terminalText, size: 48)
                }
                .accessibilityLabel(typing ? "Hide keyboard" : "Show keyboard").accessibilityIdentifier("terminalKeyboard")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            TerminalText(frame: model.frame) { model.resize(columns: $0, rows: $1) }
                .contentShape(Rectangle())
                .onTapGesture { typing = true }
            keys
        }
        .buttonStyle(.raid)
        .foregroundStyle(Color.terminalText)
        .background {
            KeyCatcher(active: $typing, type: type, press: press).frame(width: 1, height: 1)
            Color.terminal.ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(false)
    }

    private var keys: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                key("Esc") { press(.escape) }
                key("Tab") { press(.tab) }
                key("Ctrl", active: control) { control.toggle() }
                key("Alt", active: alternate) { alternate.toggle() }
                symbol("arrow.left", "Left") { press(.left) }
                symbol("arrow.up", "Up") { press(.up) }
                symbol("arrow.down", "Down") { press(.down) }
                symbol("arrow.right", "Right") { press(.right) }
                ForEach(["/", "-", "|", "~"], id: \.self) { character in key(character) { type(character) } }
                symbol("doc.on.clipboard", "Paste") {
                    if let text = UIPasteboard.general.string, !text.isEmpty { model.paste(text) }
                }
                key("Home") { press(.home) }
                key("End") { press(.end) }
                key("PgUp") { press(.pageUp) }
                key("PgDn") { press(.pageDown) }
            }.padding(.horizontal, 8).padding(.vertical, 6)
        }.scrollIndicators(.hidden)
    }

    private func key(_ label: String, active: Bool? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label).font(.raid(15, .medium, relativeTo: .footnote))
                .foregroundStyle(active == true ? Color.ink : .terminalText)
                .padding(.horizontal, 12).frame(minWidth: 46, minHeight: 46)
                .background(active == true ? Color.raidOrange : .terminalKey, in: .rect(cornerRadius: 15))
        }
        .accessibilityAddTraits(active == true ? .isSelected : [])
        .accessibilityIdentifier("key-" + label)
    }

    private func symbol(_ name: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 16, weight: .medium)).frame(width: 46, height: 46)
                .background(Color.terminalKey, in: .rect(cornerRadius: 15))
        }.accessibilityLabel(label)
    }
}

/// Draws the frame and reports how many characters fit.
private struct TerminalText: View {
    let frame: TerminalFrame
    let resize: (Int, Int) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let font = UIFont.monospacedSystemFont(ofSize: size.isAccessibilitySize ? 19 : (size > .xLarge ? 15 : 13), weight: .regular)
        let cell = CGSize(width: ("M" as NSString).size(withAttributes: [.font: font]).width, height: ceil(font.lineHeight))
        GeometryReader { proxy in
            let columns = max(1, Int((proxy.size.width - 16) / cell.width)), rows = max(1, Int(proxy.size.height / cell.height))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(frame.lines) { line in
                        Row(line: line, cursor: frame.cursor?.line == line.id ? frame.cursor?.column : nil, font: font, cell: cell)
                            .equatable()
                    }
                }.padding(.horizontal, 8)
            }
            .defaultScrollAnchor(.bottom)
            // A new session starts at the top like every terminal.
            .defaultScrollAnchor(.top, for: .alignment)
            .accessibilityIdentifier("terminalText")
            .onChange(of: [columns, rows], initial: true) { _, fit in resize(fit[0], fit[1]) }
        }
    }

    private struct Row: View, Equatable {
        let line: TerminalFrame.Line
        let cursor: Int?
        let font: UIFont
        let cell: CGSize

        private var text: AttributedString {
            line.runs.reduce(into: AttributedString()) { result, run in
                var part = AttributedString(run.text)
                part.font = run.bold ? Font(font).bold() : Font(font)
                if let color = run.foreground { part.foregroundColor = Color(rgb: color) }
                if let color = run.background { part.backgroundColor = Color(rgb: color) }
                if run.underline { part.underlineStyle = .single }
                result += part
            }
        }

        var body: some View {
            Text(text).lineLimit(1).fixedSize()
                .frame(height: cell.height, alignment: .leading)
                .background(alignment: .leading) {
                    if let cursor {
                        Rectangle().fill(Color.raidOrange.opacity(0.75)).frame(width: cell.width, height: cell.height)
                            .offset(x: CGFloat(cursor) * cell.width)
                    }
                }
        }
    }
}

/// Receives the keyboard without a text field: no suggestions, no history.
private struct KeyCatcher: UIViewRepresentable {
    @Binding var active: Bool
    let type: (String, Bool, Bool) -> Void
    let press: (TerminalKey, Bool, Bool) -> Void

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.type = type
        view.press = press
        view.ended = { active = false }
        view.wanted = active
        // Changing the responder while SwiftUI updates would re-enter it.
        DispatchQueue.main.async { view.follow() }
    }

    final class Catcher: UIView, UIKeyInput {
        var type: (String, Bool, Bool) -> Void = { _, _, _ in }
        var press: (TerminalKey, Bool, Bool) -> Void = { _, _, _ in }
        var ended: () -> Void = {}
        var wanted = false
        let hasText = true
        var autocorrectionType = UITextAutocorrectionType.no
        var autocapitalizationType = UITextAutocapitalizationType.none
        var spellCheckingType = UITextSpellCheckingType.no
        var smartQuotesType = UITextSmartQuotesType.no
        var smartDashesType = UITextSmartDashesType.no
        var smartInsertDeleteType = UITextSmartInsertDeleteType.no
        var keyboardAppearance = UIKeyboardAppearance.dark
        override var canBecomeFirstResponder: Bool { true }

        func follow() {
            guard window != nil, wanted != isFirstResponder else { return }
            if wanted { _ = becomeFirstResponder() } else { _ = resignFirstResponder() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.follow() }
        }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned, wanted { wanted = false; DispatchQueue.main.async { [ended] in ended() } }
            return resigned
        }

        func insertText(_ text: String) {
            if text == "\n" { press(.enter, false, false) } else { type(text, false, false) }
        }
        func deleteBackward() { press(.backspace, false, false) }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var rest = presses
            for item in presses {
                guard let key = item.key else { continue }
                let control = key.modifierFlags.contains(.control), alternate = key.modifierFlags.contains(.alternate)
                let special: TerminalKey? = switch key.keyCode {
                case .keyboardEscape: .escape
                case .keyboardTab: .tab
                case .keyboardLeftArrow: .left
                case .keyboardRightArrow: .right
                case .keyboardUpArrow: .up
                case .keyboardDownArrow: .down
                case .keyboardHome: .home
                case .keyboardEnd: .end
                case .keyboardPageUp: .pageUp
                case .keyboardPageDown: .pageDown
                default: nil
                }
                if let special { press(special, control, alternate); rest.remove(item) }
                else if control, !key.charactersIgnoringModifiers.isEmpty {
                    type(key.charactersIgnoringModifiers, true, alternate); rest.remove(item)
                }
            }
            if !rest.isEmpty { super.pressesBegan(rest, with: event) }
        }
    }
}
