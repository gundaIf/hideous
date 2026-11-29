import AppKit

enum DesktopStyle: String, CaseIterable {
    /// Keep the current wallpaper, just without icons.
    case wallpaper
    /// Swap in a calm gradient.
    case calm
}

enum ShieldStyle: String, CaseIterable {
    /// Cover private windows with frosted glass.
    case blur
    /// Hide the private apps entirely.
    case hide
}

/// User settings, saved to UserDefaults as they change.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard

    @Published var hideDesktop: Bool { didSet { defaults.set(hideDesktop, forKey: Key.hideDesktop) } }
    @Published var silenceNotifications: Bool { didSet { defaults.set(silenceNotifications, forKey: Key.silenceNotifications) } }
    @Published var shieldWindows: Bool { didSet { defaults.set(shieldWindows, forKey: Key.shieldWindows) } }
    @Published var hideDock: Bool { didSet { defaults.set(hideDock, forKey: Key.hideDock) } }
    @Published var autoDetect: Bool { didSet { defaults.set(autoDetect, forKey: Key.autoDetect) } }
    @Published var desktopStyle: DesktopStyle { didSet { defaults.set(desktopStyle.rawValue, forKey: Key.desktopStyle) } }
    @Published var shieldStyle: ShieldStyle { didSet { defaults.set(shieldStyle.rawValue, forKey: Key.shieldStyle) } }
    @Published var privateApps: [String] { didSet { defaults.set(privateApps, forKey: Key.privateApps) } }
    @Published var tuckIcons: Bool { didSet { defaults.set(tuckIcons, forKey: Key.tuckIcons) } }
    @Published var unfoldOnHover: Bool { didSet { defaults.set(unfoldOnHover, forKey: Key.unfoldOnHover) } }
    @Published var tuckHintDismissed: Bool { didSet { defaults.set(tuckHintDismissed, forKey: Key.tuckHintDismissed) } }

    private enum Key {
        static let hideDesktop = "hideDesktop"
        static let silenceNotifications = "silenceNotifications"
        static let shieldWindows = "shieldWindows"
        static let hideDock = "hideDock"
        static let autoDetect = "autoDetect"
        static let desktopStyle = "desktopStyle"
        static let shieldStyle = "shieldStyle"
        static let privateApps = "privateApps"
        static let tuckIcons = "tuckIcons"
        static let unfoldOnHover = "unfoldOnHover"
        static let tuckHintDismissed = "tuckHintDismissed"
    }

    /// Apps that are usually private, kept only if they're installed.
    private static let suggestedPrivateApps = [
        "com.apple.MobileSMS",
        "com.apple.mail",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.tinyspeck.slackmacgap",
        "net.whatsapp.WhatsApp",
    ]

    private init() {
        let installed = Self.suggestedPrivateApps.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
        defaults.register(defaults: [
            Key.hideDesktop: true,
            Key.silenceNotifications: true,
            Key.shieldWindows: true,
            Key.hideDock: false,
            Key.autoDetect: true,
            Key.desktopStyle: DesktopStyle.wallpaper.rawValue,
            Key.shieldStyle: ShieldStyle.blur.rawValue,
            Key.privateApps: installed,
            Key.tuckIcons: true,
            Key.unfoldOnHover: true,
            Key.tuckHintDismissed: false,
        ])
        hideDesktop = defaults.bool(forKey: Key.hideDesktop)
        silenceNotifications = defaults.bool(forKey: Key.silenceNotifications)
        shieldWindows = defaults.bool(forKey: Key.shieldWindows)
        hideDock = defaults.bool(forKey: Key.hideDock)
        autoDetect = defaults.bool(forKey: Key.autoDetect)
        desktopStyle = DesktopStyle(rawValue: defaults.string(forKey: Key.desktopStyle) ?? "") ?? .wallpaper
        shieldStyle = ShieldStyle(rawValue: defaults.string(forKey: Key.shieldStyle) ?? "") ?? .blur
        privateApps = defaults.stringArray(forKey: Key.privateApps) ?? installed
        tuckIcons = defaults.bool(forKey: Key.tuckIcons)
        unfoldOnHover = defaults.bool(forKey: Key.unfoldOnHover)
        tuckHintDismissed = defaults.bool(forKey: Key.tuckHintDismissed)
    }
}

enum AppInfo {
    static func name(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return bundleID
    }

    static func icon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
