import SwiftUI

/// AX positions start at the upper left of the primary display. Keep the
/// pointer on the selection even when the bubble hits a screen edge.
struct SelectionTranslationPlacement {
    let frame: CGRect
    let expandedFrame: CGRect
    let above: Bool
    let pointerX: CGFloat
    static let pointerHeight: CGFloat = 8

    // AppKit interpolates the panel's origin and width together. Counter its
    // horizontal movement so the tip stays on the selection during a resize.
    func pointerX(forWidth width: CGFloat) -> CGFloat {
        guard expandedFrame.width > frame.width else { return pointerX }
        let progress = (width - frame.width) / (expandedFrame.width - frame.width)
        return pointerX + (frame.minX - expandedFrame.minX) * progress
    }

    init?(bounds: CGRect, primaryTop: CGFloat, visibleFrames: [CGRect]) {
        guard !bounds.isInfinite, bounds.minX.isFinite, bounds.maxX.isFinite, bounds.minY.isFinite, bounds.maxY.isFinite,
              bounds.size.width > 0, bounds.size.height > 0 else { return nil }
        let selection = CGRect(x: bounds.minX, y: primaryTop - bounds.maxY,
                               width: bounds.width, height: bounds.height)
        let candidates = visibleFrames.compactMap { screen -> (CGRect, CGRect)? in
            let part = screen.intersection(selection)
            return part.isEmpty ? nil : (screen, part)
        }
        guard let (screen, anchor) = candidates.max(by: {
            $0.1.width * $0.1.height < $1.1.width * $1.1.height
        }) else { return nil }
        let area = screen.insetBy(dx: 8, dy: 8)
        guard area.width >= 256, area.height >= 120 else { return nil }
        let width = min(area.width, 336)
        let height = min(area.height, 174)
        let gap: CGFloat = 4
        let up = area.maxY - anchor.maxY - gap
        let down = anchor.minY - area.minY - gap
        above = up >= height || up >= down
        func leftEdge(_ width: CGFloat) -> CGFloat {
            min(max(area.minX, anchor.midX - width / 2), area.maxX - width)
        }
        let x = leftEdge(width)
        let y = above ? anchor.maxY + gap : anchor.minY - gap - height
        frame = CGRect(x: x, y: min(max(area.minY, y), area.maxY - height), width: width, height: height)
        pointerX = min(max(24, anchor.midX - x), width - 24)

        // Grow away from the selection, on the same display and same side.
        let wide = min(area.width, 520)
        let tall = min(above ? area.maxY - frame.minY : frame.maxY - area.minY, 360)
        expandedFrame = CGRect(x: leftEdge(wide), y: above ? frame.minY : frame.maxY - tall,
                               width: wide, height: tall)
    }
}

@MainActor
final class SelectionTranslationPopup {
    private let present: @MainActor (NSPanel) -> Void
    private var window: NSPanel?
    private var fading: NSPanel?

    init(present: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.present = present
    }

    func contains(_ point: CGPoint) -> Bool {
        window?.frame.contains(point) == true
    }

    func show(manager: TranslationManager, bounds: CGRect) {
        dismiss(animated: false)
        let screens = NSScreen.screens
        guard !isScreenLocked(), let primary = screens.first,
              let placement = SelectionTranslationPlacement(
                bounds: bounds, primaryTop: primary.frame.maxY, visibleFrames: screens.map(\.visibleFrame)
              ) else { return }
        let panel = SelectionPanel(contentRect: placement.frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.isMovable = false
        panel.isRestorable = false
        panel.isReleasedWhenClosed = false
        panel.canBecomeVisibleWithoutLogin = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "Selection Translation"
        let host = SelectionHost(rootView: SelectionCard(manager: manager, placement: placement) { [weak panel] target in
            panel?.resize(to: target)
        })
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        self.window = panel
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate { panel.alphaValue = 0 }
        present(panel)
        if animate, window === panel {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
        panel.invalidateShadow()
    }

    func dismiss(animated: Bool) {
        finishFade()
        guard let panel = window else { return }
        window = nil
        fading = panel
        panel.ignoresMouseEvents = true
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !isScreenLocked() else {
            finishFade()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            guard let self, let panel else { return }
            Task { @MainActor in
                guard self.fading === panel else { return }
                self.finishFade()
            }
        }
    }

    private func finishFade() {
        fading?.orderOut(nil)
        fading?.contentView = nil
        fading = nil
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func resize(to target: CGRect) {
        guard !ignoresMouseEvents else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setFrame(target, display: true)
            invalidateShadow()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.invalidateShadow() }
        }
    }
}

private final class SelectionHost: NSHostingView<SelectionCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SelectionCard: View {
    @ObservedObject var manager: TranslationManager
    let placement: SelectionTranslationPlacement
    let resize: (CGRect) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var choosing: LanguageSide?
    @State private var expanded = false

