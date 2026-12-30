// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Local state transitions only. No certificates, URLs, credentials or networking objects.
struct SampleConnection {
    enum Endpoint: String { case local, remote }
    enum Certificate: String, Decodable { case localExample, remoteExample, replacement }
    enum Failure { case unknownCertificate, certificateChanged, identity, target, redirect, denied, expired }
    enum Status: Equatable { case unchecked, checking, verified, blocked(Failure) }

    struct Evidence {
        fileprivate let requestID: UUID
        var profile: DemoProfile
        var endpoint: Endpoint
        var address: String
        var certificate: Certificate
        var trusted = true
        var redirected = false
        var canRead = true
    }

    struct Probe: Equatable {
        fileprivate let id = UUID()
        fileprivate let profile: DemoProfile
        fileprivate let endpoint: Endpoint
        var expected: Evidence {
            Evidence(requestID: id, profile: profile, endpoint: endpoint,
                     address: "https://\(profile.rawValue)-\(endpoint.rawValue).invalid",
                     certificate: endpoint == .local ? .localExample : .remoteExample)
        }
    }

    let profile: DemoProfile
    var displayName: String
    private(set) var endpoint: Endpoint = .local
    private(set) var status: Status = .unchecked
    private var current: Probe?

    init(profile: DemoProfile) {
        self.profile = profile
        displayName = profile.name
    }

    mutating func invalidate() {
        current = nil
        status = .unchecked
    }

    mutating func changeNetwork() { invalidate() }

    mutating func select(_ route: Endpoint) {
        guard route != endpoint else { return }
        invalidate()
        endpoint = route
    }

    mutating func begin() -> Probe {
        let probe = Probe(profile: profile, endpoint: endpoint)
        current = probe
        status = .checking
        return probe
    }

    @discardableResult
    mutating func complete(_ probe: Probe, with observation: Evidence) -> Bool {
        guard current == probe, status == .checking else { return false }
        let failure: Failure?
        if observation.redirected { failure = .redirect }
        else if observation.profile != profile { failure = .identity }
        else if observation.endpoint != endpoint || observation.address != probe.expected.address { failure = .target }
        else if observation.requestID != probe.id { failure = .expired }
        else if observation.certificate != probe.expected.certificate { failure = .certificateChanged }
        else if !observation.trusted { failure = .unknownCertificate }
        else if !observation.canRead { failure = .denied }
        else { failure = nil }
        if let failure {
            current = nil
            status = .blocked(failure)
            return false
        }
        status = .verified
        return true
    }

    func accepts(_ probe: Probe) -> Bool { current == probe && status == .verified }
}

extension SampleConnection.Probe {
    private struct Samples: Decodable {
        let routes: [Row]
        struct Row: Decodable {
            let endpoint: String?
            let details: Route?
            private enum Key: CodingKey { case endpoint }

            init(from decoder: Decoder) throws {
                let box = try? decoder.container(keyedBy: Key.self)
                endpoint = try? box?.decode(String.self, forKey: .endpoint)
                details = try? Route(from: decoder)
            }
        }

        struct Route: Decodable {
            let profile, address: String
            let certificate: SampleConnection.Certificate
            let trusted, redirected, canRead: Bool
        }
    }

    /// This reads only synthetic observations packaged in the demo bundle.
    func observation(using reader: DemoReader) throws -> SampleConnection.Evidence {
        guard reader.profile == profile else { throw ReadFailure.identity }
        let samples: Samples = try reader.response(.routeSamples)
        let matching = samples.routes.filter { $0.endpoint == endpoint.rawValue }
        guard matching.count == 1, let route = matching.first?.details,
              let source = DemoProfile(rawValue: route.profile) else { throw ReadFailure.invalid }
        return .init(requestID: id, profile: source, endpoint: endpoint, address: route.address,
                     certificate: route.certificate, trusted: route.trusted, redirected: route.redirected,
                     canRead: route.canRead)
    }
}
