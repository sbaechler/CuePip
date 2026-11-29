import AppKit
import SwiftUI

/// Adaptive foregrounds stay independent of the glass beneath them.
enum LingoVaultTheme {
    static let panelFill = Color(nsColor: .controlBackgroundColor)
    static let panelStroke = Color(nsColor: .separatorColor)
    static let mutedFill = Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.3)
    static let textPrimary = Color.primary
    static let textSecondary = Color.secondary
    static let textMuted = Color.secondary.opacity(0.78)
    static let accentGreen = Color(nsColor: .systemGreen)
    static let accentRed = Color(nsColor: .systemRed)
    static let accentOrange = Color(nsColor: .systemOrange)
}

/// Ink reverses between appearances, so a selected control always carries the
/// strongest contrast. Translucent chrome surrounds a steadier reading surface.
enum VaultPaper {
    @MainActor static var canvas: Color { Folio.editionColor((0xf1f2f1, 0x1c2126), (0xf6f1eb, 0x211b20)) }
    @MainActor static var sheet: Color { Folio.editionColor((0xfafaf6, 0x292f34), (0xfffaf4, 0x30262d)) }
    @MainActor static var ink: Color { Folio.editionColor((0x2b3843, 0xe9eff1), (0x442c3a, 0xf8e9ed)) }
    @MainActor static var onInk: Color { Folio.editionColor((0xf5f7f6, 0x202a31), (0xfcf4ef, 0x321f2a)) }
    @MainActor static var rule: Color { Folio.editionColor((0xced5d9, 0x49545d), (0xddcfd3, 0x594750)) }
}

private struct StudySheetStyle: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(VaultPaper.sheet, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? Color.primary : VaultPaper.rule,
                                   lineWidth: contrast == .increased ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func vaultStudySheet() -> some View { modifier(StudySheetStyle()) }
}

/// The type scale from DESIGN.md § Typography, in one place so the five tabs cannot
/// drift apart. Fixed sizes rather than semantic styles because the spec pins exact
/// points, and rounded design variants are explicitly disallowed.
enum LingoVaultType {
    static let pageTitle = Font.system(size: 24, weight: .semibold)
    static let sectionTitle = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let bodyEmphasized = Font.system(size: 13, weight: .medium)
    static let metadata = Font.system(size: 12)
    static let caption = Font.system(size: 11)
}

/// Spacing scale from DESIGN.md § Layout: 4, 8, 12, 16, 24, 32.
enum LingoVaultSpacing {
    static let pageInset: CGFloat = 24
    static let compactInset: CGFloat = 16
}

struct VaultPageBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VaultPaper.canvas
            .opacity(reduceTransparency || contrast == .increased ? 1 : (colorScheme == .dark ? 0.94 : 0.90))
            .ignoresSafeArea()
    }
}

/// One behind-window blur per window. Content surfaces sample this backdrop instead
/// of stacking independently blurred wallpaper layers.
struct VaultWindowBackdrop: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    final class BackdropView: NSVisualEffectView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.isOpaque = false
            window?.backgroundColor = .clear
            window?.titlebarAppearsTransparent = true
        }
    }

    func makeNSView(context: Context) -> BackdropView {
        let view = BackdropView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: BackdropView, context: Context) {
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        view.state = reduceTransparency ? .inactive : .followsWindowActiveState
    }
}

private struct VaultGlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var cornerRadius: CGFloat
    var tint: Color?
    var elevated: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        surface(content)
            .shadow(
                color: Color(nsColor: .shadowColor).opacity(elevated && !reduceTransparency ? 0.12 : 0),
                radius: 16, x: 0, y: 6
            )
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(tint?.opacity(0.08)), in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .background((tint ?? .clear).opacity(0.08), in: shape)
                .overlay {
                    shape.strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5
                    )
                }
                .overlay(alignment: .top) {
                    shape.strokeBorder(
                        Color(nsColor: .highlightColor).opacity(colorScheme == .dark ? 0.14 : 0.65),
                        lineWidth: 0.5
                    )
                }
        }
    }
}

extension View {
    func vaultGlassSurface(
        cornerRadius: CGFloat = 8,
        tint: Color? = nil,
        elevated: Bool = false
    ) -> some View {
        modifier(VaultGlassSurface(cornerRadius: cornerRadius, tint: tint, elevated: elevated))
    }
}

/// Let the platform retain keyboard focus, pressed, disabled and Reduce Motion behavior.
struct VaultGlassButtonStyle: PrimitiveButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.controlActiveState) private var activeState
    var prominent = false

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency, contrast != .increased {
            if prominent {
                Button(configuration)
                    .foregroundStyle(activeState == .inactive ? Color.primary : VaultPaper.onInk)
                    .buttonStyle(.glassProminent)
                    .tint(VaultPaper.ink)
            } else {
                Button(configuration).buttonStyle(.glass)
            }
        } else if prominent {
            Button(configuration)
                .foregroundStyle(activeState == .inactive ? Color.primary : VaultPaper.onInk)
                .buttonStyle(.borderedProminent)
                .tint(VaultPaper.ink)
        } else {
            Button(configuration).buttonStyle(.bordered)
        }
    }
}

struct VaultSymbolTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

struct VaultSectionHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(LingoVaultType.sectionTitle)
                .foregroundStyle(LingoVaultTheme.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(LingoVaultTheme.textSecondary)
            }
        }
    }
}

/// A compact single-choice chip.
///
/// Selection is signalled by a checkmark, a heavier border and a heavier weight as well
/// as by colour — DESIGN.md § Do And Don't forbids relying on colour alone for
/// selection, which also covers Increase Contrast and grayscale displays.
struct VaultChoiceChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? VaultPaper.ink.opacity(0.18) : LingoVaultTheme.mutedFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? VaultPaper.ink : LingoVaultTheme.panelStroke,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .foregroundStyle(isSelected ? VaultPaper.ink : LingoVaultTheme.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? UI("已选择") : UI("未选择"))
    }
}
