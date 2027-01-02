import CoreGraphics
import Foundation

public enum ScrollDirection: String, Codable, Sendable {
    case vertical
    case horizontal
}

public struct StitchUpdateResult: Sendable {
    public let didAdvance: Bool
    public let deltaPixels: Int
    public let totalWidth: Int
    public let totalHeight: Int
    public let frameCount: Int
    public let consecutiveStationaryFrames: Int
}

/// Real vertical AND horizontal scrolling screenshot stitcher.
/// Matches consecutive overlapping frames using inner-band SAD correlation so sticky headers,
/// footers, or sidebars do not confuse displacement estimation.
/// Memory-lean design: retains ONLY the initial frame plus cropped newly-revealed delta strips
/// (saving 80-90% RAM on long pages instead of keeping every full viewport bitmap).
public final class ScrollingStitcher {
    public struct StoredStrip {
        public let cumulativeOffset: Int
        public let image: CGImage
    }

    public let direction: ScrollDirection
    public private(set) var firstFrame: CGImage?
    public private(set) var deltaStrips: [StoredStrip] = []
    public private(set) var cumulativeOffsets: [Int] = []
    public private(set) var consecutiveStationaryFrames: Int = 0

    public var frameCount: Int { (firstFrame == nil ? 0 : 1) + deltaStrips.count }

    /// Total pixel height (vertical) or width (horizontal) currently held across stored strips.
    public var totalStoredStripPixels: Int {
        guard let first = firstFrame else { return 0 }
        switch direction {
        case .vertical:
            return first.height + deltaStrips.reduce(0) { $0 + $1.image.height }
        case .horizontal:
            return first.width + deltaStrips.reduce(0) { $0 + $1.image.width }
        }
    }

    private var previousLuma: [UInt8] = []
    private var previousWidth: Int = 0
    private var previousHeight: Int = 0

    public init(direction: ScrollDirection = .vertical) {
        self.direction = direction
    }

    public func reset() {
        firstFrame = nil
        deltaStrips.removeAll(keepingCapacity: false)
        cumulativeOffsets.removeAll(keepingCapacity: false)
        consecutiveStationaryFrames = 0
        previousLuma.removeAll(keepingCapacity: false)
        previousWidth = 0
        previousHeight = 0
    }

    /// Appends a newly captured viewport frame and computes exact pixel scroll displacement relative to the previous frame.
    @discardableResult
    public func append(frame: CGImage) -> StitchUpdateResult {
        autoreleasepool {
            let luma = extractLuma(from: frame)
            guard !luma.isEmpty else {
                return StitchUpdateResult(
                    didAdvance: false,
                    deltaPixels: 0,
                    totalWidth: currentStitchedWidth,
                    totalHeight: currentStitchedHeight,
                    frameCount: frameCount,
                    consecutiveStationaryFrames: consecutiveStationaryFrames
                )
            }

            if firstFrame == nil {
                firstFrame = frame
                cumulativeOffsets.append(0)
                previousLuma = luma
                previousWidth = frame.width
                previousHeight = frame.height
                consecutiveStationaryFrames = 0
                return StitchUpdateResult(
                    didAdvance: true,
                    deltaPixels: 0,
                    totalWidth: frame.width,
                    totalHeight: frame.height,
                    frameCount: 1,
                    consecutiveStationaryFrames: 0
                )
            }

            guard frame.width == previousWidth && frame.height == previousHeight else {
                consecutiveStationaryFrames += 1
                return StitchUpdateResult(
                    didAdvance: false,
                    deltaPixels: 0,
                    totalWidth: currentStitchedWidth,
                    totalHeight: currentStitchedHeight,
                    frameCount: frameCount,
                    consecutiveStationaryFrames: consecutiveStationaryFrames
                )
            }

            let delta: Int
            switch direction {
            case .vertical:
                delta = estimateVerticalDisplacement(prev: previousLuma, curr: luma, width: frame.width, height: frame.height)
            case .horizontal:
                delta = estimateHorizontalDisplacement(prev: previousLuma, curr: luma, width: frame.width, height: frame.height)
            }

            if delta <= 2 {
                consecutiveStationaryFrames += 1
                return StitchUpdateResult(
                    didAdvance: false,
                    deltaPixels: 0,
                    totalWidth: currentStitchedWidth,
                    totalHeight: currentStitchedHeight,
                    frameCount: frameCount,
                    consecutiveStationaryFrames: consecutiveStationaryFrames
                )
            }

            // Crop and retain ONLY the newly revealed delta strip (never keep full overlapping viewport frame!)
            let stripRect: CGRect
            switch direction {
            case .vertical:
                let stripH = min(delta, frame.height)
                stripRect = CGRect(x: 0, y: frame.height - stripH, width: frame.width, height: stripH)
            case .horizontal:
                let stripW = min(delta, frame.width)
                stripRect = CGRect(x: frame.width - stripW, y: 0, width: stripW, height: frame.height)
            }

            guard let croppedStrip = frame.cropping(to: stripRect) else {
                consecutiveStationaryFrames += 1
                return StitchUpdateResult(
                    didAdvance: false,
                    deltaPixels: 0,
                    totalWidth: currentStitchedWidth,
                    totalHeight: currentStitchedHeight,
                    frameCount: frameCount,
                    consecutiveStationaryFrames: consecutiveStationaryFrames
                )
            }

            let nextOffset = (cumulativeOffsets.last ?? 0) + delta
            deltaStrips.append(StoredStrip(cumulativeOffset: nextOffset, image: croppedStrip))
            cumulativeOffsets.append(nextOffset)
            previousLuma = luma
            consecutiveStationaryFrames = 0

            return StitchUpdateResult(
                didAdvance: true,
                deltaPixels: delta,
                totalWidth: currentStitchedWidth,
                totalHeight: currentStitchedHeight,
                frameCount: frameCount,
                consecutiveStationaryFrames: 0
            )
        }
    }

