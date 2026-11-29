// Regenerate the macOS asset with: swift Scripts/render_app_icon.swift
// Same six quadratic leaves as the sidebar's FolioMark, in its default Blue Ink edition.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appendingPathComponent("App/macOS/Assets.xcassets"), icons = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r/255, g/255, b/255, a])!
}
func render(_ size: Int, file: URL) throws {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size)/1024, y: -CGFloat(size)/1024)
    let cover = CGPath(roundedRect: .init(x: 99, y: 94, width: 826, height: 826), cornerWidth: 192, cornerHeight: 192, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .init(width: 0, height: -8), blur: 11, color: ink(18, 32, 43, 0.24))
    ctx.addPath(cover); ctx.setFillColor(ink(39, 58, 74)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(cover); ctx.clip()
    let light = CGGradient(colorsSpace: space, colors: [ink(57, 84, 106), ink(37, 57, 74)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(light, start: .init(x: 150, y: 110), end: .init(x: 790, y: 888), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    ctx.restoreGState()
    // Separate the leaves optically at the smallest Finder/Dock size.
    let leaves = size <= 16 ? 4 : 6
    ctx.translateBy(x: 38, y: 35); ctx.scaleBy(x: 940, y: 940)
    ctx.setLineWidth(size <= 32 ? 0.043 : 0.036); ctx.setLineCap(.round); ctx.setStrokeColor(ink(250, 246, 234))
    for i in 0..<leaves {
        let t = CGFloat(i) / CGFloat(leaves-1)
        ctx.move(to: .init(x: 0.25, y: 0.74))
        ctx.addQuadCurve(to: .init(x: 0.30 + 0.46*t, y: 0.21 + 0.44*t*t), control: .init(x: 0.23 + 0.24*t, y: 0.50 + 0.09*t))
    }
    ctx.strokePath()
    let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}
let info: [String: Any] = ["version": 1, "author": "xcode"]
var images = [[String:String]]()
for pt in [16,32,128,256,512] {
    for scale in [1,2] {
        let file = "Folio-\(pt)@\(scale)x.png"
        try render(pt * scale, file: icons.appendingPathComponent(file))
        images.append(["idiom":"mac","size":"\(pt)x\(pt)","scale":"\(scale)x","filename":file])
    }
}
for (url, object) in [(catalog, ["info": info] as [String:Any]), (icons, ["images": images, "info": info])] {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted,.sortedKeys]).write(to: url.appendingPathComponent("Contents.json"), options: .atomic)
}
