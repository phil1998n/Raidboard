// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ParityReading: View {
    let check: ParityCheck
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Parity check").font(.title2.bold())
                Spacer(minLength: 0)
                if !stale, let progress = check.progress {
                    Text(verbatim: (Double(progress) / 100).formatted(.percent.precision(.fractionLength(0))))
                        .font(.title3.bold().monospacedDigit())
                        .accessibilityIdentifier("parityPercent")
                }
            }
            Group {
                if stale && check.active { Text("Unavailable") }
                else { parityStatus(check.status) }
            }
            .font(.headline)
            .foregroundStyle(check.status == "FAILED" ? Color.red : Color.secondary)
            .accessibilityIdentifier("parityPhase")
            if !stale, check.active {
                if let progress = check.progress {
                    ProgressView(value: Double(progress), total: 100)
                        .tint(Color.raidOrange).accessibilityHidden(true)
                }
                if let speed = check.bytesPerSecond {
                    Text(verbatim: bytes(speed) + "/s")
                        .font(.body.monospacedDigit())
                        .accessibilityIdentifier("paritySpeed")
                }
                if let correcting = check.correcting {
                    Text(correcting ? "Check and correct" : "Check only")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("parityMode")
                }
            }
            if let date = check.date {
                Text(verbatim: date.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("parityDate")
            }
            if let errors = check.errors, errors > 0 {
                LabeledContent("Errors", value: errors.formatted())
                    .font(.headline).foregroundStyle(.red)
                    .accessibilityIdentifier("parityErrors")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
