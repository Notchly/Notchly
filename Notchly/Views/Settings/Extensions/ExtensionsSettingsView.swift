import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsSettingsView: View {
    @ObservedObject var manager: TranslationManager
    @State private var confirmRemoval = false
    @State private var showRequirements = false

    private var store: ModelStore { manager.store }
    private var downloadSize: String {
        ByteCountFormatter.string(fromByteCount: store.manifest.bytes, countStyle: .file)
    }
    private var diskUsage: String {
        ByteCountFormatter.string(fromByteCount: store.diskBytes, countStyle: .file)
    }
    private var removalSize: String {
        store.diskBytes > 0 ? diskUsage : "size unknown"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "character.bubble.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.blue.gradient, in: .rect(cornerRadius: 10))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(manager.feature.title).font(.headline)
                        Text(manager.feature.description)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)

                if let notice = manager.settingsNotice {
                    Label(notice, systemImage: "info.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
                languageSettings
                    .disabled(manager.isRemoving)
                LabeledContent("Model", value: store.manifest.name)
                LabeledContent("Source") {
                    Link("Tencent on Hugging Face", destination: store.manifest.repositoryURL)
                        .help(store.manifest.repo)
                }
                LabeledContent("License") {
                    Link(store.manifest.license, destination: store.manifest.licenseURL)
                }
                if store.installed {
                    LabeledContent("Revision", value: String(store.manifest.revision.prefix(12)))
                        .help(store.manifest.revision)
                    LabeledContent("Disk usage", value: diskUsage)
                } else {
                    LabeledContent("Download size", value: downloadSize)
                }
                controls
            } footer: {
                Text("Translation runs on this Mac. Notchly keeps no translation history. Other apps on this Mac can read text you copy.")
            }
            .id(manager.feature.id)

            Section("Translate Text") {
                Label {
                    Text("Select text in an app, then choose Services → Translate in Notchly. Availability depends on the app.")
                } icon: {
                    Image(systemName: "text.cursor")
                }
                Label {
                    Text("For manual input, open Notchly in the menu bar and choose Translate Text…")
                } icon: {
                    Image(systemName: "menubar.rectangle")
                }
                Label {
                    Text("If an app doesn’t share your selection, copy the text and choose Translate Clipboard… from the Notchly menu.")
                } icon: {
                    Image(systemName: "doc.on.clipboard")
                }
                Label {
                    Text("Assign a shortcut in System Settings → Keyboard → Keyboard Shortcuts → Services.")
                } icon: {
                    Image(systemName: "keyboard")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
        .alert("Uninstall AI Translator?", isPresented: $confirmRemoval) {
            Button("Uninstall", role: .destructive, action: manager.uninstall)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the model files (\(removalSize)), cancels any current translation and resets the translator settings. You can reinstall later.")
        }
        .alert("AI Translator Requirements", isPresented: $showRequirements) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Use the native Apple Silicon version of Notchly on a Mac with Metal support. Installing requires a \(downloadSize) download and at least 256 MiB of additional free space.")
        }
    }

    @ViewBuilder private var controls: some View {
        if manager.isRemoving {
            working("Freeing up disk space…")
        } else if let reason = manager.unavailableReason {
            Label(reason, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("View Requirements") { showRequirements = true }
                Spacer()
                if store.hasFiles { removeButton }
            }
        } else {
            switch store.state {
            case .notInstalled:
                HStack {
                    Text("Not installed").foregroundStyle(.secondary)
                    Spacer()
                    Button("Install · \(downloadSize)", action: manager.install)
                        .buttonStyle(.borderedProminent)
                }
            case .downloading(let received):
                downloadProgress(received: received)
            case .verifying:
                working("Verifying model file…", cancellable: true)
            case .installed:
                installedControls
            case .uninstalling:
                working("Freeing up disk space…")
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                if store.hasFiles {
                    LabeledContent("Remaining model files", value: removalSize)
                } else {
                    Text("No model files are installed.").foregroundStyle(.secondary)
                }
                HStack {
                    Button(store.hasFiles ? "Reinstall · \(downloadSize)" : "Retry · \(downloadSize)", action: manager.install)
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    if store.hasFiles {
                        Button("Retry Uninstall…", role: .destructive) { confirmRemoval = true }
                    }
                }
            }
        }
    }

    @ViewBuilder private var installedControls: some View {
        if manager.enabled {
            HStack {
                Label("Enabled", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
                Spacer()
                Button("Translate…", action: manager.openManual)
                    .buttonStyle(.borderedProminent)
            }
            SelectionTranslationSettings(manager: manager)
            HStack {
                Button("Disable") { manager.setEnabled(false) }
                    .help("Keep the model on this Mac and stop translation.")
                Spacer()
                removeButton
            }
        } else {
            Text("Disabled. The model is stored on this Mac.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Enable") { manager.setEnabled(true) }
                    .buttonStyle(.borderedProminent)
                Spacer()
                removeButton
            }
        }
    }

    @ViewBuilder private var languageSettings: some View {
        Picker("Translate into", selection: $manager.preferredTarget) {
            Text("Automatic").tag(TranslationLanguage?.none)
            Divider()
            ForEach(TranslationLanguage.allCases) { language in
                Text(language.name).tag(Optional(language))
            }
        }
        .pickerStyle(.menu)
        .help("Choose a language for all translations or switch automatically between two languages.")
        if manager.automaticTarget {
            DisclosureGroup {
                languagePicker("First language", selection: Binding(get: { manager.firstLanguage }, set: manager.setFirstLanguage))
                languagePicker("Second language", selection: Binding(get: { manager.secondLanguage }, set: manager.setSecondLanguage))
                languagePicker("Fallback language", selection: $manager.fallbackLanguage)
                Text(fallbackDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                LabeledContent("Language pair", value: "\(manager.firstLanguage.name) ↔ \(manager.secondLanguage.name)")
            }
        }
    }

    private var fallbackDescription: String {
        let language = manager.fallbackLanguage
        let fallback = "Other languages translate into \(language.name)."
        guard language != manager.firstLanguage, language != manager.secondLanguage else { return fallback }
        return fallback + " Text already in \(language.name) translates into \(manager.firstLanguage.name)."
    }

    private func languagePicker(_ title: String, selection: Binding<TranslationLanguage>) -> some View {
        Picker(title, selection: selection) {
            ForEach(TranslationLanguage.allCases) { language in
                Text(language.name).tag(language)
            }
        }
    }

    private func downloadProgress(received: Int64) -> some View {
        let total = store.manifest.bytes
        let ratio = min(1, max(0, Double(received) / Double(total)))
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(received / 1_000_000) MB of \(total / 1_000_000) MB")
                    Spacer()
                    Text(ratio, format: .percent.precision(.fractionLength(0)))
                }
                .monospacedDigit()
                ProgressView(value: ratio)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Downloading model")
            }
            Button("Cancel", action: manager.cancelInstall)
        }
    }

    private func working(_ status: String, cancellable: Bool = false) -> some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(status)
            Spacer()
            if cancellable { Button("Cancel", action: manager.cancelInstall) }
        }
    }

    private var removeButton: some View {
        Button("Uninstall…", role: .destructive) { confirmRemoval = true }
    }
}

