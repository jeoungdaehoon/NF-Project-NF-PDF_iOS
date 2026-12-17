//
// PortalPDFShapeTextToolbar.swift
// NF
//
// Shape and text annotation toolbar panels.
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
    func optionHeader(_ title: String, icon: String, close: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(PDFToolColors.accent)
            Text(title).font(.system(size: 16, weight: .semibold))
            Spacer(minLength: 0)
            Button("닫기", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .foregroundStyle(PDFToolColors.soft).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .foregroundStyle(PDFToolColors.ink)
    }

    var pdfShapeOptionPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                optionHeader("도형 설정", icon: "square.on.circle") {
                    isShapeOptionPresented = false
                    isShapeAnnotationSelected = false
                }
                Canvas { context, size in
                    let width: CGFloat = selectedShapeType == .circle ? 40 : 94
                    let bounds = CGRect(x: (size.width - width) / 2, y: (size.height - 40) / 2, width: width, height: 40)
                    let path = Path(PortalPDFShapePath.make(selectedShapeType, in: bounds, yAxisPointsDown: true).cgPath)
                    context.fill(path, with: .color(selectedShapeFillColor))
                    context.stroke(path, with: .color(selectedShapeLineColor), lineWidth: 2)
                }
                    .frame(height: 82)
                    .pdfPreviewSurface()
                    .accessibilityHidden(true)
                HStack {
                    Text("도형 종류").font(.system(size: 14, weight: .medium))
                    Spacer()
                    Text(selectedShapeType.title).font(.system(size: 13)).foregroundStyle(PDFToolColors.accent)
                }.frame(minHeight: 38)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
                    ForEach(PortalPDFShapeType.allCases) { shape in
                        Button {
                            selectedShapeType = shape
                            pendingShapeAnnotation = PortalPDFPendingShape(shapeType: shape)
                        } label: {
                            Image(systemName: shape.systemImageName)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(shape == selectedShapeType ? PDFToolColors.accent : PDFToolColors.soft)
                                .background(shape == selectedShapeType ? PDFToolColors.selected : PDFToolColors.field, in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(shape == selectedShapeType ? PDFToolColors.accent : .clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(shape.title)
                        .accessibilityAddTraits(shape == selectedShapeType ? [.isSelected] : [])
                    }
                }
                PDFToolColors.edge.frame(height: 1).padding(.vertical, 3)
                HStack(spacing: 8) {
                    PDFColorButton(title: "선", color: $selectedShapeLineColor)
                    PDFColorButton(title: "배경", color: $selectedShapeFillColor)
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
    }

    /// 텍스트 박스의 배경·테두리 컬러와 명시적 추가 기능을 제공하는 상세 패널입니다.
    var pdfTextOptionPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                optionHeader("텍스트 설정", icon: "textbox") { isTextOptionPresented = false }
                Text("텍스트 박스")
                    .font(.body.weight(.medium))
                    .foregroundStyle(selectedTextColor)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(selectedTextFillColor, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selectedTextBorderColor, lineWidth: 1))
                    .padding(6).pdfPreviewSurface()
                    .accessibilityHidden(true)
                HStack(spacing: 8) {
                    PDFColorButton(title: "문자", color: $selectedTextColor)
                    PDFColorButton(title: "배경", color: $selectedTextFillColor)
                }
                PDFColorButton(title: "테두리", color: $selectedTextBorderColor)
                addTextAnnotationButton
            }
            .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(PDFToolColors.ink)
        .tint(PDFToolColors.accent)
        .frame(width: markupOptionPanelWidth, height: markupOptionPanelHeightForOrientation)
        .padding(.horizontal, 5)
        .background(pdfEditorPanelBackground(cornerRadius: 16))
    }

    /// 현재 보이는 PDF 페이지 중앙에 텍스트 박스 주석을 추가하도록 요청합니다.
    var addTextAnnotationButton: some View {
        Button {
            pendingTextAnnotation = PortalPDFPendingText(
                occludedViewRect: currentMarkupToolbarFrame
            )
            isTextOptionPresented = false
        } label: {
            Label("텍스트 박스 추가", systemImage: "plus.rectangle.on.rectangle")
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(PDFToolColors.accent)
                .background(PDFToolColors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("텍스트 박스 주석 추가")
    }

}

private struct PDFColorButton: View {
    let title: String
    @Binding var color: Color
    @State private var expanded = false

    var body: some View {
        Button { expanded = true } label: { PDFToolColorLabel(title: title, color: color) }
            .buttonStyle(.plain)
            .accessibilityLabel(title + " 색상 편집")
            .popover(isPresented: $expanded) {
                VStack(spacing: 14) {
                    ColorPicker(title + " 색상", selection: $color, supportsOpacity: true)
                    Button("완료") { expanded = false }.frame(maxWidth: .infinity, minHeight: 44)
                        .background(PDFToolColors.selected, in: RoundedRectangle(cornerRadius: 7))
                }
                .padding(16).frame(width: 260).tint(PDFToolColors.accent)
                .foregroundStyle(PDFToolColors.ink).presentationBackground(PDFToolColors.panel)
                .presentationCompactAdaptation(.popover)
            }
    }
}
