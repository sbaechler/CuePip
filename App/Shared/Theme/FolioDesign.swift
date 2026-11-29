import AppKit
import SwiftUI

/// Inks and stocks, in sRGB. Only the printed cover retains its own paper/ink
/// pairing across appearances; reading surfaces follow the system.
enum InkEdition: String, CaseIterable {
    case slate, plum
    var title: String { self == .slate ? UI("墨蓝") : UI("梅红") }
}
@MainActor @Observable final class InkDesk {
    static let shared = InkDesk()
    var edition = InkEdition(rawValue: UserDefaults.standard.string(forKey: "appearance.ink") ?? "") ?? .slate
}
enum Folio {
    @MainActor static func editionColor(_ slate: (UInt32,UInt32), _ plum: (UInt32,UInt32)) -> Color {
        let pair = InkDesk.shared.edition == .slate ? slate : plum
        return swatch(pair.0, pair.1)
    }
    static func swatch(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    @MainActor static var accent: Color { Folio.editionColor((0x275278, 0xa9cdef), (0x81415f, 0xf4b3cc)) }
    @MainActor static var wash: Color { Folio.editionColor((0xdfebf4, 0x293e50), (0xf1e2e7, 0x462f3b)) }
    @MainActor static var cover: Color { Folio.editionColor((0x2c4357, 0x273a4a), (0x543044, 0x502d42)) }
    @MainActor static var letter: Color { Folio.editionColor((0xfaf6ea, 0xfaf6ea), (0xfef2df, 0xfef2df)) }
    @MainActor static var rose: Color { Folio.editionColor((0xbacdd8, 0xbacdd8), (0xebc2c4, 0xebc2c4)) }
    @MainActor static var coverInk: Color { Folio.editionColor((0x233647, 0x233647), (0x472436, 0x472436)) }
    static let motion = Animation.timingCurve(0.22, 0.76, 0.24, 1, duration: 0.20)
    enum NavigationChange { case rail, page }
    @MainActor static func navigationAnimation(_ change: NavigationChange, reduced: Bool) -> Animation? {
        guard !reduced, NSApp.currentEvent?.type != .keyDown else { return nil }
        return .timingCurve(0.22, 0.8, 0.24, 1, duration: change == .rail ? 0.22 : 0.16)
    }
    static let smallCaps = Font.system(size: 11, weight: .medium, design: .monospaced)
}

/// An engraved bookplate. Drawn only on the study cover; no bitmap, timer or noise pass.
struct FolioEngraving: View {
    // Unit-space geometry never changes; resize only transforms its coordinates.
    private static let lines: [Path] = (0..<27).map { i in
        var line = Path()
        let k = CGFloat(i) / 26
        for j in 0...168 {
            let a = CGFloat(j) * .pi / 84
            let radius = (0.33 + 0.69 * k) * (1 + 0.12 * cos(4 * a + k) + 0.06 * sin(3 * a - 2 * k))
            let point = CGPoint(x: 0.72 + cos(a - 0.24) * radius * 0.40, y: 0.50 + sin(a) * radius * 0.90)
            if j == 0 { line.move(to: point) } else { line.addLine(to: point) }
        }
        return line
    }

    var body: some View {
        Canvas { ctx, size in
            let scale = CGAffineTransform(scaleX: size.width, y: size.height)
            let ink = GraphicsContext.Shading.color(Folio.rose.opacity(0.25))
            for line in Self.lines {
                ctx.stroke(line.applying(scale), with: ink, lineWidth: 0.7)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct FolioMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Folio.cover)
            Canvas { context, size in
                let side = min(size.width, size.height)
                var path = Path()
                // Six leaves of an open book meet at the binding.
                for i in 0..<6 {
                    let t = CGFloat(i) / 5
                    path.move(to: CGPoint(x: side * 0.25, y: side * 0.74))
                    path.addQuadCurve(to: CGPoint(x: side * (0.30 + 0.46 * t), y: side * (0.21 + t * t * 0.44)),
                                      control: CGPoint(x: side * (0.23 + t * 0.24), y: side * (0.50 + t * 0.09)))
                }
                context.stroke(path, with: .color(Folio.letter), style: StrokeStyle(lineWidth: side * 0.036, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

struct FolioHeading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(detail)
                .font(Folio.smallCaps)
                .foregroundStyle(Folio.accent)
            Text(title)
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(VaultPaper.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A compact line in a ledger. Baselines line up even when the value is a ratio.
struct FolioLedgerLine: View {
    let title: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 17, weight: .medium, design: .serif))
                .monospacedDigit().foregroundStyle(VaultPaper.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

struct FolioPaperStack: View {
    let word: String?
    let label: String
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            sheet(Folio.rose).rotationEffect(.degrees(-11)).offset(x: -8, y: 3)
            sheet(Color(red: 0.88, green: 0.79, blue: 0.74))
                .rotationEffect(.degrees(-3)).offset(x: 2, y: -2)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(label).font(Folio.smallCaps)
                    Spacer()
                    Image(systemName: "bookmark").font(.system(size: 12))
                }
                Rectangle().fill(Folio.coverInk.opacity(0.30)).frame(height: 1)
                Spacer(minLength: 0)
                if let word {
                    Text(word)
                        .font(.system(size: 27, weight: .medium, design: .serif).italic())
                        .lineLimit(2).minimumScaleFactor(0.65)
                } else {
                    Image(systemName: "pencil.line").font(.system(size: 25, weight: .light))
                }
                Spacer(minLength: 0)
                HStack {
                    Rectangle().fill(Folio.coverInk.opacity(0.28)).frame(width: 34, height: 1)
                    Spacer()
                    Text("CP").font(Folio.smallCaps)
                }
            }
            .foregroundStyle(Folio.coverInk)
            .padding(15)
            .background { sheet(Folio.letter) }
            .rotationEffect(.degrees(active && !reduceMotion ? 2 : 7))
            .offset(x: 8, y: active && !reduceMotion ? -5 : 0)
        }
        .frame(width: 180, height: 123)
        .animation(reduceMotion ? nil : Folio.motion, value: active)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(word.map { "\(label)：\($0)" } ?? label)
    }

    private func sheet(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(color)
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Folio.coverInk.opacity(0.18)) }
    }
}

/// Appears only once a round has actually been written, never on button press.
struct FolioSeal: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        ZStack {
            Circle().fill(Folio.wash)
            Circle().strokeBorder(Folio.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3])).padding(5)
            Path { p in
                p.move(to: CGPoint(x: 20, y: 32))
                p.addLine(to: CGPoint(x: 28, y: 40))
                p.addLine(to: CGPoint(x: 44, y: 23))
            }
            .trim(from: 0, to: reduceMotion || drawn ? 1 : 0)
            .stroke(Folio.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 64, height: 64)
        .onAppear { withAnimation(reduceMotion ? nil : Folio.motion) { drawn = true } }
        .accessibilityHidden(true)
    }
}
