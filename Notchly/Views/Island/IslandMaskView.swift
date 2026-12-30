//
//  IslandMaskView.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

struct IslandMaskView: View, Animatable {
    var size: CGSize
    var cornerRadius: CGFloat
    let spacing: CGFloat
    let showsTopCornerCutouts: Bool

    // Keep both cutouts attached to the moving sides. SwiftUI handles height
    // with the top-aligned frame so the camera edge stays fixed.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(size.width, cornerRadius) }
        set {
            size.width = newValue.first
            cornerRadius = newValue.second
        }
    }

    init(
        size: CGSize,
        cornerRadius: CGFloat,
        spacing: CGFloat,
        showsTopCornerCutouts: Bool = true
    ) {
        self.size = size
        self.cornerRadius = cornerRadius
        self.spacing = spacing
        self.showsTopCornerCutouts = showsTopCornerCutouts
    }

    var body: some View {
        Rectangle()
            .foregroundStyle(.black)
            .frame(width: size.width, height: size.height)
            .clipShape(
                .rect(
                    bottomLeadingRadius: cornerRadius,
                    bottomTrailingRadius: cornerRadius
                )
            )
            .overlay {
                if showsTopCornerCutouts {
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: cornerRadius, height: cornerRadius)
                            .foregroundStyle(.black)

                        Rectangle()
                            .clipShape(.rect(topLeadingRadius: cornerRadius))
                            .foregroundStyle(.white)
                            .frame(width: cornerRadius + spacing, height: cornerRadius + spacing)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .offset(x: cornerRadius + spacing - 0.5, y: -0.5)
                }
            }
            .overlay {
                if showsTopCornerCutouts {
                    ZStack(alignment: .topTrailing) {
                        Rectangle()
                            .frame(width: cornerRadius, height: cornerRadius)
                            .foregroundStyle(.black)

                        Rectangle()
                            .clipShape(.rect(topTrailingRadius: cornerRadius))
                            .foregroundStyle(.white)
                            .frame(width: cornerRadius + spacing, height: cornerRadius + spacing)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(x: -cornerRadius - spacing + 0.5, y: -0.5)
                }
            }
    }
}
