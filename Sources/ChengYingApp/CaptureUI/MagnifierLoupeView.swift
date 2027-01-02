import AppKit
import ChengYingCore
import CoreGraphics
import SwiftUI

/// Pixel-level precision magnifier loupe displayed beside the cursor during Capture Area / OCR / Scrolling,
/// showing zoomed pixels, a crisp pixel grid, center reticle, coordinates, and live #HEX color readout.
struct MagnifierLoupeView: View {
    let backdropImage: CGImage?
    let cursorPointInScreen: CGPoint // top-left local screen points
    let screenSize: CGSize
    let scaleFactor: CGFloat

    private let loupeSize: CGFloat = 124
    private let sampleRadiusPixels = 7 // 15x15 pixel grid

    var body: some View {
        let patch = extractPatchAndCenterColor()

        VStack(spacing: 5) {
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
                    context.stroke(Path(centerRect), with: .color(Color(hex: "#2563EB")), lineWidth: 2)
                }
                .frame(width: loupeSize, height: loupeSize)
            }
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 2))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)

            // Coordinates & Hex badge
            HStack(spacing: 6) {
                Circle()
                    .fill(patch.color.swiftUIColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 0.7))
                Text(patch.color.hexString)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                Text("\(Int(cursorPointInScreen.x)),\(Int(cursorPointInScreen.y))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.ultraThinMaterial.opacity(0.95))
            .background(Color.black.opacity(0.65))
            .clipShape(Capsule())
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

        guard let patch = backdropImage.cropping(to: cropRect) else {
            return (nil, .accentBlue)
        }

        // Sample center pixel color
        var rgba = [UInt8](repeating: 0, count: 4)
        let centerCrop = CGRect(x: min(max(pxX, 0), backdropImage.width - 1), y: min(max(pxY, 0), backdropImage.height - 1), width: 1, height: 1)
        if let onePx = backdropImage.cropping(to: centerCrop),
           let ctx = CGContext(
                data: &rgba,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            ctx.draw(onePx, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let color = CodableColor(
                red: Double(rgba[0]) / 255.0,
                green: Double(rgba[1]) / 255.0,
                blue: Double(rgba[2]) / 255.0,
                alpha: 1.0
            )
            return (patch, color)
        }

        return (patch, .accentBlue)
    }
}
