// Run from inspiration-next using swift tool/ios/BuildIcons.swift.
// Only updates PNG build assets listed in the iOS app icon catalog.
import CoreGraphics
import Foundation
import ImageIO

struct Catalog: Decodable {
    struct Slot: Decodable {
        var size: String
        var scale: String
        var filename: String
    }
    var images: [Slot]
}

let folder = URL(fileURLWithPath: "app/ios/Runner/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let data = try Data(contentsOf: folder.appendingPathComponent("Contents.json"))
let manifest = try JSONDecoder().decode(Catalog.self, from: data)
let original = URL(fileURLWithPath: "app/assets/icon.png")
guard let src = CGImageSourceCreateWithURL(original as CFURL, nil),
      let icon = CGImageSourceCreateImageAtIndex(src, 0, nil), icon.width == icon.height,
      let rgb = CGColorSpace(name: CGColorSpace.sRGB)
else { fatalError("Expected a square icon in app/assets/icon.png") }

var seen = Set<String>()
for item in manifest.images where seen.insert(item.filename).inserted {
    guard item.filename.hasPrefix("Icon-App-"), item.filename.hasSuffix(".png"),
          !item.filename.contains("/"), let size = item.size.split(separator: "x").first,
          let points = Double(size), let scale = Double(item.scale.dropLast())
    else { fatalError("Invalid icon catalog") }
    let side = Int(points * scale)
    guard let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                 bytesPerRow: side * 4, space: rgb,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fatalError("Cannot allocate bitmap") }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    // Match the warm white icon surface. The OS applies its own corner mask.
    bitmap.setFillColor(red: 250/255.0, green: 250/255.0, blue: 250/255.0, alpha: 1)
    bitmap.fill(bounds)
    bitmap.interpolationQuality = .high
    // The shared Mac artwork includes the Dock's transparent inset. On iOS
    // the 862 by 862 point white tile itself should fill the 1024 point
    // canvas. Drawing directly from the source avoids double resampling.
    let inset = bounds.width * 81 / 862
    bitmap.draw(icon, in: bounds.insetBy(dx: -inset, dy: -inset))
    let output = folder.appendingPathComponent(item.filename)
    guard let scaled = bitmap.makeImage(),
          let dest = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)
    else { fatalError("Cannot encode icon") }
    CGImageDestinationAddImage(dest, scaled, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write asset") }
}
print("Generated \(seen.count) opaque iOS icon files.")
