import AppKit
import Combine

/// The heart of Hideous: turns the scene on and off, and puts everything back.
@MainActor
final class CleanMode: ObservableObject {
    enum Trigger: Equatable {
        case manual
        case detected(String)
    }

    @Published private(set) var isActive = false
    @Published private(set) var trigger: Trigger?
    @Published var issue: String?
    @Published private(set) var canDetect = ShareDetector.hasPermission

    let prefs: Preferences
    private let detector = ShareDetector()
    private let desktop = DesktopCover()
    private let shield = WindowShield()

    /// What this session actually changed, so restore undoes exactly that.
    private struct Applied {
        var notifications = false
        var dock = false
        var dockWasHidden = false
    }
    private var applied = Applied()

    /// A share you turned Clean Mode off during; we won't turn it back on until it ends.
    private var suppressedSource: String?
    private var cancellables = Set<AnyCancellable>()

    init(prefs: Preferences) {
        self.prefs = prefs
        Self.recoverIfNeeded()

        detector.onChange = { [weak self] source in self?.shareChanged(source) }
        if prefs.autoDetect { detector.start() }

        prefs.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.prefsChanged() }
            }
            .store(in: &cancellables)
    }

    var statusText: String {
        switch trigger {
        case nil:
            return prefs.autoDetect ? "Turns on when you share or record" : "Off"
        case .manual:
            return "On. Your screen is clean"
        case .detected(let source):
            return "On. \(source) is sharing"
        }
    }

    // MARK: Switching

    func toggle() {
        if isActive {
            if case .detected(let source) = trigger { suppressedSource = source }
            deactivate()
        } else {
            activate(.manual)
        }
    }

    func activate(_ trigger: Trigger) {
        guard !isActive else { return }
        issue = nil
        applied = Applied()
        isActive = true
        self.trigger = trigger
        syncParts()
    }

    func deactivate() {
        guard isActive else { return }
        desktop.hide()
        shield.stop()
        if applied.dock { restoreDock() }
        if applied.notifications {
            FocusController.set(false) { _ in }
            applied.notifications = false
        }
        isActive = false
        trigger = nil
        Self.clearSession()
    }

    func refreshPermission() {
        canDetect = ShareDetector.hasPermission
    }

    // MARK: Parts

    /// Brings every part of the scene in line with the current settings.
    private func syncParts() {
        guard isActive else { return }

        if prefs.hideDesktop { desktop.show(style: prefs.desktopStyle) } else { desktop.hide() }

        if prefs.shieldWindows, !prefs.privateApps.isEmpty {
            shield.start(bundleIDs: prefs.privateApps, style: prefs.shieldStyle)
        } else if shield.isRunning {
            shield.stop()
        }

        if prefs.hideDock, !applied.dock { applyDock() }
        if !prefs.hideDock, applied.dock { restoreDock() }

        if prefs.silenceNotifications != applied.notifications {
            let on = prefs.silenceNotifications
            applied.notifications = on
            FocusController.set(on) { [weak self] issue in
                if let issue { self?.issue = issue }
            }
        }

        saveSession()
    }

    private func applyDock() {
        guard let wasHidden = DockController.isAutohide() else {
            issue = "To hide the Dock, allow Hideous to control System Events in Privacy & Security > Automation."
            return
        }
        applied.dockWasHidden = wasHidden
        if !wasHidden { DockController.setAutohide(true) }
        applied.dock = true
    }

    private func restoreDock() {
        if !applied.dockWasHidden { DockController.setAutohide(false) }
        applied.dock = false
    }

    // MARK: Events

    private func prefsChanged() {
        if prefs.autoDetect, !detector.isRunning { detector.start() }
        if !prefs.autoDetect, detector.isRunning { detector.stop() }
        syncParts()
    }

    private func shareChanged(_ source: String?) {
        if let source {
            if source == suppressedSource { return }
            if !isActive { activate(.detected(source)) }
        } else {
            suppressedSource = nil
            if case .detected = trigger { deactivate() }
        }
    }

    // MARK: Safety net

    // If Hideous quits while Clean Mode is on, the next launch puts things back.
    private enum SessionKey {
        static let active = "session.active"
        static let dockChanged = "session.dockChanged"
        static let notifications = "session.notifications"
        static let hiddenApps = "session.hiddenApps"
    }

    private func saveSession() {
        let d = UserDefaults.standard
        d.set(true, forKey: SessionKey.active)
        d.set(applied.dock && !applied.dockWasHidden, forKey: SessionKey.dockChanged)
        d.set(applied.notifications, forKey: SessionKey.notifications)
        d.set(Array(shield.hiddenByUs), forKey: SessionKey.hiddenApps)
    }

    private static func clearSession() {
        let d = UserDefaults.standard
        for key in [SessionKey.active, SessionKey.dockChanged, SessionKey.notifications, SessionKey.hiddenApps] {
            d.removeObject(forKey: key)
        }
    }

    private static func recoverIfNeeded() {
        let d = UserDefaults.standard
        guard d.bool(forKey: SessionKey.active) else { return }
        if d.bool(forKey: SessionKey.dockChanged) { DockController.setAutohide(false) }
        if d.bool(forKey: SessionKey.notifications) { FocusController.set(false) { _ in } }
        WindowShield.unhide(bundleIDs: d.stringArray(forKey: SessionKey.hiddenApps) ?? [])
        clearSession()
    }
}
