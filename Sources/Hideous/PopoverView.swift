import AppKit
import ServiceManagement
import SwiftUI

struct PopoverView: View {
    @EnvironmentObject private var mode: CleanMode
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            header
            tiles
            if prefs.hideDesktop { desktopStyleRow }
            if prefs.shieldWindows { PrivateAppsSection() }
            Divider().overlay(DS.Ink.hairline)
            MenuBarSection()
            detectionRow
            if let issue = mode.issue { IssueRow(text: issue) }
            footer
        }
        .padding(DS.Space.l)
        .frame(width: DS.Size.popoverWidth)
        .animation(DS.Motion.standard, value: prefs.hideDesktop)
        .animation(DS.Motion.standard, value: prefs.shieldWindows)
        .animation(DS.Motion.standard, value: mode.issue)
        .animation(DS.Motion.standard, value: prefs.tuckIcons)
        .animation(DS.Motion.standard, value: prefs.tuckHintDismissed)
    }

    private var header: some View {
        HStack(spacing: DS.Space.m) {
            EyeView(isOpen: mode.isActive, size: DS.Size.headerEye)
            Text(mode.statusText)
                .font(DS.Font.label)
                .foregroundStyle(mode.isActive ? DS.Ink.primary : DS.Ink.secondary)
                .contentTransition(.opacity)
            Spacer()
            Toggle("Clean Mode", isOn: Binding(
                get: { mode.isActive },
                set: { _ in mode.toggle() }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .accessibilityLabel("Clean Mode")
        }
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: DS.Space.s), GridItem(.flexible(), spacing: DS.Space.s)],
                  spacing: DS.Space.s) {
            SceneTile(title: "Desktop", detail: "Hide icons", symbol: "menubar.dock.rectangle", isOn: $prefs.hideDesktop)
            SceneTile(title: "Notifications", detail: "Silence", symbol: "bell.slash", isOn: $prefs.silenceNotifications)
            SceneTile(title: "Private apps", detail: prefs.shieldStyle == .blur ? "Blur" : "Hide", symbol: "eye.slash", isOn: $prefs.shieldWindows)
            SceneTile(title: "Dock", detail: "Hide", symbol: "dock.rectangle", isOn: $prefs.hideDock)
        }
    }

    private var desktopStyleRow: some View {
        HStack {
            Text("Desktop shows").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            Spacer()
            Picker("Desktop shows", selection: $prefs.desktopStyle) {
                Text("Wallpaper").tag(DesktopStyle.wallpaper)
                Text("Calm").tag(DesktopStyle.calm)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: DS.Size.desktopPicker)
        }
    }

    private var detectionRow: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Toggle(isOn: $prefs.autoDetect) {
                Text("Turn on when I share or record").font(DS.Font.body)
            }
            .toggleStyle(.checkbox)

            if prefs.autoDetect, !mode.canDetect {
                HStack(spacing: DS.Space.s) {
                    Text("Allow Screen Recording so Hideous can tell when you share.")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Allow") {
                        ShareDetector.requestPermission()
                        mode.refreshPermission()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("⌃⌥⌘H")
                .font(DS.Font.caption.monospaced())
                .foregroundStyle(DS.Ink.secondary)
                .help("Toggle Clean Mode from anywhere")
            Spacer()
            LaunchAtLoginToggle()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Ink.secondary)
        }
    }
}

/// One part of the scene. Filled when it's included.
private struct SceneTile: View {
    let title: String
    let detail: String
    let symbol: String
    @Binding var isOn: Bool
    @ViewState private var hovering = false

