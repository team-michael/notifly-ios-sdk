import Foundation

/// Separate names prevent a lookup without an access group from matching the existing shared item.
struct IdentityStorageScope {
    let bundleID: String
    let localService: String
    let account: String
    let sharedGroup: String?
    let sharedContainer: URL?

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
        sharedContainer = containerURL(group)
        sharedGroup = sharedContainer == nil ? nil : group
    }
}

struct IdentityHost: Equatable {
    let bundleID: String
    let version: String
    let build: String

    static func current(isExtension: Bool) -> IdentityHost? {
        let bundle: Bundle
        if isExtension {
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            guard app.pathExtension == "app", let host = Bundle(url: app) else { return nil }
            bundle = host
        } else {
            bundle = .main
        }
        guard let identifier = bundle.bundleIdentifier,
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            !version.isEmpty, !build.isEmpty
        else { return nil }
        return IdentityHost(bundleID: identifier, version: version, build: build)
    }
}
