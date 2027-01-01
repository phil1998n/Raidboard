// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import SwiftUI

struct ForecastRow: View {
    let item: StorageForecast

    var body: some View {
        let percent = (item.usedPercent / 100).formatted(.percent.precision(.fractionLength(0)))
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.urgent ? "exclamationmark.triangle.fill" : "chart.line.uptrend.xyaxis")
                .foregroundStyle(item.urgent ? Color.red : Color.orange)
                .font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: item.title).font(.headline)
                Text("Median daily usage is \(percent)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension StorageForecast {
    var title: String {
        let name = isArray ? String(localized: "Array") : id
        switch horizon {
        case .soon: return String(localized: "\(name) could fill up soon")
        case .weeks(1): return String(localized: "\(name) could fill up in 1 week")
        case .weeks(let count): return String(localized: "\(name) could fill up in \(count) weeks")
        case .months(let count): return String(localized: "\(name) could fill up in \(count) months")
        }
    }
}
