// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

extension ConnectedToolsTests {
    func testOnlySelectedProfileChangesAccessibilityAndKeepsBothKeys() async throws {
        let first = try await environment(ChannelFixture([1])).target.server
        let key = try await vault.secret(for: first)
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://alternate.invalid"),
            fingerprint: Array(repeating: "CD", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let secondary = Data(UUID().uuidString.utf8)
        let selected = try await vault.changeAlternate(first, .attach(cert, secondary))
        let other = try SavedServer(name: "Other", certificate: cert, identity: .init(id: "other", hostname: "Other"))
        try await vault.write(other, key: Data(UUID().uuidString.utf8), replacing: nil)
        for enabled in [false, true, true, false] {
            try await vault.setWarningAccess(enabled, for: selected)
            let active = try await vault.warningProfiles()
            XCTAssertEqual(active, enabled ? [selected] : [])
            let all = try await vault.profiles()
            XCTAssertEqual(all, [selected, other])
            let primary = try await vault.secret(for: selected)
            let alternate = try await vault.alternateSecret(for: selected)
            XCTAssertTrue(key == primary && secondary == alternate)
        }
        try await vault.setWarningAccess(true, for: selected)
        let changed = try await vault.rename(selected, to: "New name")
        do { try await vault.setWarningAccess(true, for: selected); XCTFail() } catch {}
        let after = try await vault.warningProfiles()
        XCTAssertTrue(after.isEmpty)
        let stillThere = try await vault.secret(for: changed)
        XCTAssertTrue(stillThere == key)
    }

    func testMonitorRestoresOnlyOptedInKeychainProfilesAndRevertsOnDisable() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let profile = try await environment(ChannelFixture([1])).target.server
        let store = vault
        let services = WarningServices(profiles: { try await store.warningProfiles() }, read: { _ in [] },
            permission: { _ in false }, send: { _ in XCTFail() }, clear: { _ in }, schedule: { _ in true },
            access: { try await store.setWarningAccess($1, for: $0) })
        let model = WarningMonitor(defaults: defaults, services: services)
        XCTAssertEqual(model.stage(of: profile.id), .off)
        model.watch(profile, true)
        try await waitUntil { model.records[profile.id]?.lastSuccess != nil }
        XCTAssertEqual(model.allowed, false)
        guard case .checked = model.stage(of: profile.id) else { return XCTFail() }
        let reopened = WarningMonitor(defaults: defaults, services: services)
        await reopened.restore()
        XCTAssertEqual(reopened.records, model.records)
        reopened.watch(profile, false)
        try await waitUntil { reopened.stage(of: profile.id) == .off }
        let active = try await vault.warningProfiles()
        XCTAssertTrue(active.isEmpty)
        let profiles = try await vault.profiles()
        XCTAssertEqual(profiles, [profile])
        await model.restore()
        XCTAssertEqual(model.stage(of: profile.id), .off)
        model.watch(profile, true)
        model.watch(profile, false)
        try await waitUntil { model.stage(of: profile.id) == .off }
        let remaining = try await vault.warningProfiles()
        XCTAssertTrue(remaining.isEmpty)
    }
}
