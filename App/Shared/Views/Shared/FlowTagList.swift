import SwiftUI

/// A wrapping row of tag chips.
///
/// Pass `onRemove` to make each chip a remove button; omit it for a read-only list.
/// The read-only form renders plain labels rather than disabled buttons so VoiceOver
/// does not announce controls the user cannot operate.
struct FlowTagList: View {
    let tags: [String]
    var onRemove: ((String) -> Void)?

    init(tags: [String], onRemove: ((String) -> Void)? = nil) {
        self.tags = tags
        self.onRemove = onRemove
    }

    var body: some View {
        TagFlowLayout(spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                if let onRemove {
                    Button {
                        onRemove(tag)
                    } label: {
                        TagChipLabel(tag: tag, showsRemoveAffordance: true)
                    }
                    .buttonStyle(.plain)
                    .help(UI("移除标签 \(tag)"))
                    .accessibilityLabel(UI("移除标签 \(tag)"))
                } else {
                    TagChipLabel(tag: tag, showsRemoveAffordance: false)
                        .help(tag)
                        .accessibilityLabel(UI("标签 \(tag)"))
                }
            }
        }
    }
}

private struct TagChipLabel: View {
    let tag: String
    let showsRemoveAffordance: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(tag)
                .font(.system(size: 12))
                .lineLimit(1)
            if showsRemoveAffordance {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.primary.opacity(0.15))
        )
    }
}

struct TagFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGSize {
        let width = proposal.width ?? .infinity
        var lineWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if lineWidth > 0, lineWidth + spacing + size.width > width {
                totalHeight += lineHeight + spacing
                lineWidth = size.width
                lineHeight = size.height
            } else {
                lineWidth += (lineWidth == 0 ? 0 : spacing) + size.width
                lineHeight = max(lineHeight, size.height)
            }
        }
        return CGSize(width: proposal.width ?? lineWidth, height: totalHeight + lineHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
