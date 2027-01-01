// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

extension PlannedAction.Action {
    var job: String {
        switch self {
        case .start: "container_start"
        case .stop: "container_stop"
        case .restart: "container_restart"
        case .shutDown: "shutdown"
        case .reboot: "reboot"
        }
    }
}

private func planDate(_ zone: TimeZone) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = PlannedAction.calendar(zone)
    f.timeZone = zone
    f.dateFormat = "yyyy-MM-dd"
    f.isLenient = false
    return f
}

private extension PluginValues.Plan {
    func value(in zone: TimeZone) -> PlannedAction? {
        guard id.wholeMatch(of: /[0-9a-f]{16}/) != nil,
              let job = PlannedAction.Action.allCases.first(where: { $0.job == action }),
              time.wholeMatch(of: /(?:[01][0-9]|2[0-3]):[0-5][0-9]/) != nil,
              let h = Int(time.prefix(2)), let m = Int(time.suffix(2)) else { return nil }
        let day = date.flatMap { planDate(zone).date(from: $0) }
        let week = Set(days ?? [])
        guard week.isSubset(of: Set(1...7)), week.isEmpty == (day != nil),
              day != nil || date == nil else { return nil }
        var result: PlannedAction.Result?
        switch last?.outcome {
        case "done": result = .done
        case "skipped": result = .skipped
        case "failed": result = .failed
        default: break
        }
        return PlannedAction(id: id, action: job, target: target ?? "", minute: h * 60 + m,
                             days: week, date: day, enabled: enabled, skipped: skipped,
                             next: next.map { Date(timeIntervalSince1970: Double($0)) },
                             lastRun: last.map { Date(timeIntervalSince1970: Double($0.time)) }, lastResult: result)
    }
}

extension PluginValues {
    func page(now: Int64) -> PluginPage {
        func date(_ seconds: Int64) -> Date { Date(timeIntervalSince1970: Double(seconds)) }
        let expired = Double(now) - Double(timestamp) >= 2 * Double(interval)
        var page = PluginPage(version: report.version, lastRun: date(timestamp), stale: expired)
        guard !expired else { return page }
        page.functions = PluginFunction.Kind.allCases.compactMap { kind in
            guard let feature = features[kind.rawValue] else { return nil }
            let state: PluginFunction.State
            switch feature.state {
            case "ok": state = kind == .schedule && zone == nil ? .unavailable : .on
            case "off": state = .off
            case "waiting": state = .waiting
            case "error", "blocked": state = .failing
            default: state = .unavailable
            }
            return PluginFunction(kind: kind, state: state)
        }
        if let zone {
            page.zone = zone
            var seen = Set<String>()
            page.plans = plans.compactMap { $0.value(in: zone) }.filter { seen.insert($0.id).inserted }
        }
        page.updatesChecked = checked.map(date)
        page.updates = report.updates.map { .init(name: $0.name, installed: $0.installed, available: $0.available) }
        page.fans = report.fans.map { .init(name: $0.name, rpm: $0.rpm) }
        page.graphics = report.gpus.map { gpu in
            .init(name: gpu.name, asleep: gpu.asleep, load: gpu.load,
                  memoryUsed: gpu.memoryUsed, memoryTotal: gpu.memoryTotal, celsius: gpu.temperature,
                  fanPercent: gpu.fanPercent.flatMap { (0...100).contains($0) ? Int($0.rounded()) : nil }, watts: gpu.power)
        }
        if page.works(.zfs) {
            page.cacheBytes = cacheSize
            page.cacheHitPercent = cacheHit
            page.pools = report.pools.map { pool in
                let running = pool.scan?.state == "running" || pool.scan?.state == "paused"
                return .init(name: pool.name, state: pool.state, used: pool.used, size: pool.size,
                             faultyDevices: pool.faulty ?? 0, dataErrors: pool.errors == "data",
                             deviceErrors: pool.errors == "devices",
                             scanPercent: running ? pool.scan?.percent : nil,
                             lastScan: pool.scan?.time.map(date), scanErrors: pool.scan?.errors)
            }
        }
        page.forecasts = report.forecasts
        return page
    }
}

/// Typed allow-list for the published plugin. Never accepts arbitrary form fields.
struct PluginChange: Sendable {
    enum Request: Sendable {
        case setting(PluginFunction.Kind, Bool), save(PlannedAction)
        case skip(PlannedAction, Bool), enable(PlannedAction, Bool), remove(PlannedAction)
    }
    let request: Request
    let fields: [String:String]
    let zone: TimeZone

    init(_ request: Request, page: PluginPage) throws {
        self.request = request
        self.zone = page.zone
        guard !page.stale else { throw ReadFailure.invalid }
        func checked(_ plan: PlannedAction, existing: Bool = true) throws -> String {
            guard page.works(.schedule), plan.id.wholeMatch(of: /[0-9a-f]{16}/) != nil,
                  !existing || page.plans.contains(plan) else { throw ReadFailure.invalid }
            return plan.id
        }
        switch request {
        case .setting(let kind, let on):
            guard kind.switchable, page.functions.contains(where: { $0.kind == kind && $0.state != .unavailable })
            else { throw ReadFailure.invalid }
            fields = ["action":"setting","name":kind.rawValue,"value":on ? "1" : "0"]
        case .save(let plan):
            guard (0..<1440).contains(plan.minute), plan.days.isSubset(of: Set(1...7)),
                  plan.days.isEmpty == (plan.date != nil), plan.possible(now: Date(), in: page.zone),
                  plan.action.concernsServer ? plan.target.isEmpty :
                    (plan.target.utf8.count <= 255 && plan.target.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]*/) != nil)
            else { throw ReadFailure.invalid }
            var body = ["action":"plan_save","id":try checked(plan, existing: false),
                        "job":plan.action.job,"target":plan.target,
                        "time":String(format: "%02d:%02d", plan.minute / 60, plan.minute % 60),
                        "enabled":plan.enabled ? "1" : "0"]
            if let date = plan.date { body["date"] = planDate(page.zone).string(from: date) }
            else { body["days"] = plan.days.sorted().map(String.init).joined(separator: ",") }
            fields = body
        case .skip(let plan, let skip):
            var body = ["action":"plan_skip","id":try checked(plan),"value":skip ? "1" : "0"]
            if let next = plan.next, let seconds = Int64(exactly: next.timeIntervalSince1970) {
                body["next"] = String(seconds)
            }
            fields = body
        case .enable(let plan, let on):
            fields = ["action":"plan_enable","id":try checked(plan),"value":on ? "1" : "0"]
        case .remove(let plan):
            fields = ["action":"plan_remove","id":try checked(plan)]
        }
    }

    func confirmed(by page: PluginPage) -> Bool {
        guard !page.stale else { return false }
        if case .setting(let kind, let on) = request {
            return page.functions.contains { $0.kind == kind && (on ? $0.state == .on || $0.state == .waiting : $0.state == .off) }
        }
        guard page.works(.schedule), page.zone == zone else { return false }
        let match = page.plans.first { $0.id == fields["id"] }
        switch request {
        case .setting: return false
        case .remove: return match == nil
        case .skip(_, let value): return match?.skipped == value
        case .enable(_, let value): return match?.enabled == value
        case .save(let plan):
            guard let match else { return false }
            return match.action == plan.action && match.target == plan.target && match.minute == plan.minute &&
                match.enabled == plan.enabled && match.days == plan.days &&
                match.date.map(planDate(zone).string(from:)) == fields["date"]
        }
    }
}
