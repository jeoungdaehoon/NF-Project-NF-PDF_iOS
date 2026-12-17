//
// PortalPDFEraserToolbar.swift
// NF
//
// Eraser toolbar panel and eraser-specific controls.
//

import ImageIO
import CoreText
import PDFKit
import Photos
import PhotosUI
import QuickLook
import SwiftUI
import UIKit

extension PortalPDFPreviewView {
    var pdfEraserOptionPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                optionHeader("지우개 설정", icon: "eraser") { isEraserOptionPresented = false }
                Divider()
                ZStack {
                    Capsule().fill(PDFToolColors.accent).frame(height: 6).padding(.horizontal, 14)
                    Circle()
                        .fill(PDFToolColors.preview)
                        .frame(width: eraserSize, height: eraserSize)
                        .overlay(Circle().strokeBorder(PDFToolColors.accent, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }
                .frame(height: 82).pdfPreviewSurface()
                .accessibilityHidden(true)
                HStack(spacing: 8) {
                    Text("크기").font(.caption)
                    Slider(value: $eraserSizeRaw, in: 12...64, step: 1)
                        .accessibilityLabel("지우개 크기")
                    Text("\(Int(eraserSize.rounded())) pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(PDFToolColors.soft)
                        .fixedSize()
                }
                HStack(spacing: 5) {
                    ForEach([12, 24, 40, 64], id: \.self) { size in
                        Button {
                            eraserSizeRaw = Double(size)
                        } label: {
                            Text("\(size)").font(.callout.monospacedDigit())
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background((Int(eraserSize) == size ? PDFToolColors.accent : PDFToolColors.soft).opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(Int(eraserSize) == size ? [.isSelected] : [])
                    }
                }
            }
            .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(PDFToolColors.ink)
        .tint(PDFToolColors.accent)
        .frame(width: markupOptionPanelWidth, height: markupOptionPanelHeightForOrientation)
        .padding(.horizontal, 5)
        .background(pdfEditorPanelBackground(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }
}
