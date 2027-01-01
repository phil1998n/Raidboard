// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import LocalAuthentication
import SwiftUI

/// Covers the saved servers until the owner of the device confirmed.
@MainActor @Observable
final class AppLock {
    enum Answer { case confirmed, refused, unavailable }
    typealias Ask = @MainActor () async -> Answer

    nonisolated static let preference = "app.lock"
    /// A short look at another app does not lock.
    static let grace = Duration.seconds(30)

    private(set) var locked: Bool
    private(set) var asking = false
    @ObservationIgnored private var away: ContinuousClock.Instant?
    @ObservationIgnored private let ask: Ask

    init(enabled: Bool = UserDefaults.standard.bool(forKey: preference), ask: @escaping Ask = AppLock.device) {
        locked = enabled
        self.ask = ask
    }

    func left(at now: ContinuousClock.Instant = .now) { if away == nil { away = now } }

    /// The continuous clock also runs while the device sleeps.
    func returned(enabled: Bool, at now: ContinuousClock.Instant = .now) {
        if enabled, let away, now - away > Self.grace { locked = true }
        away = nil
    }

    func unlock() async {
        // Without a passcode on the device nothing could ever unlock it.
        if await confirm() != .refused { locked = false }
    }

    func confirm() async -> Answer {
        guard !asking else { return .refused }
        asking = true
        defer { asking = false }
        return await ask()
    }

    static var automatic: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return !SimulatorServer.enabled
        #else
        return true
        #endif
    }

    static func device() async -> Answer {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return .confirmed }
        #endif
        let context = LAContext()
        defer { context.invalidate() }
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .unavailable }
        let passed = try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                       localizedReason: String(localized: "Unlock Raidboard"))
        return passed == true ? .confirmed : .refused
    }
}

struct LockScreen: View {
    let lock: AppLock
    @Environment(\.scenePhase) private var lifecycle

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            IconDisc(symbol: "lock", fill: .raidOrange, tint: .ink, size: 88)
            VStack(spacing: 8) {
                Text("Raidboard is locked").font(.raidScreen).accessibilityAddTraits(.isHeader)
                Text("Unlock with Face ID, Touch ID or your passcode.").font(.raidBody).foregroundStyle(Color.raidMuted)
            }.multilineTextAlignment(.center)
            Spacer()
            Button { Task { await lock.unlock() } } label: { PillLabel(title: "Unlock", symbol: "lock.open") }
                .buttonStyle(.raid).disabled(lock.asking).accessibilityIdentifier("unlockApp")
        }
        .padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.raidText).background(Color.raidBackground)
        // Asks by itself once per visit. Afterwards only on request.
        .task(id: lifecycle == .active) {
            if lifecycle == .active, AppLock.automatic { await lock.unlock() }
        }
    }
}

struct LockSetting: View {
    @AppStorage(AppLock.preference) private var enabled = false
    @State private var missing = false
    @State private var check = AppLock(enabled: false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { enabled }, set: { wanted in
                // Both directions need the owner, not only a borrowed iPhone.
                Task {
                    switch await check.confirm() {
                    case .confirmed: enabled = wanted; missing = false
                    case .unavailable: enabled = false; missing = true
                    case .refused: break
                    }
                }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("App lock").font(.raidTitle)
                    Text("Unlock with Face ID, Touch ID or your passcode.").font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
            }.tint(.raidOrange).disabled(check.asking).accessibilityIdentifier("appLock")
            if missing { Text("Set up a passcode on this iPhone first.").font(.raidSmall).foregroundStyle(Color.raidBad) }
        }
    }
}
