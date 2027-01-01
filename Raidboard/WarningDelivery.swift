// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import BackgroundTasks
import Foundation
import UserNotifications

/// Register the handler exactly once at launch. Submit a request only for a
/// nonempty watch list. The system chooses the actual time and can expire it.
@MainActor
final class WarningDelivery: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WarningDelivery()
    private let identifier = (Bundle.main.bundleIdentifier ?? "Raidboard") + ".warnings"
    private let center = UNUserNotificationCenter.current()
    private var registered = false
    private var started = false

    lazy var monitor = makeMonitor()

    private func makeMonitor() -> WarningMonitor {
        let store = DeviceKeychain.serverStore
        let reader = WarningReader(store: store, requiresConsent: true)
        #if DEBUG && targetEnvironment(simulator)
        if ReleaseFixture.enabled {
            let suite = "release." + (ProcessInfo.processInfo.environment["RBTestProfiles"] ?? UUID().uuidString)
            return WarningMonitor(defaults: UserDefaults(suiteName: suite)!, services: WarningServices(
                profiles: { try await store.warningProfiles() }, read: reader.read,
                permission: { _ in false }, send: { _ in throw ReadFailure.denied }, clear: { _ in },
                schedule: { _ in true }, access: { try await store.setWarningAccess($1, for: $0) }))
        }
        #endif
        return WarningMonitor(defaults: .standard, services: WarningServices(
            profiles: { try await store.warningProfiles() }, read: reader.read,
            permission: permission, send: send, clear: clear, schedule: schedule,
            access: { try await store.setWarningAccess($1, for: $0) }))
    }

    func launch() {
        guard !started else { return }
        started = true
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return }
        #endif
        center.delegate = self
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let refresh = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                WarningDelivery.shared.handle(refresh)
            }
        }
        Task {
            await monitor.restore()
            guard !monitor.records.isEmpty else { return }
            let pending = await BGTaskScheduler.shared.pendingTaskRequests()
            if !pending.contains(where: { $0.identifier == identifier }) { monitor.schedule() }
        }
    }

    private func handle(_ task: BGAppRefreshTask) {
        monitor.schedule()
        let work = Task { await monitor.run() }
        task.expirationHandler = { work.cancel() }
        Task {
            let success = await work.value
            task.expirationHandler = nil
            task.setTaskCompleted(success: success && !work.isCancelled)
        }
    }

    private func schedule(_ enabled: Bool) async -> Bool {
        guard registered else { return !enabled }
        guard enabled else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return true
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            if #available(iOS 27.0, *) {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
            } else {
                try BGTaskScheduler.shared.submit(request)
            }
            return true
        } catch { return false }
    }

    private func permission(_ ask: Bool) async -> Bool? {
        var settings = await center.notificationSettings()
        if ask && settings.authorizationStatus == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
            catch { return false }
            settings = await center.notificationSettings()
        }
        switch settings.authorizationStatus {
        case .notDetermined: return nil
        case .authorized, .ephemeral, .provisional: return true
        default: return false
        }
    }

    private func send(_ server: SavedServer?) async throws {
        let content = UNMutableNotificationContent()
        content.sound = .default
        content.title = server?.name ?? "Raidboard"
        // Keep the lock screen free of server-provided subjects, paths and logs,
        // even if the user turns on App Lock after delivery.
        content.body = server == nil ? String(localized: "warning.test", table: "ReleaseTech", bundle: LanguageStore.shared.bundle)
                                     : String(localized: "warning.new", table: "ReleaseTech", bundle: LanguageStore.shared.bundle)
        let id = server.map { "warning." + $0.id.uuidString } ?? "warning.test"
        try Task.checkCancellation()
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    private func clear(_ id: UUID) {
        let ids = ["warning." + id.uuidString]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(notification.request.identifier.hasPrefix("warning.") ? [.banner, .list, .sound] : [])
    }
}
