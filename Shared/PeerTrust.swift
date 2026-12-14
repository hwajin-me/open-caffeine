import Foundation
import Security

/// Who may talk to whom over XPC: only programs signed by the same team, under the
/// name expected of them. Thin Security shim (excluded from the coverage gate).
enum PeerTrust {
    /// `nil` for ad-hoc builds, which have no team to pin trust to.
    static func requirement(forPeer identifier: String) -> String? {
        guard let team = ownTeamIdentifier() else { return nil }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    static func ownTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let info = info as? [String: Any] else { return nil }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
