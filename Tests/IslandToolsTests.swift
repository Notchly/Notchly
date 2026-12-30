import AppKit
import SwiftUI
import UniformTypeIdentifiers

func testPlaybackQueue() {
    var gesture = TrackSwipe()
    precondition(!gesture.accepts(dx: 2, dy: 0, phase: .began, momentum: [], timestamp: 0))
    precondition(gesture.accepts(dx: -18, dy: 1, phase: .changed, momentum: [], timestamp: 0.02))
    precondition(!gesture.accepts(dx: -28, dy: 1, phase: .changed, momentum: [], timestamp: 0.05))
    precondition(!gesture.accepts(dx: -19, dy: 1, phase: [], momentum: .changed, timestamp: 0.07))
    precondition(gesture.accepts(dx: 22, dy: 1, phase: .began, momentum: [], timestamp: 0.15))
    precondition(gesture.accepts(dx: 0, dy: 12, phase: .began, momentum: [], timestamp: 0.31))
    precondition(gesture.accepts(dx: 15, dy: 2, phase: [], momentum: [], timestamp: 0.36))
    precondition(!gesture.accepts(dx: 16, dy: 2, phase: [], momentum: [], timestamp: 0.45))
    precondition(gesture.accepts(dx: 16, dy: 2, phase: [], momentum: [], timestamp: 0.70))

    var queue = PlaybackQueue()
    let spotify = "com.spotify.client"
    let music = "com.apple.Music"
    for command in [PlaybackCommand.next, .next, .previous] {
        precondition(command.canSkipDirectly(bundleID: spotify, musicEnabled: false, spotifyEnabled: true))
        precondition(!command.canSkipDirectly(bundleID: spotify, musicEnabled: true, spotifyEnabled: false))
        precondition(queue.append(command, player: spotify))
    }
    precondition(queue.take(for: spotify) == .next)
    precondition(queue.take(for: spotify) == .next)
    precondition(queue.take(for: spotify) == .previous)
    precondition(queue.take(for: spotify) == nil)
    for _ in 0..<12 { precondition(queue.append(.next, player: spotify)) }
    precondition(!queue.append(.next, player: spotify))
    precondition(queue.take(for: music) == nil && queue.isEmpty)
    print("Ordered playback commands, bounded bursts and player changes passed.")
}

func testDisplayPlacement() {
    let frame = CGRect(x: -1536, y: 256, width: 1536, height: 864)
    for position in [-10.0, -0.5, 0.0, 0.5, 10.0, .nan] {
        let center = DisplayPlacement.centerX(in: frame, panelWidth: 456, hasCutout: false, position: position)
        precondition(center - 228 >= frame.minX && center + 228 <= frame.maxX)
        precondition(DisplayPlacement.centerX(in: frame, panelWidth: 456, hasCutout: true, position: position) == frame.midX)
    }
    for width in [280.0, 318, 360] {
        for music in [true, false] {
            for volume in [true, false] {
                let layout = IslandLayout(status: .opened, isMusicModule: music,
                                          showChargingPop: false, isMusicVolumeControlExpanded: volume,
                                          closedHeight: 36, islandWidth: width,
                                          allowsCompactBaseWidth: false, idleWidthOverride: nil)
                precondition(layout.islandSize.height * 1.012 < 280)
                precondition((layout.islandSize.width + 2 * layout.cornerRadius) * 1.012 < 456)
                precondition(layout.islandSize.height >= (music ? layout.musicOpenedSize : layout.openedSize).height + 36)
            }
        }
    }
    print("Display bounds, cutout placement and expanded toolbar sizing passed.")
}

func testIslandTabs() {
    let motion = IslandTabMotion(enabled: true)
    let reduced = IslandTabMotion(enabled: false)
    precondition(motion.animation != nil && reduced.animation == nil)
    // Files → Clipboard and Timer → Pomodoro follow the main tab direction.
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
        let next = motion.offset(from: .timer, to: .agenda, direction: direction)
        precondition(motion.offset(forward: true, direction: direction) == next)
        precondition(motion.offset(forward: false, direction: direction) == -next)
        precondition(reduced.offset(forward: true, direction: direction) == 0)
    }
    for (i, start) in IslandTool.allCases.enumerated() {
        for (j, end) in IslandTool.allCases.enumerated() {
            let x = motion.offset(from: start, to: end, direction: .leftToRight)
            precondition(i == j ? x == 0 : (i < j ? x > 0 : x < 0))
            precondition(motion.offset(from: start, to: end, direction: .rightToLeft) == -x)
            precondition(reduced.offset(from: start, to: end, direction: .leftToRight) == 0)
        }
    }

    // A tall outgoing page must stay out of the toolbar on the shortest tab.
    for height: CGFloat in [170, 228, 262, 266] {
        let size = CGSize(width: 392, height: height)
        let page = IslandTabContent(previous: .timer, selected: .shelf, motion: motion, size: size) {
            Color.white.frame(width: 360, height: 262)
        }
        .frame(width: size.width, height: height, alignment: .top)
        guard let image = ImageRenderer(content: page).cgImage else {
            preconditionFailure("Unable to render tab")
        }
        let pixels = NSBitmapImageRep(cgImage: image)
        let edge = Int(height - IslandToolBar.height)
        precondition(pixels.colorAt(x: image.width / 2, y: edge - 1)!.alphaComponent == 1)
        precondition(pixels.colorAt(x: image.width / 2, y: edge)!.alphaComponent == 0)
    }
    print("Tab direction, reduced motion and rendered toolbar clearance passed.")
}

