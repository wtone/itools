import CryptoKit
import Foundation
import Security

struct SigningIdentity {
    enum Kind: String {
        case local = "本地开发签名"
        case certificate = "证书签名"
        case adHoc = "临时签名"
        case unsigned = "未签名"
        case unknown = "签名无法确认"
    }

    let kind: Kind
    let fingerprint: String?

    static func current() -> Self {
        var running: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else {
            return .init(kind: .unknown, fingerprint: nil)
        }
        return inspect(code)
    }

    static func inspect(_ code: SecStaticCode) -> Self {
        let unknown = Self(kind: .unknown, fingerprint: nil)
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any] else { return unknown }
        guard values[kSecCodeInfoIdentifier as String] != nil else { return .init(kind: .unsigned, fingerprint: nil) }
        guard let flags = values[kSecCodeInfoFlags as String] as? UInt32 else { return unknown }
        let kind: Kind
        let data: Data
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            guard let hash = values[kSecCodeInfoUnique as String] as? Data else { return unknown }
            kind = .adHoc
            data = hash
        } else {
            // Compare the designated requirement, not the per-build executable hash.
            var requirement: SecRequirement?
            var bytes: CFData?
            guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
                  SecRequirementCopyData(requirement, [], &bytes) == errSecSuccess, let bytes,
                  let certificates = values[kSecCodeInfoCertificates as String] as? [SecCertificate],
                  let leaf = certificates.first else { return unknown }
            kind = SecCertificateCopySubjectSummary(leaf) as String? == "iTools Local Development" ? .local : .certificate
            data = bytes as Data
        }
        return .init(kind: kind, fingerprint: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }
}

struct SigningDiagnostics {
    enum Comparison: String {
        case first = "首次检测"
        case unchanged = "与上次启动一致"
        case changed = "签名身份已变化"
        case unavailable = "无法比较"
    }

    private static let key = "signing.lastLaunchFingerprint"
    let identity: SigningIdentity
    let comparison: Comparison

    init(identity: SigningIdentity = .current(), defaults: UserDefaults = .standard) {
        self.identity = identity
        guard let fingerprint = identity.fingerprint else { comparison = .unavailable; return }
        guard let last = defaults.string(forKey: Self.key) else { comparison = .first; return }
        comparison = last == fingerprint ? .unchanged : .changed
    }

    func recordLaunch(in defaults: UserDefaults = .standard) {
        if let fingerprint = identity.fingerprint { defaults.set(fingerprint, forKey: Self.key) }
    }
}
