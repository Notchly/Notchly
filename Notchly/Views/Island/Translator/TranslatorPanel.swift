import SwiftUI

struct TranslatorPanel: View {
    @ObservedObject var manager: TranslationManager
    @State private var showsOriginal = false

    var body: some View {
        VStack(spacing: 10) {
            languages
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary.opacity(0.65), in: .rect(cornerRadius: 10))
                .clipped()
                .id(manager.sessionID)
            if let message {
                Text(verbatim: message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
        .font(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onChange(of: manager.sessionID) { _, _ in showsOriginal = false }
        .onChange(of: manager.stage) { _, _ in showsOriginal = false }
        .privacySensitive()
    }

    private var original: TranslationLanguage? { manager.source ?? manager.detectedSource }

    private var destination: TranslationLanguage? {
        manager.usesAutomaticTarget && original == nil ? nil : manager.effectiveTarget
    }

    private func changeLanguage(_ update: () -> Void) {
        let retry: Bool
        if case .failed = manager.stage {
            retry = original == nil || original == destination
        } else {
            retry = false
        }
        update()
        if retry { manager.translate() }
    }

    // Keep Auto distinct from an explicit choice of the same language.
    private var targetSelection: Binding<TranslationLanguage?> {
        Binding(get: { manager.usesAutomaticTarget ? nil : manager.effectiveTarget }) { language in
            changeLanguage {
                if let language { manager.chooseTarget(language) }
                else { manager.resetTargetChoice() }
            }
        }
    }

    private var languages: some View {
        HStack(spacing: 8) {
            Image(systemName: "character.bubble.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityLabel("AI Translator")
            if manager.isBusy {
                Text(original?.name ?? "Auto")
            } else {
                Picker("Translate from", selection: Binding(get: { manager.source }, set: { language in
                    changeLanguage { manager.source = language }
                })) {
                    Text(manager.detectedSource.map { "Auto (\($0.name))" } ?? "Auto")
                        .tag(TranslationLanguage?.none)
                    ForEach(TranslationLanguage.allCases) { language in
                        Text(language.name).tag(Optional(language))
                    }
                }
                .accessibilityLabel("Translate from")
            }
            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if manager.isBusy {
                Text(destination?.name ?? "Auto")
            } else {
                Picker("Translate into", selection: targetSelection) {
                    if manager.automaticTarget {
                        Text(manager.usesAutomaticTarget ? destination.map { "Auto (\($0.name))" } ?? "Auto" : "Auto")
                            .tag(TranslationLanguage?.none)
                    }
                    ForEach(TranslationLanguage.allCases) { language in
                        Text(language.name).tag(Optional(language))
                    }
                }
                .accessibilityLabel("Translate into")
            }
        }
        .lineLimit(1)
        .frame(height: 24)
        .labelsHidden()
        .pickerStyle(.menu)
    }

    @ViewBuilder private var content: some View {
        switch manager.stage {
        case .loading, .translating:
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(manager.stage == .loading ? "Loading model…" : "Translating…")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .result:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: manager.result)
                        .font(.title3)
                        .accessibilityLabel("Translation")
                        .accessibilityValue(Text(verbatim: manager.result))
                    DisclosureGroup("Original", isExpanded: $showsOriginal) {
                        Text(verbatim: manager.text)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: showsOriginal) { _, _ in manager.touch() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
        case .editing, .failed, .incomplete:
            TranslationEditor(text: $manager.text, copyInput: manager.copyInput,
                              submit: manager.translate, cancel: manager.close)
                .overlay(alignment: .topLeading) {
                    if manager.text.isEmpty {
                        Text("Type or paste text…")
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    private var message: String? {
        switch manager.stage {
        case .failed(let reason): reason
        case .incomplete: "Translation incomplete. Shorten the original and try again."
        case .result: manager.copyError
        default: nil
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(manager.isBusy ? "Cancel" : "Close", action: manager.close)
                .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            if manager.stage == .result {
                Button("Swap Languages", action: manager.swapLanguages)
                    .help("Use this translation as the original and reverse the languages.")
                Button(action: manager.copyResult) {
                    Label(manager.copied ? "Copied" : "Copy", systemImage: manager.copied ? "checkmark" : "doc.on.doc")
                }
                .keyboardShortcut("c")
                .buttonStyle(.borderedProminent)
                .help("Copy the translation on this Mac.")
            } else if !manager.isBusy {
                let count = manager.text.prefix(4_001).count
                Text(count > 4_000 ? "Over 4,000 characters" : "\(count) / 4,000")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(count > 4_000 ? Color.orange : .secondary)
                Button("Translate", action: manager.translate)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Translate (⌘Return)")
            }
        }
        .lineLimit(1)
        .frame(height: 28)
    }
}