func testTimerModePicker() async throws {
    let suite = "NotchlyTimerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let manager = FocusTimerManager(defaults: defaults)
    manager.send(.configure(minutes: 30))
    let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 360, height: IslandLayout.toolContentHeight),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    let host = NSHostingView(rootView: TimerPanel(manager: manager, motion: IslandTabMotion(enabled: true)))
    panel.contentView = host
    host.layoutSubtreeIfNeeded()
    func findPicker(in view: NSView) -> NSSegmentedControl? {
        if let picker = view as? NSSegmentedControl { return picker }
        for child in view.subviews {
            if let picker = findPicker(in: child) { return picker }
        }
        return nil
    }
    guard let picker = findPicker(in: host) else { preconditionFailure("Missing timer mode picker") }
    let initial = picker.convert(picker.bounds, to: host)
    // Reverse the transition while the outgoing page is still fading.
    for index in [1, 0, 1, 0] {
        picker.selectedSegment = index
        precondition(picker.sendAction(picker.action, to: picker.target))
        try await Task.sleep(for: .milliseconds(45))
        host.layoutSubtreeIfNeeded()
        precondition(findPicker(in: host) === picker && picker.convert(picker.bounds, to: host) == initial)
        precondition(manager.timer.state == .idle && manager.timer.minutes == 30)
        precondition(manager.timer.phase == (index == 0 ? .countdown : .focus))
        precondition(manager.timer.duration == (index == 0 ? 30 : 25) * 60)
    }
    print("Timer mode picker placement, rapid reversals and countdown preservation passed.")
}

func testIslandCollapse() {
    for status in [IslandStatus.opened, .musicPreview] {
        precondition(status.shouldAutoClose(pointerInside: false))
        precondition(!status.shouldAutoClose(pointerInside: true))
    }
    for status in [IslandStatus.closed, .agentPreview, .volumePreview, .networkPreview, .popping] {
        precondition(!status.shouldAutoClose(pointerInside: false))
    }
    precondition((IslandLayout.toolsSize.width + 2 * IslandLayout.toolsRadius) * 1.012 < 456)
    precondition(IslandLayout.toolsSize.height * 1.012 < 280)

    // Sample a 380 ms close at approximately 120 Hz. The bottom edge must
    // approach its resting position continuously, without bouncing past it.
    let curve = IslandMotion.collapseCurve
    var previous = curve.value(at: 0)
    precondition(previous == 0)
    for frame in 1...46 {
        let progress = curve.value(at: Double(frame) / 46)
        precondition(progress >= previous && progress <= 1)
        previous = progress
    }
    precondition(previous == 1)

    // Sample the real mask at the top center of the overlay window. The
    // widest panel closing to the idle notch changes both axes at once.
    let idle = IslandLayout(status: .closed, isMusicModule: false, showChargingPop: false,
                            isMusicVolumeControlExpanded: false, closedHeight: 36, islandWidth: 318,
                            allowsCompactBaseWidth: false, idleWidthOverride: nil)
    for cutout: CGFloat in [0, 164, 202, 220] {
        for content in [false, true] {
            let size = idle.sizeWithActivity(content ? idle.closedSize : idle.idleSize, cutoutWidth: cutout)
            precondition(size.height == idle.closedHeight)
            precondition((size.width - cutout) / 2 >= IslandLayout.activityInset + IslandLayout.activityTimeWidth)
            precondition((size.width + 2 * idle.cornerRadius) * 1.02 <= 456)
        }
    }
    for time in [0.0, 0.25, 0.5, 0.75, 1.0] {
        let progress = curve.value(at: time)
        func interpolate(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            start + (end - start) * progress
        }
        let size = CGSize(width: interpolate(IslandLayout.toolsSize.width, idle.idleSize.width),
                          height: interpolate(IslandLayout.toolsSize.height, idle.idleSize.height))
        let panel = IslandContainerView(
            size: size, cornerRadius: interpolate(IslandLayout.toolsRadius, idle.cornerRadius),
            spacing: idle.spacing
        ) { Color.clear.frame(width: size.width, height: size.height) }
            .frame(width: 456, height: 280, alignment: .top)
        guard let image = ImageRenderer(content: panel).cgImage else {
            preconditionFailure("Unable to render notch")
        }
        let pixels = NSBitmapImageRep(cgImage: image)
        // Bitmap rows start at the top, even on a non-flipped AppKit view.
        let rows = (0..<pixels.pixelsHigh).filter {
            pixels.colorAt(x: pixels.pixelsWide / 2, y: $0)!.alphaComponent > 0.5
        }
        precondition(rows == Array(0..<Int(size.height.rounded())))
    }
    print("Notch collapse curve, rendered bounds and pointer re-entry checks passed.")
}