    public var currentStitchedWidth: Int {
        guard let first = firstFrame else { return 0 }
        switch direction {
        case .vertical: return first.width
        case .horizontal: return first.width + (cumulativeOffsets.last ?? 0)
        }
    }

    public var currentStitchedHeight: Int {
        guard let first = firstFrame else { return 0 }
        switch direction {
        case .vertical: return first.height + (cumulativeOffsets.last ?? 0)
        case .horizontal: return first.height
        }
    }

    /// Renders all stitched strips into a single seamless full-resolution CGImage.
    public func makeStitchedImage() -> CGImage? {
        autoreleasepool {
            guard let first = firstFrame else { return nil }
            if deltaStrips.isEmpty { return first }

            let totalW = currentStitchedWidth
            let totalH = currentStitchedHeight
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

            guard let ctx = CGContext(
                data: nil,
                width: totalW,
                height: totalH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }

            switch direction {
            case .vertical:
                let frameH = first.height
                ctx.draw(first, in: CGRect(x: 0, y: totalH - frameH, width: totalW, height: frameH))
                for entry in deltaStrips {
                    let stripH = entry.image.height
                    let destTopY = frameH + entry.cumulativeOffset - stripH
                    let destCGY = totalH - (destTopY + stripH)
                    ctx.draw(entry.image, in: CGRect(x: 0, y: destCGY, width: totalW, height: stripH))
                }

            case .horizontal:
                let frameW = first.width
                ctx.draw(first, in: CGRect(x: 0, y: 0, width: frameW, height: totalH))
                for entry in deltaStrips {
                    let stripW = entry.image.width
                    let destX = frameW + entry.cumulativeOffset - stripW
                    ctx.draw(entry.image, in: CGRect(x: destX, y: 0, width: stripW, height: totalH))
                }
            }

            return ctx.makeImage()
        }
    }

    // MARK: - Overlap Correlation Matching

    /// Finds vertical downward scroll displacement `dy > 0` where `curr[y]` aligns with `prev[y + dy]`.
    /// Focuses on the middle content band (`[20% .. 80%]` vertically) to tolerate sticky headers & footers!
    private func estimateVerticalDisplacement(prev: [UInt8], curr: [UInt8], width: Int, height: Int) -> Int {
        guard width >= 8, height >= 24 else { return 0 }

        // Check if frames are virtually identical first (stationary)
        let xStart = max(0, width / 10)
        let xEnd = min(width, width - width / 10)
        let xStep = max(1, (xEnd - xStart) / 64)

        let bandTop = Int(Double(height) * 0.22)
        let bandBottom = Int(Double(height) * 0.80)
        let maxShift = max(4, min(height - bandTop - 16, Int(Double(height) * 0.72)))

        // Measure zero-shift difference over inner band
        let zeroSAD = computeVerticalSAD(
            prev: prev,
            curr: curr,
            width: width,
            xStart: xStart,
            xEnd: xEnd,
            xStep: xStep,
            currYStart: bandTop,
            currYEnd: bandBottom,
            shift: 0,
            yStep: 2
        )
        if zeroSAD < 1.2 {
            return 0
        }

        // Coarse search (step 3) across candidate shifts
        var bestCoarseShift = 0
        var bestCoarseScore = zeroSAD

        var shift = 3
        while shift <= maxShift {
            let overlapEnd = min(bandBottom, height - shift - 2)
            let overlapRows = overlapEnd - bandTop
            if overlapRows < 12 { break }

            let score = computeVerticalSAD(
                prev: prev,
                curr: curr,
                width: width,
                xStart: xStart,
                xEnd: xEnd,
                xStep: xStep,
                currYStart: bandTop,
                currYEnd: overlapEnd,
                shift: shift,
                yStep: 2
            )
            if score < bestCoarseScore {
                bestCoarseScore = score
                bestCoarseShift = shift
            }
            shift += 3
        }

        guard bestCoarseShift > 0 else { return 0 }

        // Fine pixel-accurate refinement around bestCoarseShift
        var bestShift = bestCoarseShift
        var bestScore = Double.greatestFiniteMagnitude
        let lo = max(1, bestCoarseShift - 4)
        let hi = min(maxShift, bestCoarseShift + 4)

        for cand in lo...hi {
            let overlapEnd = min(bandBottom, height - cand - 2)
            if overlapEnd - bandTop < 12 { continue }
            let score = computeVerticalSAD(
                prev: prev,
                curr: curr,
                width: width,
                xStart: xStart,
                xEnd: xEnd,
                xStep: max(1, xStep / 2),
                currYStart: bandTop,
                currYEnd: overlapEnd,
                shift: cand,
                yStep: 1
            )
            if score < bestScore {
                bestScore = score
                bestShift = cand
            }
        }

        // Require clear improvement over zero shift or strong low-error match
        if bestScore < 18.0 && bestScore < zeroSAD * 0.65 {
            return bestShift
        }
        return 0
    }

