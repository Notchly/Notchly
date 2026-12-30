//
//  MusicProgressView.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

struct MusicProgressView: View {
    let progress: CGFloat
    let waveformColor: Color
    let onPreviewSeek: (CGFloat) -> Void
    let onSeek: (CGFloat) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(waveformColor)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            onPreviewSeek(min(max(value.location.x / width, 0), 1))
                        }
                        .onEnded { value in
                            onSeek(min(max(value.location.x / width, 0), 1))
                        }
                )
        }
        .frame(height: 8)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { progress }, set: onSeek)) {
                Text("Playback position")
            }
        }
    }
}
