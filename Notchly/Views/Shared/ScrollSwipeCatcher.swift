//
//  ScrollSwipeCatcher.swift
//  Notchly
//
//  Created by n0xbyte on 24.03.2026.
//

import SwiftUI
import AppKit

struct ScrollSwipeCatcher: NSViewRepresentable {
    var singleSwipe = false
    var onScroll: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollTrackingView {
        let view = ScrollTrackingView()
        view.singleSwipe = singleSwipe
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollTrackingView, context: Context) {
        nsView.singleSwipe = singleSwipe
        nsView.onScroll = onScroll
    }
}

final class ScrollTrackingView: NSView {
    var onScroll: ((CGFloat, CGFloat) -> Void)?

    var singleSwipe = false
    private var swipe = TrackSwipe()
    private var scrollMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        removeMonitor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        removeMonitor()

        guard window != nil else { return }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            guard let window = self.window else { return event }
            guard !self.isHidden, self.alphaValue > 0 else { return event }

            let pointInWindow = window.mouseLocationOutsideOfEventStream
            let pointInView = self.convert(pointInWindow, from: nil)

            guard self.bounds.contains(pointInView) else { return event }

            if self.singleSwipe && !self.swipe.accepts(
                dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                phase: event.phase, momentum: event.momentumPhase, timestamp: event.timestamp
            ) { return event }
            self.onScroll?(event.scrollingDeltaX, event.scrollingDeltaY)
            return event
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func removeMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
    }
}
