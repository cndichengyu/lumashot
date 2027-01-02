import CoreGraphics
import Foundation

public struct DisplayGeometry: Codable, Hashable, Sendable {
    public let displayID: UInt32
    /// AppKit global frame (origin at bottom-left of primary display, Y grows upward).
    public let appKitFrame: CGRect
    /// Backing scale factor (e.g. 2.0 on Retina, 1.0 on non-Retina).
    public let scaleFactor: CGFloat
    public let isPrimary: Bool

    public init(displayID: UInt32, appKitFrame: CGRect, scaleFactor: CGFloat, isPrimary: Bool) {
        self.displayID = displayID
        self.appKitFrame = appKitFrame
        self.scaleFactor = max(scaleFactor, 1.0)
        self.isPrimary = isPrimary
    }
}

/// Converts coordinates reliably across AppKit (bottom-left global), CoreGraphics / ScreenCaptureKit (top-left global),
/// display-local top-left points, and Retina pixel coordinates, including multi-monitor setups with negative origins.
public enum CoordinateConverter {
    /// Converts a global AppKit rect (bottom-left origin relative to primary display) into
    /// a global CoreGraphics/ScreenCaptureKit rect (top-left origin relative to primary display).
    public static func appKitToCG(rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let cgY = primaryDisplayHeight - rect.maxY
        return CGRect(x: rect.minX, y: cgY, width: rect.width, height: rect.height)
    }

    /// Converts a global CoreGraphics rect (top-left origin) into a global AppKit rect (bottom-left origin).
    public static func cgToAppKit(rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let appKitY = primaryDisplayHeight - rect.maxY
        return CGRect(x: rect.minX, y: appKitY, width: rect.width, height: rect.height)
    }

    /// Converts a global AppKit point into a global CoreGraphics point.
    public static func appKitToCG(point: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// Converts a global CoreGraphics point into a global AppKit point.
    public static func cgToAppKit(point: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// Computes a display's CoreGraphics global frame given the primary display height.
    public static func cgFrame(for display: DisplayGeometry, primaryDisplayHeight: CGFloat) -> CGRect {
        appKitToCG(rect: display.appKitFrame, primaryDisplayHeight: primaryDisplayHeight)
    }

    /// Converts a global AppKit rect into a display-local top-left rect suitable for `SCStreamConfiguration.sourceRect`.
    public static func appKitToDisplayLocalCG(
        rect: CGRect,
        display: DisplayGeometry,
        primaryDisplayHeight: CGFloat
    ) -> CGRect {
        let globalCG = appKitToCG(rect: rect, primaryDisplayHeight: primaryDisplayHeight)
        let displayCG = cgFrame(for: display, primaryDisplayHeight: primaryDisplayHeight)
        return CGRect(
            x: globalCG.minX - displayCG.minX,
            y: globalCG.minY - displayCG.minY,
            width: globalCG.width,
            height: globalCG.height
        )
    }

    /// Converts a display-local top-left point rect into pixel dimensions scaled by `scaleFactor`.
    public static func pixelSize(for pointRect: CGRect, scaleFactor: CGFloat) -> (width: Int, height: Int) {
        let scale = max(scaleFactor, 1.0)
        return (
            width: max(1, Int(round(pointRect.width * scale))),
            height: max(1, Int(round(pointRect.height * scale)))
        )
    }

    /// Finds the display containing the largest intersection with an AppKit rect (falling back to primary display).
    public static func bestDisplay(forAppKitRect rect: CGRect, displays: [DisplayGeometry]) -> DisplayGeometry? {
        guard !displays.isEmpty else { return nil }
        var best: DisplayGeometry?
        var bestArea: CGFloat = -1

        for display in displays {
            let intersection = display.appKitFrame.intersection(rect)
            let area = intersection.isNull ? 0 : (intersection.width * intersection.height)
            if area > bestArea {
                bestArea = area
                best = display
            }
        }
        if bestArea <= 0 {
            return displays.first(where: { $0.isPrimary }) ?? displays.first
        }
        return best
    }

    /// Clamps a rect inside bounds while preserving width/height when possible.
    public static func clamp(rect: CGRect, inside bounds: CGRect) -> CGRect {
        let clamped = rect.intersection(bounds)
        if clamped.isNull || clamped.isEmpty {
            return CGRect(
                x: min(max(rect.minX, bounds.minX), bounds.maxX - 1),
                y: min(max(rect.minY, bounds.minY), bounds.maxY - 1),
                width: min(max(rect.width, 1), bounds.width),
                height: min(max(rect.height, 1), bounds.height)
            )
        }
        return clamped
    }

    /// Converts a top-left view-space point (e.g., SwiftUI) inside a canvas of height `canvasHeight`
    /// into bottom-left CoreGraphics context coordinates.
    public static func topLeftToBottomLeft(point: CGPoint, canvasHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: canvasHeight - point.y)
    }

    /// Converts a top-left rect inside a canvas of height `canvasHeight` into bottom-left CG rect.
    public static func topLeftToBottomLeft(rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