    private enum LanguageSide { case source, target }
    private var original: TranslationLanguage? { manager.source ?? manager.detectedSource }
    private var destination: TranslationLanguage? {
        manager.usesAutomaticTarget && original == nil ? nil : manager.effectiveTarget
    }

    // Keep choices inside the nonactivating popup. A menu in another window
    // would count as an outside click and discard the current selection.
    private var languageChoice: LanguageSide? {
        if let choosing { return choosing }
        guard case .failed = manager.stage else { return nil }
        if original == nil { return .source }
        return original == destination ? .target : nil
    }

    var body: some View {
        let shape = SelectionBubble(placement: placement)
        let compact = placement.frame.height < 150
        VStack(spacing: compact ? 4 : 6) {
            HStack(spacing: 6) {
                if placement.frame.width >= 300 {
                    Image(systemName: "character.bubble.fill").foregroundStyle(.secondary)
                }
                languageButton(.source, language: original)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                languageButton(.target, language: destination)
                Spacer(minLength: 0)
                if placement.expandedFrame != placement.frame {
                    expandButton
                }
                Button(action: manager.close) {
                    Label("Close Translation", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.hierarchical)
                        .font(.title3)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("Close Translation")
            }
            .font(.headline)
            .lineLimit(1)
            .frame(height: 24)
            Group {
                if let languageChoice { choices(for: languageChoice) }
                else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if manager.stage == .result, languageChoice == nil, let error = actionError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 6 : 9)
        .padding(placement.above ? .bottom : .top, SelectionTranslationPlacement.pointerHeight)
        .background {
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            else { shape.fill(.regularMaterial) }
        }
        .overlay { shape.stroke(.separator, lineWidth: 0.75).allowsHitTesting(false) }
        .environment(\.appearsActive, true)
        .privacySensitive()
    }

    private var expandButton: some View {
        let title = expanded ? "Collapse Translation" : "Expand Translation"
        return Button {
            manager.touch()
            expanded.toggle()
            resize(expanded ? placement.expandedFrame : placement.frame)
        } label: {
            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .help(title)
    }

    private var actionError: String? {
        if manager.copyError != nil { return "Copy failed" }
        return manager.pasteError
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button(action: manager.openSelectionInPanel) {
                ViewThatFits(in: .horizontal) {
                    Text("Open Translator").fixedSize()
                    Image(systemName: "arrow.up.right.square").frame(width: 24, height: 24)
                }
            }
            .buttonStyle(.link)
            .accessibilityLabel("Open Translator")
            .help("Open Translator")
            Spacer(minLength: 0)
            if languageChoice != nil {
                Label("Scroll", systemImage: "arrow.up.and.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if manager.stage == .result {
                Button(action: manager.copyResult) {
                    Label(manager.copied ? "Copied" : "Copy", systemImage: manager.copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .help(manager.copyError ?? "Copy Translation")
                if manager.canPaste {
                    Button(action: manager.pasteResult) {
                        Label(manager.isPasting ? "Pasting…" : "Paste", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(manager.isPasting)
                    .help("Replace the selected text with this translation")
                }
            }
        }
        .controlSize(.small)
        .lineLimit(1)
        .frame(height: 24)
    }

    private func languageButton(_ side: LanguageSide, language: TranslationLanguage?) -> some View {
        let title = side == .source ? "Original language" : "Translate into"
        let label = language?.name ?? "Auto"
        return Button {
            manager.touch()
            choosing = choosing == side ? nil : side
        } label: {
            HStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    Text(label).fixedSize()
                    Text(language?.rawValue.uppercased() ?? "Auto")
                }
                Image(systemName: languageChoice == side ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .help("\(title) · \(label)")
    }

    private func choices(for side: LanguageSide) -> some View {
        let pair = [manager.firstLanguage, manager.secondLanguage]
        let languages = pair + TranslationLanguage.allCases.filter { !pair.contains($0) }
        let showAuto = side == .source ? manager.source != nil : manager.automaticTarget && !manager.usesAutomaticTarget
        let omitted = side == .source ? manager.source : original
        return VStack(alignment: .leading, spacing: 4) {
            if placement.frame.height >= 150 {
                Group {
                    if side == .source { Text("Choose the original language") }
                    else if let original, original == destination { Text("Already \(original.name). Translate into") }
                    else { Text("Translate into") }
                }
                .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    if showAuto { choiceButton(nil, for: side) }
                    ForEach(languages.filter { $0 != omitted }) { language in
                        choiceButton(language, for: side)
                    }
                }
                .padding(.trailing, 8)
            }
            .id(side)
            .scrollIndicatorsFlash(onAppear: true)
        }
    }

    private func choiceButton(_ language: TranslationLanguage?, for side: LanguageSide) -> some View {
        Button {
            choose(language, for: side)
        } label: {
            Text(language?.name ?? "Auto")
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
    }

    private func choose(_ language: TranslationLanguage?, for side: LanguageSide) {
        guard manager.presentation == .selection else { return }
        choosing = nil
        if side == .source { manager.source = language }
        else if let language { manager.chooseTarget(language) }
        else { manager.resetTargetChoice() }
        manager.translate()
    }

    @ViewBuilder private var content: some View {
        switch manager.stage {
        case .loading, .translating:
            HStack {
                ProgressView().controlSize(.small)
                Text(manager.stage == .loading ? "Loading model…" : "Translating…")
            }
            .foregroundStyle(.secondary)
        case .result:
            ScrollView {
                Text(verbatim: manager.result)
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.vertical, placement.frame.height < 150 ? 5 : 0)
        case .failed(let reason):
            Text(verbatim: reason).foregroundStyle(.secondary)
        case .incomplete:
            Text("Translation incomplete. Try a shorter selection.").foregroundStyle(.secondary)
        case .editing:
            EmptyView()
        }
    }
}

private struct SelectionBubble: Shape {
    let placement: SelectionTranslationPlacement

    func path(in rect: CGRect) -> Path {
        let pointerX = placement.pointerX(forWidth: rect.width)
        let edge = rect.height - SelectionTranslationPlacement.pointerHeight
        let radius: CGFloat = 16
        let width = rect.width
        var path = Path()
        path.move(to: CGPoint(x: radius, y: 0))
        path.addLine(to: CGPoint(x: width - radius, y: 0))
        path.addQuadCurve(to: CGPoint(x: width, y: radius), control: CGPoint(x: width, y: 0))
        path.addLine(to: CGPoint(x: width, y: edge - radius))
        path.addQuadCurve(to: CGPoint(x: width - radius, y: edge), control: CGPoint(x: width, y: edge))
        path.addLine(to: CGPoint(x: pointerX + 8, y: edge))
        path.addLine(to: CGPoint(x: pointerX, y: rect.height))
        path.addLine(to: CGPoint(x: pointerX - 8, y: edge))
        path.addLine(to: CGPoint(x: radius, y: edge))
        path.addQuadCurve(to: CGPoint(x: 0, y: edge - radius), control: CGPoint(x: 0, y: edge))
        path.addLine(to: CGPoint(x: 0, y: radius))
        path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: .zero)
        path.closeSubpath()
        return placement.above ? path : path.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.height))
    }
}