    var body: some View {
        Button {
            withAnimation(DS.Motion.standard) { isOn.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Image(systemName: symbol)
                    .font(DS.Font.symbol)
                    .foregroundStyle(isOn ? Color.white : DS.Ink.primary)
                    .frame(width: DS.Size.tileIcon, height: DS.Size.tileIcon)
                    .background(Circle().fill(isOn ? Color.accentColor : DS.Ink.fillStrong))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(DS.Font.label)
                    Text(isOn ? detail : "Off")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Ink.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Space.m)
            .contentShape(Rectangle())
            .surface(highlighted: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering in withAnimation(DS.Motion.quick) { self.hovering = hovering } }
        .accessibilityLabel("\(title), \(isOn ? detail : "off")")
    }
}

private struct PrivateAppsSection: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("Private apps").font(DS.Font.label)
                Spacer()
                Picker("Private apps", selection: $prefs.shieldStyle) {
                    Text("Blur").tag(ShieldStyle.blur)
                    Text("Hide").tag(ShieldStyle.hide)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: DS.Size.shieldPicker)
            }

            VStack(spacing: DS.Space.xxs) {
                ForEach(prefs.privateApps, id: \.self) { bundleID in
                    AppRow(bundleID: bundleID) {
                        withAnimation(DS.Motion.standard) {
                            prefs.privateApps.removeAll { $0 == bundleID }
                        }
                    }
                }
            }

            Menu {
                ForEach(candidates, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier ?? "App") {
                        if let id = app.bundleIdentifier {
                            withAnimation(DS.Motion.standard) { prefs.privateApps.append(id) }
                        }
                    }
                }
            } label: {
                Label("Add an open app", systemImage: "plus")
                    .font(DS.Font.body)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(candidates.isEmpty)
        }
    }

    private var candidates: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return false }
                return id != Bundle.main.bundleIdentifier && !prefs.privateApps.contains(id)
            }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

private struct AppRow: View {
    let bundleID: String
    let onRemove: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if let icon = AppInfo.icon(for: bundleID) {
                Image(nsImage: icon).resizable().frame(width: DS.Size.appIcon, height: DS.Size.appIcon)
            }
            Text(AppInfo.name(for: bundleID)).font(DS.Font.body)
            Spacer()
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(DS.Font.dismissGlyph)
                    .foregroundStyle(DS.Ink.secondary)
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel("Remove \(AppInfo.name(for: bundleID))")
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs + 1)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(hovering ? DS.Ink.fill : .clear)
        )
        .onHover { hovering in withAnimation(DS.Motion.quick) { self.hovering = hovering } }
    }
}

/// Tucking other menu bar icons away inside the eye.
private struct MenuBarSection: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var accessibility: AccessibilityStatus

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Toggle(isOn: $prefs.tuckIcons) {
                Text("Tuck menu bar icons inside the eye").font(DS.Font.body)
            }
            .toggleStyle(.checkbox)

            if prefs.tuckIcons, !accessibility.isTrusted {
                HStack(spacing: DS.Space.s) {
                    Text("Allow Accessibility to tuck icons.")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Ink.secondary)
                    Spacer(minLength: 0)
                    Button("Allow") { MenuBarAX.requestTrust() }
                        .controlSize(.small)
                }
                .transition(.opacity)
            }

            if prefs.tuckIcons, accessibility.isTrusted {
                Toggle(isOn: $prefs.unfoldOnHover) {
                    Text("Unfold on hover").font(DS.Font.body)
                }
                .toggleStyle(.checkbox)
                .padding(.leading, DS.Space.l)
                .transition(.opacity)

                if accessibility.tooManyTucked {
                    Text("Some icons don't fit; move fewer left of the line.")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Ink.secondary)
                        .transition(.opacity)
                }

                if !prefs.tuckHintDismissed {
                    HStack(alignment: .top, spacing: DS.Space.s) {
                        Text("Click the eye to open it. Hold ⌘ and drag icons to the left of the faint line. Close the eye and they're tucked away inside it.")
                            .font(DS.Font.caption)
                            .foregroundStyle(DS.Ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            prefs.tuckHintDismissed = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(DS.Font.dismissGlyph)
                                .foregroundStyle(DS.Ink.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss hint")
                    }
                    .padding(DS.Space.s)
                    .surface()
                    .transition(.opacity)
                }
            }
        }
    }
}

private struct IssueRow: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(DS.Ink.warning)
            Text(text)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity)
    }
}

private struct LaunchAtLoginToggle: View {
    @ViewState private var enabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle(isOn: Binding(
            get: { enabled },
            set: { newValue in
                do {
                    if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSLog("Hideous: launch at login failed: \(error.localizedDescription)")
                }
                enabled = SMAppService.mainApp.status == .enabled
            }
        )) {
            Text("Open at login").font(DS.Font.caption)
        }
        .toggleStyle(.checkbox)
        .foregroundStyle(DS.Ink.secondary)
    }
}

/// SwiftUI's `State` property wrapper, reached through an alias. In newer SDKs `@State`
/// resolves to a macro whose plugin ships only with full Xcode, so builds with the
/// Command Line Tools alone fail. The alias picks the property wrapper, same behaviour.
typealias ViewState = SwiftUI.State