private struct SelectionTranslationSettings: View {
    @ObservedObject var manager: TranslationManager
    @State private var invalidApp = false

    var body: some View {
        SettingsToggleRow(
            title: "Auto-translate selection",
            subtitle: "Off by default. Show a translation above selected text after a 400 ms pause in supported apps. Requires Accessibility access.",
            isOn: Binding(get: { manager.autoTranslateSelection }, set: manager.setAutoTranslateSelection)
        )

        SettingsToggleRow(
            title: "Translate with double ⌘C",
            subtitle: "Press ⌘C twice within 0.5 seconds to translate newly copied text. The popup appears above the selection or nearby if the app hides its position. Requires Accessibility access.",
            isOn: Binding(get: { manager.translateOnDoubleCopy }, set: manager.setTranslateOnDoubleCopy)
        )

        if manager.autoTranslateSelection || manager.translateOnDoubleCopy {
            VStack(alignment: .leading, spacing: 8) {
                if manager.autoTranslateSelection && manager.translateOnDoubleCopy {
                    Text("To use only the shortcut, turn off Auto-translate selection.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(manager.selectionStatus.message(automatic: manager.autoTranslateSelection,
                                                         doubleCopy: manager.translateOnDoubleCopy))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Check Again") { manager.retrySelectionMonitoring.send() }
                }
                if [.needsAccess, .mouseUnavailable, .keyboardUnavailable].contains(manager.selectionStatus) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        Link("Open Accessibility Settings", destination: url)
                    }
                    Button("Show Running App in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
            }
        }

        // Let people exclude sensitive apps before enabling automatic translation.
        DisclosureGroup("Excluded Apps (\(manager.excludedTranslationApps.count))") {
            Text("Skip both selection and double ⌘C translation in these apps. You can still translate manually.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(manager.excludedTranslationApps, id: \.self) { bundleID in
                ExcludedAppRow(bundleID: bundleID) {
                    manager.setTranslationAppExcluded(bundleID, excluded: false)
                }
            }
            Button("Add Apps…", systemImage: "plus", action: chooseApps)
            if invalidApp {
                Text("Some apps couldn’t be added. Choose apps with a bundle identifier.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.title = "Exclude Apps from Translation Shortcuts"
        panel.prompt = "Exclude"
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, manager.enabled else { return }
            invalidApp = false
            for url in panel.urls {
                guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                    invalidApp = true
                    continue
                }
                manager.setTranslationAppExcluded(id, excluded: true)
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            panel.begin(completionHandler: complete)
        }
    }
}

private struct ExcludedAppRow: View {
    let bundleID: String
    let remove: () -> Void
    @State private var name: String?

    var body: some View {
        HStack {
            Text(verbatim: name ?? bundleID)
                .lineLimit(1)
                .help(bundleID)
            Spacer()
            Button("Remove", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(name ?? bundleID) from excluded apps")
                .help("Remove from excluded apps")
        }
        .onAppear {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                name = FileManager.default.displayName(atPath: url.path)
            }
        }
    }
}
