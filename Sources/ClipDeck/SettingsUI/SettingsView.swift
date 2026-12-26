import AppKit
import ClipDeckCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    enum Tab: String {
        case general, shortcuts, paste, privacy
    }

    @State private var tab: Tab

    init(initialTab: Tab = .general) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsTab()
                .tabItem { Label("settings.general", systemImage: "gearshape") }
                .tag(Tab.general)
            ShortcutSettingsTab()
                .tabItem { Label("settings.shortcuts", systemImage: "keyboard") }
                .tag(Tab.shortcuts)
            PasteSettingsTab()
                .tabItem { Label("settings.paste", systemImage: "doc.on.clipboard") }
                .tag(Tab.paste)
            PrivacySettingsTab()
                .tabItem { Label("settings.privacy", systemImage: "hand.raised") }
                .tag(Tab.privacy)
        }
        .frame(width: 560, height: 440)
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @Environment(AppController.self) private var controller
    @Environment(AppSettings.self) private var settings
    @State private var storageSummary = ""
    @State private var confirmsErase = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("settings.launchAtLogin", isOn: $settings.launchAtLogin)
                    .onChange(of: settings.launchAtLogin) { _, enabled in controller.setLaunchAtLogin(enabled) }
                Toggle("settings.showInMenuBar", isOn: $settings.showInMenuBar)
                    .onChange(of: settings.showInMenuBar) { _, visible in controller.setStatusItemVisible(visible) }
                Toggle("settings.soundEffects", isOn: $settings.soundEffects)
            } header: {
                Text("settings.section.general")
            }

            Section {
                Picker("settings.historyRetention", selection: $settings.historyRetention) {
                    ForEach(HistoryRetention.allCases) { Text(LocalizedStringKey($0.localizationKey)).tag($0) }
                }
                .onChange(of: settings.historyRetention) { _, _ in controller.applyRetention() }
                Picker("settings.historyLimit", selection: $settings.historyLimit) {
                    ForEach(HistoryLimit.allCases) { Text(LocalizedStringKey($0.localizationKey)).tag($0) }
                }
                .onChange(of: settings.historyLimit) { _, _ in controller.applyRetention() }
                HStack {
                    Text(storageSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("settings.eraseHistory", role: .destructive) { confirmsErase = true }
                }
            } header: {
                Text("settings.section.history")
            } footer: {
                Text("settings.eraseHistory.hint")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("settings.eraseHistory.title", isPresented: $confirmsErase, titleVisibility: .visible) {
            Button("action.erase", role: .destructive) { controller.eraseHistory() }
        } message: {
            Text("settings.eraseHistory.message")
        }
        .task { await refreshStorage() }
    }

    private func refreshStorage() async {
        let store = controller.store
        let (count, size) = await Task.detached(priority: .utility) {
            ((try? store.historyCount()) ?? 0, store.storageSize())
        }.value
        let bytes = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        storageSummary = LF("settings.storageSummary", count, bytes)
    }
}

// MARK: - Paste

private struct PasteSettingsTab: View {
    @Environment(AppController.self) private var controller
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("settings.pasteDestination", selection: $settings.pasteDestination) {
                    ForEach(PasteDestination.allCases) { destination in
                        Text(LocalizedStringKey(destination.localizationKey)).tag(destination)
                    }
                }
                .pickerStyle(.radioGroup)
                Text(LocalizedStringKey(settings.pasteDestination == .activeApp
                    ? "pasteDestination.activeApp.hint" : "pasteDestination.clipboard.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("settings.alwaysPlainText", isOn: $settings.alwaysPlainText)
            } header: {
                Text("settings.section.paste")
            } footer: {
                Text("settings.alwaysPlainText.hint")
            }

            Section {
                PermissionRow(
                    titleKey: "settings.accessibility",
                    granted: controller.directPaste.isTrusted,
                    grantedKey: "permission.granted",
                    missingKey: "permission.accessibilityMissing"
                ) {
                    AppController.openSystemSettings(AppController.SystemSettingsPane.accessibility)
                }
                PermissionRow(
                    titleKey: "settings.pasteboardAccess",
                    granted: pasteboardGranted,
                    grantedKey: "permission.granted",
                    missingKey: "permission.pasteboardMissing"
                ) {
                    AppController.openSystemSettings(AppController.SystemSettingsPane.pasteboard)
                }
            } header: {
                Text("settings.section.permissions")
            } footer: {
                Text("settings.permissions.hint")
            }
        }
        .formStyle(.grouped)
    }

    /// Before the first pasteboard read the system has no opinion yet; treat that as OK
    /// rather than nagging, the first copy triggers the system prompt on its own.
    private var pasteboardGranted: Bool {
        if #available(macOS 15.4, *) {
            switch NSPasteboard.general.accessBehavior {
            case .alwaysDeny: false
            default: true
            }
        } else {
            true
        }
    }
}

private struct PermissionRow: View {
    let titleKey: LocalizedStringKey
    let granted: Bool
    let grantedKey: LocalizedStringKey
    let missingKey: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        HStack {
            Text(titleKey)
            Spacer()
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Color.green : Color.orange)
            Text(granted ? grantedKey : missingKey)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("settings.openSystemSettings", action: action)
        }
    }
}

// MARK: - Privacy

private struct PrivacySettingsTab: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                ForEach(settings.ignoredBundleIDs, id: \.self) { bundleID in
                    HStack(spacing: 8) {
                        Image(nsImage: AppIconProvider.shared.icon(forBundleID: bundleID))
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(Self.name(for: bundleID))
                        Spacer()
                        Button {
                            settings.ignoredBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(L("action.remove"))
                    }
                }
                Button("settings.addApp") { pickApplications() }
            } header: {
                Text("settings.section.ignoredApps")
            } footer: {
                Text("settings.ignoredApps.hint")
            }

            Section {
                Toggle("settings.skipConfidential", isOn: $settings.skipConfidentialContent)
                Toggle("settings.skipTransient", isOn: $settings.skipTransientContent)
                Toggle("settings.skipSecureInput", isOn: $settings.skipTextInSecureInput)
            } header: {
                Text("settings.section.sensitive")
            } footer: {
                Text("settings.sensitive.hint")
            }

            Section {
                ForEach(ClipKind.allCases) { kind in
                    Toggle(LocalizedStringKey(kind.localizationKey), isOn: skippedBinding(for: kind))
                }
            } header: {
                Text("settings.section.skipKinds")
            } footer: {
                Text("settings.skipKinds.hint")
            }
        }
        .formStyle(.grouped)
    }

    private func skippedBinding(for kind: ClipKind) -> Binding<Bool> {
        Binding(
            get: { settings.skippedKinds.contains(kind) },
            set: { skip in
                if skip {
                    settings.skippedKinds.insert(kind)
                } else {
                    settings.skippedKinds.remove(kind)
                }
            }
        )
    }

    private static func name(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        let bundleName = Bundle(url: url)?.object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String
        return bundleName ?? url.deletingPathExtension().lastPathComponent
    }

    private func pickApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier, !settings.ignoredBundleIDs.contains(bundleID) else { continue }
            settings.ignoredBundleIDs.append(bundleID)
        }
    }
}
