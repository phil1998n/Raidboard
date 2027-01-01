// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import WidgetKit

/// App-side only. Serialize selection changes before starting reads.
extension WidgetArchive {
    enum Visibility: Sendable { case selected(UUID), demo, removed, disabled, locked }

    @discardableResult
    func changeVisibility(_ visibility: Visibility, reload: @Sendable () -> Void = WidgetArchive.reload) throws -> Lease? {
        defer { reload() }
        switch visibility {
        case .selected(let revision): return try select(revision)
        case .locked, .disabled, .removed, .demo: return try select(nil)
        }
    }

    private static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: "RaidboardStatus") }

    func refresh(_ last: LastRead?, for target: ReadingTarget, lease: Lease, now: Date = Date(),
                 reload: @Sendable () -> Void = WidgetArchive.reload) throws {
        guard lease.revision == target.server.revision else { return }
        let value: RaidWidgetValue?
        if let last {
            guard last.valid(for: target, now: now) else { return }
            value = RaidWidgetValue(source: lease.revision, measured: last.earliest,
                                    cpu: last.cpu.map { Int($0.rounded()) }, freeBytes: last.free,
                                    runningContainers: last.containers?.running, runningMachines: last.machines?.running)
        } else { value = nil }
        if try publish(value, for: lease, now: now) { reload() }
    }
}
