import Foundation

public enum SudoersGrant: Sendable {
    public static let pmsetClause =
        "ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"

    /// The same rule `grant.sh` enforces: an ASCII short name, and not the sudoers keyword `ALL`.
    public static func isSafeUsername(_ username: String) -> Bool {
        guard !username.isEmpty, username != "ALL" else { return false }
        return username.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar)
                || scalar == "." || scalar == "_" || scalar == "-")
        }
    }

    public static func line(username: String) -> String? {
        guard isSafeUsername(username) else { return nil }
        return "\(username) \(pmsetClause)"
    }
}
