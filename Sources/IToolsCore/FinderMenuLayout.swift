import Foundation

public enum FinderMenuVerification {
    public static let duration: TimeInterval = 60
    public static let notification = Notification.Name("app.itools.mac.finder-menu.verified")
    private static let key = "menuVerification" as CFString
    private static let domain = FinderMenuLayout.preferenceDomain as CFString

    public static func begin() -> String? {
        let token = UUID().uuidString
        let challenge = ["token": token, "expires": Date().addingTimeInterval(duration)] as CFDictionary
        CFPreferencesSetAppValue(key, challenge, domain)
        guard CFPreferencesAppSynchronize(domain) else {
            CFPreferencesSetAppValue(key, nil, domain)
            return nil
        }
        return token
    }

    // FinderMenuLayout.load() already synchronizes this domain for each new menu.
    public static var activeToken: String? {
        guard let request = CFPreferencesCopyAppValue(key, domain) as? [String: Any],
              let expiry = request["expires"] as? Date, expiry > Date() else { return nil }
        return request["token"] as? String
    }

    public static func end(_ token: String) {
        guard let request = CFPreferencesCopyAppValue(key, domain) as? [String: Any],
              request["token"] as? String == token else { return }
        CFPreferencesSetAppValue(key, nil, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

public struct FinderMenuLayout: Equatable {
    public static let preferenceDomain = "app.itools.mac.finder-menu"
    public static let preferenceKey = "topLevelActionIDs"
    public static let common = FinderMenuLayout(topLevelIDs: ["new-txt", "copy-path", "terminal"])
    public var topLevelIDs: Set<String>
    public init(topLevelIDs: Set<String> = []) { self.topLevelIDs = topLevelIDs }
    public var topLevelActions: [FinderAction] { FinderActions.all.filter { topLevelIDs.contains($0.id) } }
    public var remainingGroups: [FinderActionGroup] {
        FinderActions.groups.compactMap { group in
            let remaining = group.actions.filter { !topLevelIDs.contains($0.id) }
            return remaining.isEmpty ? nil : FinderActionGroup(title: group.title, icon: group.icon, actions: remaining)
        }
    }
    public static func displayTitle(_ action: FinderAction) -> String {
        action.id.hasPrefix("new-") && action.id != "new-template" ? "新建" + action.title : action.title
    }
    public static func topLevelTitle(_ action: FinderAction) -> String { "iTools · " + displayTitle(action) }
    public static func decode(_ value: Any?) -> FinderMenuLayout {
        var ids = Set(value as? [String] ?? [])
        let previous: Set<String> = ["show-hidden-files", "hide-hidden-files"]
        if !ids.isDisjoint(with: previous) {
            ids.subtract(previous); ids.insert(FinderActions.visibilityActionID)
        }
        return FinderMenuLayout(topLevelIDs: ids)
    }
    public static func load(key: String = preferenceKey) -> FinderMenuLayout {
        // Refresh on each menu opening, including when this extension was running
        // before the host changed the layout. The extension has read-only access
        // to this dedicated domain, which contains no other app settings.
        CFPreferencesAppSynchronize(preferenceDomain as CFString)
        return decode(CFPreferencesCopyAppValue(key as CFString, preferenceDomain as CFString))
    }
    @discardableResult public func save(key: String = preferenceKey) -> Bool {
        CFPreferencesSetAppValue(key as CFString, topLevelIDs.sorted() as CFArray, Self.preferenceDomain as CFString)
        return CFPreferencesAppSynchronize(Self.preferenceDomain as CFString)
    }
}
