// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

enum HistoryPeriod: CaseIterable, Sendable {
    case day, week, weeks

    var operation: ReadOperation {
        switch self {
        case .day: .historyDay
        case .week: .historyWeek
        case .weeks: .history
        }
    }

    private var grid: (step: Int64, count: Int) {
        switch self {
        case .day: (300, 288)
        case .week: (1800, 336)
        case .weeks: (10_800, 448)
        }
    }

    func accepts(_ value: PluginHistory, at now: Int64) -> Bool {
        let (step, count) = grid
        guard value.step == step, value.valid(at: now), value.start.isMultiple(of: step),
              value.series.values.allSatisfy({ $0.count == count }) else { return false }
        // The plugin fills missing slots with nulls. Allow one bucket of publication delay.
        let end = value.start + Int64(count - 1) * step
        return now - end < 2 * step
    }
}

struct PluginHistory: Decodable, Equatable, Sendable {
    let schema: Int
    let step, start: Int64
    let series: [String: [Double?]]

    func valid(at now: Int64) -> Bool {
        guard schema == 1, (60...86_400).contains(step), start > 0, start <= now,
              !series.isEmpty, series.count <= 300 else { return false }
        let maxIndex = (now - start) / step
        return series.allSatisfy { name, samples in
            guard !name.isEmpty, !samples.isEmpty, samples.count <= 1000,
                  Int64(samples.count - 1) <= maxIndex else { return false }
            return samples.allSatisfy { value in
                guard let value else { return true }
                guard value.isFinite else { return false }
                if name == "cpu" || name == "ram" || name.hasPrefix("use:") || name.hasPrefix("gpuLoad:") {
                    return (0...100).contains(value)
                }
                return true
            }
        }
    }

    /// Median daily values and median pairwise slope follow Android's Forecast.kt.
    func daysUntilFull(now: Int64, key: String = "use:array") -> Double? {
        guard valid(at: now), key.hasPrefix("use:"), let values = series[key] else { return nil }
        var groups: [Int64: [Double]] = [:]
        for (index, sample) in values.enumerated() {
            guard let sample else { continue }
            let age = (now - start - Int64(index) * step) / 86_400
            if age <= 28 { groups[age, default: []].append(sample) }
        }
        let days = groups.map { (age: $0.key, percent: $0.value.sorted()[$0.value.count / 2]) }
            .sorted { $0.age > $1.age }
        guard days.count >= 7, let latest = days.last, latest.age <= 2,
              let oldest = days.first, oldest.age - latest.age >= 6 else { return nil }

        func slope(_ points: [(age: Int64, percent: Double)]) -> Double {
            var slopes: [Double] = []
            for (index, older) in points.enumerated() {
                for newer in points.dropFirst(index + 1) {
                    slopes.append((newer.percent - older.percent) / Double(older.age - newer.age))
                }
            }
            return slopes.sorted()[slopes.count / 2]
        }

        let daily = slope(days)
        guard daily * Double(oldest.age - latest.age) >= 1, slope(Array(days.suffix(7))) >= 0 else { return nil }
        let left = max(0, (100 - latest.percent) / daily)
        let atRisk = (latest.percent >= 80 && left <= 365) || (latest.percent >= 60 && left < 91)
        return atRisk ? left : nil
    }
}
