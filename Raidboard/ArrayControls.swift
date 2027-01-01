// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

extension ServerAction {
    var identifier: String {
        if case .archive(let item) = self { return "archive-" + item.id }
        if case .array(.correct, _) = self { return "action-ParityCorrect" }
        return "action-" + name
    }
}

extension ArrayAction {
    var title: LocalizedStringKey {
        switch self {
        case .start: "Start array"
        case .stop: "Stop array"
        case .check: "Check without corrections"
        case .correct: "Check and correct parity"
        case .pause: "Pause"
        case .resume: "Resume"
        case .cancel: "Cancel parity check"
        }
    }

    var icon: String {
        switch self {
        case .start, .resume: "play.fill"
        case .stop: "stop.fill"
        case .check: "checkmark.shield"
        case .correct: "pencil"
        case .pause: "pause.fill"
        case .cancel: "xmark"
        }
    }
}
