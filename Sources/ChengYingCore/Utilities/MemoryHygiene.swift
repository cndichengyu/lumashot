import AppKit
import CoreGraphics
import CoreImage
import Darwin
import Foundation
import ImageIO

/// Central GPU/CPU CoreImage context configured with `cacheIntermediates: false` so macOS never
/// accumulates hundreds of megabytes of stale Metal textures across editing or export sessions.
public enum RenderMemoryPool {
    public static let sharedCIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])

    /// Releases CoreImage intermediate buffers and URLCache entries immediately.
    public static func purgeCaches() {
        sharedCIContext.clearCaches()
        URLCache.shared.removeAllCachedResponses()
    }
}

/// Strictly bounded thumbnail cache (max 40 thumbnails / 24 MB) using downsampled ImageIO loading
/// (`kCGImageSourceShouldCache: false`) so Capture History & floating preview cards never keep full-res 5K bitmaps in RAM.
public final class BoundedThumbnailCache: @unchecked Sendable {
    public static let shared = BoundedThumbnailCache(countLimit: 40, totalCostLimitBytes: 24 * 1024 * 1024)

    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var trackedCount = 0

    public init(countLimit: Int = 40, totalCostLimitBytes: Int = 24 * 1024 * 1024) {
        cache.countLimit = max(1, countLimit)
        cache.totalCostLimit = max(1024 * 1024, totalCostLimitBytes)
    }

    public func thumbnail(forPath path: String, maxPixelSize: Int = 420) -> NSImage? {
        let key = "\(path)#\(maxPixelSize)" as NSString
        if let existing = cache.object(forKey: key) {
            return existing
        }

        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceShouldCache: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]

        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let cost = cgThumb.bytesPerRow * cgThumb.height
        let nsImage = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        cache.setObject(nsImage, forKey: key, cost: cost)
        lock.withLock { trackedCount = min(cache.countLimit, trackedCount + 1) }
        return nsImage
    }

    public func contains(path: String, maxPixelSize: Int = 420) -> Bool {
        let key = "\(path)#\(maxPixelSize)" as NSString
        return cache.object(forKey: key) != nil
    }

    public func purge() {
        cache.removeAllObjects()
        lock.withLock { trackedCount = 0 }
    }
}

/// Reads real macOS physical memory footprint (`phys_footprint`) via Mach `task_vm_info`.
public enum MemoryDiagnostics {
    public static func currentFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        if result == KERN_SUCCESS {
            return info.phys_footprint
        }

        var basic = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let basicRes: kern_return_t = withUnsafeMutablePointer(to: &basic) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &basicCount)
            }
        }
        return basicRes == KERN_SUCCESS ? basic.resident_size : 0
    }

    public static func currentFootprintMB() -> Double {
        Double(currentFootprintBytes()) / (1024.0 * 1024.0)
    }
}

/// Listens to macOS kernel memory pressure notifications (`.warning` / `.critical`) and
/// automatically flushes GPU/thumbnail caches so long-running menu bar sessions stay ultra-lean.
public final class MemoryPressureMonitor {
    private var source: DispatchSourceMemoryPressure?
    private let onPressure: () -> Void

    public init(onPressure: @escaping () -> Void) {
        self.onPressure = onPressure
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        src.setEventHandler { [weak self] in
            RenderMemoryPool.purgeCaches()
            BoundedThumbnailCache.shared.purge()
            self?.onPressure()
        }
        src.resume()
        self.source = src
    }

    deinit {
        source?.cancel()
    }
}
