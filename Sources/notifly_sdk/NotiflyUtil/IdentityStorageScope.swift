import Foundation

/// Separate names prevent a lookup without an access group from matching the existing shared item.
struct IdentityStorageScope {
    let bundleID: String
    let localService: String
    let account: String
    let sharedGroup: String?

    init(
        bundleID: String, projectID: String, username: String,
        containerURL: (String) -> URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)
    ) throws {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard [bundleID, projectID, username].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
            let organization = username.addingPercentEncoding(withAllowedCharacters: allowed)
        else { throw KeychainError.invalidConfiguration }
        self.bundleID = bundleID
        localService = "tech.notifly.identity.local.v1.\(bundleID).\(organization)"
        account = projectID
        let group = "group.notifly.\(username)"
        sharedGroup = containerURL(group) == nil ? nil : group
    }
}
