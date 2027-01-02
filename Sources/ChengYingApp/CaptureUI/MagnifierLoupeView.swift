import AppKit
import ChengYingCore
import CoreGraphics
import SwiftUI

/// Pixel-level precision magnifier loupe displayed beside the cursor during capture,
/// showing zoomed pixels, a crisp pixel grid, center reticle, coordinates, and live #HEX / RGB color readout.
struct MagnifierLoupeView: View {
    let backdropImage: CGImage?
    let cursorPointInScreen: CGPoint // top-left local screen points
    let screenSize: CGSize
    let scaleFactor: CGFloat
    var showRGBFormat: Bool = false

    private let loupeSize: CGFloat = 124
    private let sampleRadiusPixels = 7 // 15x15 pixel grid

    /// Samples the exact center pixel color at top-left local screen coordinates.
    static func sampleColor(
        in backdropImage: CGImage?,
        at localPoint: CGPoint,
        scaleFactor: CGFloat
    ) -> CodableColor? {
        guard let backdropImage, backdropImage.width > 0, backdropImage.height > 0 else { return nil }
        let pxX = min(max(Int(round(localPoint.x * scaleFactor)), 0), backdropImage.width - 1)
        let pxY = min(max(Int(round(localPoint.y * scaleFactor)), 0), backdropImage.height - 1)
        let centerCrop = CGRect(x: pxX, y: pxY, width: 1, height: 1)
        var rgba = [UInt8](repeating: 0, count: 4)
        guard let onePx = backdropImage.cropping(to: centerCrop),
              let ctx = CGContext(
                data: &rgba,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.draw(onePx, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CodableColor(
            red: Double(rgba[0]) / 255.0,
            green: Double(rgba[1]) / 255.0,
            blue: Double(rgba[2]) / 255.0,
            alpha: 1.0
        )
    }

    static func formattedColor(_ color: CodableColor, rgb: Bool) -> String {
        if rgb {
            let r = Int(round(color.red * 255))
            let g = Int(round(color.green * 255))
            let b = Int(round(color.blue * 255))
            return "RGB(\(r),\(g),\(b))"
        }
        return color.hexString
    }

    var body: some View {
        let patch = extractPatchAndCenterColor()
        let colorLabel = Self.formattedColor(patch.color, rgb: showRGBFormat)

        VStack(spacing: 4) {
            ZStack {
                if let patchImage = patch.image {
                    Image(decorative: patchImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: loupeSize, height: loupeSize)
                } else {
                    Color.black.opacity(0.75)
                        .frame(width: loupeSize, height: loupeSize)
                }

                // Crisp pixel grid lines
                Canvas { context, size in
                    let cells = CGFloat(sampleRadiusPixels * 2 + 1)
                    let cellW = size.width / cells
                    let cellH = size.height / cells

                    var gridPath = Path()
                    for i in 1..<Int(cells) {
                        let x = CGFloat(i) * cellW
                        gridPath.move(to: CGPoint(x: x, y: 0))
                        gridPath.addLine(to: CGPoint(x: x, y: size.height))
                        let y = CGFloat(i) * cellH
                        gridPath.move(to: CGPoint(x: 0, y: y))
                        gridPath.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(gridPath, with: .color(.white.opacity(0.14)), lineWidth: 0.5)

                    // Center target pixel reticle
                    let mid = CGFloat(sampleRadiusPixels)
                    let centerRect = CGRect(x: mid * cellW, y: mid * cellH, width: cellW, height: cellH)
                    context.stroke(Path(centerRect), with: .color(Color(hex: "#007AFF")), lineWidth: 2)
                }
                .frame(width: loupeSize, height: loupeSize)
            }
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 2))
            .shadow(color: .black.opacity(0.42), radius: 10, y: 4)

            // Coordinates & Color badge
            HStack(spacing: 6) {
                Circle()
                    .fill(patch.color.swiftUIColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 0.7))
                Text(colorLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                Text("\(Int(cursorPointInScreen.x)),\(Int(cursorPointInScreen.y))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.72))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Color.black.opacity(0.78), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.5))

            // Compact shortcut hint
            Text("按 C 复制色值 · Shift 切换格式")
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(.white.opacity(0.78))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.62), in: Capsule())
        }
    }

    private func extractPatchAndCenterColor() -> (image: CGImage?, color: CodableColor) {
        guard let backdropImage else { return (nil, .accentBlue) }
        let pxX = Int(round(cursorPointInScreen.x * scaleFactor))
        let pxY = Int(round(cursorPointInScreen.y * scaleFactor))
        let side = sampleRadiusPixels * 2 + 1
        let cropX = min(max(pxX - sampleRadiusPixels, 0), max(0, backdropImage.width - side))
        let cropY = min(max(pxY - sampleRadiusPixels, 0), max(0, backdropImage.height - side))
        let cropRect = CGRect(x: cropX, y: cropY, width: min(side, backdropImage.width), height: min(side, backdropImage.height))

        let patch = backdropImage.cropping(to: cropRect)
        let color = Self.sampleColor(in: backdropImage, at: cursorPointInScreen, scaleFactor: scaleFactor) ?? .accentBlue
        return (patch, color)
    }
}
