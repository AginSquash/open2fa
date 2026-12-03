import Foundation

/// Keep pending local edits and avoid trusting the unencrypted clock to break ties. The selected
/// HOTP payload always carries the largest counter observed for the same secret and account.
public enum CloudAccountMerge {
    public struct Result {
        public var account: AccountData
        public var needsReview: Bool
    }

    public static func resolve(local: AccountData, remote: AccountData, pending: Bool,
                               localModified: Date, remoteModified: Date) -> Result {
        if local == remote { return Result(account: local, needsReview: false) }
        let localNewer = local.modified_date > remote.modified_date
        let reversedClocks = localNewer && localModified < remoteModified
            || local.modified_date < remote.modified_date && localModified > remoteModified
        let ambiguous = pending || local.modified_date == remote.modified_date || reversedClocks
        var result = ambiguous || localNewer ? local : remote
        if local.type == .HOTP, remote.type == .HOTP, local.secret == remote.secret {
            result.counter = max(local.counter, remote.counter)
        }
        return Result(account: result, needsReview: ambiguous)
    }
}