func testFileShelf() async throws {
    // Keep the drop target and bottom toolbar inside the existing island window.
    // Only whole file rows should push the toolbar down.
    for hasMessage in [false, true] {
        var previousHeight: CGFloat = 0
        for count in 0...FileShelf.capacity {
            let layout = FileShelfLayout(count: count, hasMessage: hasMessage)
            let size = IslandLayout.toolsSize(contentHeight: layout.height)
            precondition(size.width == IslandLayout.toolsSize.width && size.height <= IslandLayout.toolsSize.height)
            precondition(layout.capacity == (hasMessage ? 2 : 3))
            if count > 1 {
                let expectedGrowth = count <= layout.capacity ? FileShelfLayout.row : 0
                precondition(size.height - previousHeight == expectedGrowth)
            }
            previousHeight = size.height
        }
    }
    precondition(ShelfMotion(enabled: false).animation == nil)
    print("Shelf sizing, message space, scrolling limits and reduced motion passed.")

    let shelf = FileShelf()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("trial with spaces-\(UUID().uuidString)")
    try Data("test".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    for enabled in [true, false] {
        precondition(FileShelf.pasteAction("v", modifiers: .control, historyEnabled: enabled) == .files)
        precondition(FileShelf.pasteAction("V", modifiers: [.command, .capsLock], historyEnabled: enabled)
                     == (enabled ? .history : .files))
        precondition(FileShelf.pasteAction("v", modifiers: [.control, .shift], historyEnabled: enabled) == nil)
        precondition(FileShelf.pasteAction("v", modifiers: [.command, .option], historyEnabled: enabled) == nil)
        precondition(FileShelf.pasteAction("x", modifiers: .control, historyEnabled: enabled) == nil)
        precondition(FileShelf.pasteAction("v", modifiers: [], historyEnabled: enabled) == nil)
    }

    let group = ["Photo 10.png", "photo 2.png", "Zebra.txt"].map { file.appendingPathComponent($0) }
    let date = Date()
    shelf.add(Array(group.prefix(2)), at: date)
    shelf.add([group[2], group[1]], at: date.addingTimeInterval(10))
    precondition(shelf.sortedFiles(by: .dateAdded) == [group[2], group[0], group[1]])
    precondition(shelf.sortedFiles(by: .name) == [group[1], group[0], group[2]])
    precondition(shelf.files == group && shelf.dateAdded(group[1]) == date)
    shelf.remove(group[0])
    precondition(shelf.dateAdded(group[0]) == nil)
    shelf.add([group[0]], at: date.addingTimeInterval(20))
    precondition(shelf.sortedFiles(by: .dateAdded).first == group[0])
    shelf.clear()
    precondition(group.allSatisfy { shelf.dateAdded($0) == nil })

    // Test Finder's pasteboard format without reading or writing the real clipboard.
    func reference(_ url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        precondition(item.setString(url.absoluteString, forType: .fileURL))
        return item
    }
    let text = NSPasteboardItem()
    text.setString(file.path, forType: .string)
    let folder = file.deletingLastPathComponent()
    shelf.paste([text, reference(file), reference(folder), reference(file)])
    precondition(shelf.files == [file, folder] && shelf.message == nil)
    shelf.paste([text])
    precondition(shelf.files == [file, folder] && shelf.message != nil)
    shelf.paste([reference(URL(string: "file://elsewhere/not-local")!)])
    precondition(shelf.files == [file, folder] && shelf.message != nil)
    shelf.paste((0...FileShelf.capacity).map { reference(file.appendingPathExtension(String($0))) })
    precondition(shelf.files.count == FileShelf.capacity && shelf.message != nil)
    shelf.clear()
    shelf.add([file, file, URL(string: "https://example.com/remote")!, URL(string: "file://example.com/path")!])
    precondition(shelf.files == [file] && shelf.message != nil)
    shelf.remove(file)
    precondition(shelf.files.isEmpty && FileManager.default.fileExists(atPath: file.path))
    let other = file.appendingPathExtension("two")
    let items = [file, other].map { NSItemProvider(object: $0 as NSURL) }
    precondition(shelf.receive(items))
    let deadline = ContinuousClock.now + .seconds(3)
    while shelf.files.isEmpty && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(shelf.files == [file, other])
    shelf.add((0...FileShelf.capacity).map { file.appendingPathExtension(String($0)) })
    precondition(shelf.files.count == FileShelf.capacity && shelf.message != nil)
    shelf.clear()
    precondition(shelf.receive(items))
    shelf.clear()
    try await Task.sleep(for: .milliseconds(100))
    precondition(shelf.files.isEmpty && FileManager.default.fileExists(atPath: file.path))
    print("Shelf key routing, name and date sorting, Finder references, drops, limits and clearing passed.")
}
