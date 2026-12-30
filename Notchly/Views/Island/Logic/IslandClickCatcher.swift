//
//  IslandClickCatcher.swift
//  Notchly
//
//  Created by n0xbyte on 03.04.2026.
//

import SwiftUI
import AppKit

struct IslandClickCatcher: NSViewRepresentable {
    let onClick: () -> Void

    func makeNSView(context: Context) -> ClickCatcherNSView {
        let view = ClickCatcherNSView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: ClickCatcherNSView, context: Context) {
        view.onClick = onClick
    }
}

final class ClickCatcherNSView: NSView {
    var onClick: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