    private func computeVerticalSAD(
        prev: [UInt8],
        curr: [UInt8],
        width: Int,
        xStart: Int,
        xEnd: Int,
        xStep: Int,
        currYStart: Int,
        currYEnd: Int,
        shift: Int,
        yStep: Int
    ) -> Double {
        var sum = 0
        var count = 0
        var y = currYStart
        while y < currYEnd {
            let prevRowOffset = (y + shift) * width
            let currRowOffset = y * width
            var x = xStart
            while x < xEnd {
                sum += abs(Int(prev[prevRowOffset + x]) - Int(curr[currRowOffset + x]))
                count += 1
                x += xStep
            }
            y += yStep
        }
        return count > 0 ? Double(sum) / Double(count) : Double.greatestFiniteMagnitude
    }

    /// Finds horizontal rightward scroll displacement `dx > 0` where `curr[x]` aligns with `prev[x + dx]`.
    private func estimateHorizontalDisplacement(prev: [UInt8], curr: [UInt8], width: Int, height: Int) -> Int {
        guard width >= 24, height >= 8 else { return 0 }

        let yStart = max(0, height / 10)
        let yEnd = min(height, height - height / 10)
        let yStep = max(1, (yEnd - yStart) / 64)

        let bandLeft = Int(Double(width) * 0.22)
        let bandRight = Int(Double(width) * 0.80)
        let maxShift = max(4, min(width - bandLeft - 16, Int(Double(width) * 0.72)))

        let zeroSAD = computeHorizontalSAD(
            prev: prev,
            curr: curr,
            width: width,
            yStart: yStart,
            yEnd: yEnd,
            yStep: yStep,
            currXStart: bandLeft,
            currXEnd: bandRight,
            shift: 0,
            xStep: 2
        )
        if zeroSAD < 1.2 {
            return 0
        }

        var bestCoarseShift = 0
        var bestCoarseScore = zeroSAD

        var shift = 3
        while shift <= maxShift {
            let overlapEnd = min(bandRight, width - shift - 2)
            if overlapEnd - bandLeft < 12 { break }

            let score = computeHorizontalSAD(
                prev: prev,
                curr: curr,
                width: width,
                yStart: yStart,
                yEnd: yEnd,
                yStep: yStep,
                currXStart: bandLeft,
                currXEnd: overlapEnd,
                shift: shift,
                xStep: 2
            )
            if score < bestCoarseScore {
                bestCoarseScore = score
                bestCoarseShift = shift
            }
            shift += 3
        }

        guard bestCoarseShift > 0 else { return 0 }

        var bestShift = bestCoarseShift
        var bestScore = Double.greatestFiniteMagnitude
        let lo = max(1, bestCoarseShift - 4)
        let hi = min(maxShift, bestCoarseShift + 4)

        for cand in lo...hi {
            let overlapEnd = min(bandRight, width - cand - 2)
            if overlapEnd - bandLeft < 12 { continue }
            let score = computeHorizontalSAD(
                prev: prev,
                curr: curr,
                width: width,
                yStart: yStart,
                yEnd: yEnd,
                yStep: max(1, yStep / 2),
                currXStart: bandLeft,
                currXEnd: overlapEnd,
                shift: cand,
                xStep: 1
            )
            if score < bestScore {
                bestScore = score
                bestShift = cand
            }
        }

        if bestScore < 18.0 && bestScore < zeroSAD * 0.65 {
            return bestShift
        }
        return 0
    }

    private func computeHorizontalSAD(
        prev: [UInt8],
        curr: [UInt8],
        width: Int,
        yStart: Int,
        yEnd: Int,
        yStep: Int,
        currXStart: Int,
        currXEnd: Int,
        shift: Int,
        xStep: Int
    ) -> Double {
        var sum = 0
        var count = 0
        var y = yStart
        while y < yEnd {
            let rowOffset = y * width
            var x = currXStart
            while x < currXEnd {
                sum += abs(Int(prev[rowOffset + x + shift]) - Int(curr[rowOffset + x]))
                count += 1
                x += xStep
            }
            y += yStep
        }
        return count > 0 ? Double(sum) / Double(count) : Double.greatestFiniteMagnitude
    }

    private func extractLuma(from image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: w * h)
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return []
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }
}
