import Foundation
import ImageIO
import UIKit
import WidgetKit

/// Timeline entry powering all Design #7 Clear-Glass Home Screen and Lock Screen widgets.
public struct Ioniq6WidgetEntry: TimelineEntry {
    public let date: Date
    public let snapshot: VehicleSnapshot
    public let wallpaperImage: UIImage?
    public let isPlaceholder: Bool

    public init(
        date: Date = Date(),
        snapshot: VehicleSnapshot = .placeholder,
        wallpaperImage: UIImage? = nil,
        isPlaceholder: Bool = false
    ) {
        self.date = date
        self.snapshot = snapshot
        self.wallpaperImage = wallpaperImage
        self.isPlaceholder = isPlaceholder
    }
}

/// Reads the fused `VehicleSnapshot` and synced `ccnc_wallpaper.jpg` from `SharedVehicleStore`,
/// scheduling automatic 15-minute refreshes in addition to instant `WidgetCenter.shared.reloadAllTimelines()` updates.
public struct Ioniq6WidgetProvider: TimelineProvider {
    public init() {}

    public func placeholder(in context: Context) -> Ioniq6WidgetEntry {
        Ioniq6WidgetEntry(
            date: Date(),
            snapshot: .placeholder,
            wallpaperImage: nil,
            isPlaceholder: true
        )
    }

    public func getSnapshot(in context: Context, completion: @escaping (Ioniq6WidgetEntry) -> Void) {
        if context.isPreview {
            let live = SharedVehicleStore.shared.loadSnapshot() ?? .placeholder
            let wallpaper = loadDownsampledWallpaper(for: live, maxPixelSize: maxWallpaperPixels(for: context.family))
            completion(Ioniq6WidgetEntry(date: Date(), snapshot: live, wallpaperImage: wallpaper, isPlaceholder: false))
            return
        }

        let entry = buildLiveEntry(for: context.family)
        completion(entry)
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<Ioniq6WidgetEntry>) -> Void) {
        let entry = buildLiveEntry(for: context.family)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: entry.date)
            ?? entry.date.addingTimeInterval(15 * 60)
        let timeline = Timeline(entries: [entry], policy: .after(nextRefresh))
        completion(timeline)
    }

    // MARK: - Private Helpers

    private func buildLiveEntry(for family: WidgetFamily) -> Ioniq6WidgetEntry {
        let store = SharedVehicleStore.shared
        var snapshot = store.loadSnapshot() ?? .placeholder
        // Keep preconditioning preference synchronized even if toggled independently.
        snapshot.preconditioningMode = store.loadPreconditioningMode()

        let wallpaper: UIImage?
        switch family {
        case .accessoryInline, .accessoryCircular, .accessoryRectangular:
            wallpaper = nil
        default:
            wallpaper = loadDownsampledWallpaper(for: snapshot, maxPixelSize: maxWallpaperPixels(for: family))
        }

        return Ioniq6WidgetEntry(
            date: Date(),
            snapshot: snapshot,
            wallpaperImage: wallpaper,
            isPlaceholder: false
        )
    }

    /// Downsamples synced ccNC wallpaper JPEGs via ImageIO so WidgetKit's ~30 MB memory budget is never exceeded.
    private func loadDownsampledWallpaper(for snapshot: VehicleSnapshot, maxPixelSize: Int) -> UIImage? {
        let store = SharedVehicleStore.shared
        let preferredName = snapshot.theme.cachedWallpaperFilename ?? SharedVehicleStore.defaultWallpaperFilename
        let data = store.loadWallpaperData(filename: preferredName)
            ?? store.loadWallpaperData(filename: SharedVehicleStore.defaultWallpaperFilename)

        guard let data, !data.isEmpty else { return nil }

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    private func maxWallpaperPixels(for family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: return 480
        case .systemMedium: return 760
        case .systemLarge: return 840
        case .systemExtraLarge: return 1120
        default: return 320
        }
    }
}
