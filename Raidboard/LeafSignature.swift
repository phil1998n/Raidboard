// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Security

/// Additional gate for the manual, leaf-only review path. Matching issuer
/// and subject names are not evidence that the leaf signed itself.
/// The caller still needs a trust policy and an authenticated identity.
enum LeafSignature {
    static func verifies(_ certificate: SecCertificate) -> Bool {
        guard let key = SecCertificateCopyKey(certificate) else { return false }
        let bytes = SecCertificateCopyData(certificate) as Data
        guard let parts = components(bytes),
              SecKeyIsAlgorithmSupported(key, .verify, parts.algorithm) else { return false }
        return SecKeyVerifySignature(key, parts.algorithm, parts.message as CFData,
                                     parts.signature as CFData, nil)
    }

    struct Parts {
        let algorithm: SecKeyAlgorithm
        let message, signature: Data
    }

    // Security already parsed the certificate. Split only bounded, definite
    // length DER fields inside their enclosing sequence.
    private struct Fields {
        var rest: Data
        init(_ data: Data) { rest = data }

        mutating func field(_ tag: UInt8) -> Data? {
            guard rest.count >= 2, rest.first == tag else { return nil }
            rest.removeFirst()
            let first = rest.removeFirst()
            var length = Int(first)
            if first >= 128 {
                let count = Int(first & 0x7f)
                guard (1...4).contains(count), rest.count >= count, rest.first != 0 else { return nil }
                length = 0
                for _ in 0..<count { length = (length << 8) | Int(rest.removeFirst()) }
                guard length >= 128 else { return nil }
            }
            guard length > 0, length <= rest.count else { return nil }
            defer { rest.removeFirst(length) }
            return rest.prefix(length)
        }
    }

    static func components(_ bytes: Data) -> Parts? {
        var outer = Fields(bytes)
        guard let envelope = outer.field(0x30), outer.rest.isEmpty else { return nil }
        var fields = Fields(envelope)
        guard fields.field(0x30) != nil else { return nil }
        let message = envelope.prefix(envelope.count - fields.rest.count)
        guard let identifier = fields.field(0x30), let algorithm = algorithm(Array(identifier)),
              let value = fields.field(0x03), value.count > 1, value.first == 0, fields.rest.isEmpty else { return nil }
        return Parts(algorithm: algorithm, message: Data(message), signature: Data(value.dropFirst()))
    }

    // Legacy self-signed certificates may lack EKU or Key Usage. If present,
    // require serverAuth and digitalSignature respectively. Never infer the
    // purpose from a substring of the subject or another extension.
    static func permitsServer(_ bytes: Data) -> Bool {
        guard let parts = components(bytes) else { return false }
        var wrapper = Fields(parts.message)
        guard let tbs = wrapper.field(0x30) else { return false }
        var body = Fields(tbs)
        if body.rest.first == 0xa0, body.field(0xa0) == nil { return false }
        for tag: UInt8 in [0x02, 0x30, 0x30, 0x30, 0x30, 0x30] {
            guard body.field(tag) != nil else { return false }
        }
        if body.rest.isEmpty { return true }
        guard let extensions = body.field(0xa3), body.rest.isEmpty else { return false }
        var container = Fields(extensions)
        guard let sequence = container.field(0x30), container.rest.isEmpty else { return false }
        var list = Fields(sequence)
        var seen = Set<Data>()
        while !list.rest.isEmpty {
            guard let item = list.field(0x30) else { return false }
            var fields = Fields(item)
            guard let oid = fields.field(0x06), seen.insert(oid).inserted else { return false }
            if fields.rest.first == 0x01, fields.field(0x01) != Data([0xff]) { return false }
            guard let value = fields.field(0x04), fields.rest.isEmpty else { return false }
            var inner = Fields(value)
            if oid == Data([0x55, 0x1d, 15]) {
                guard let bits = inner.field(0x03), inner.rest.isEmpty, bits.count >= 2,
                      bits.first! < 8, bits.dropFirst().first! & 0x80 != 0 else { return false }
            } else if oid == Data([0x55, 0x1d, 37]) {
                guard let purposes = inner.field(0x30), inner.rest.isEmpty else { return false }
                var uses = Fields(purposes)
                var server = false
                while !uses.rest.isEmpty {
                    guard let use = uses.field(0x06) else { return false }
                    if use == Data([0x2b, 6, 1, 5, 5, 7, 3, 1]) { server = true }
                }
                if !server { return false }
            }
        }
        return true
    }

    // Exact AlgorithmIdentifier contents for SHA-2 PKCS#1 v1.5 and ECDSA.
    private static func algorithm(_ id: [UInt8]) -> SecKeyAlgorithm? {
        let rsa: [UInt8] = [6, 9, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1]
        let ec: [UInt8] = [6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3]
        return switch id {
        case rsa + [11, 5, 0]: .rsaSignatureMessagePKCS1v15SHA256
        case rsa + [12, 5, 0]: .rsaSignatureMessagePKCS1v15SHA384
        case rsa + [13, 5, 0]: .rsaSignatureMessagePKCS1v15SHA512
        case ec + [2]: .ecdsaSignatureMessageX962SHA256
        case ec + [3]: .ecdsaSignatureMessageX962SHA384
        case ec + [4]: .ecdsaSignatureMessageX962SHA512
        default: nil
        }
    }
}
