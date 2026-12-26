import SwiftUI
import UIKit

// MARK: - Design #7 Theme & Liquid Glass Helpers

extension Color {
    /// Initializes a SwiftUI `Color` from a `#RRGGBB` or `#RRGGBBAA` hex string.
    init(hex: String, fallback: Color = Color(red: 0.0, green: 0.83, blue: 1.0)) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            self = fallback
            return
        }
        switch cleaned.count {
        case 6:
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            self = Color(red: r, green: g, blue: b)
        case 8:
            let r = Double((value & 0xFF000000) >> 24) / 255.0
            let g = Double((value & 0x00FF0000) >> 16) / 255.0
            let b = Double((value & 0x0000FF00) >> 8) / 255.0
            let a = Double(value & 0x000000FF) / 255.0
            self = Color(red: r, green: g, blue: b, opacity: a)
        default:
            self = fallback
        }
    }
}

enum DuoGlassPalette {
    static let obsidian = Color(red: 0.025, green: 0.038, blue: 0.075)
    static let velvetCrimson = Color(red: 0.64, green: 0.11, blue: 0.21)
    static let velvetBright = Color(red: 0.88, green: 0.20, blue: 0.30)
    static let iceCyan = Color(red: 0.24, green: 0.82, blue: 1.0)
    static let emerald = Color(red: 0.18, green: 0.86, blue: 0.56)
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.20)
}

/// Minimalist Lucid/Porsche Liquid Glass card surface with hairline specular rim.
struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    var tint: Color = .white
    var tintOpacity: Double = 0.055
    var highlightBorder: Color? = nil

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    tint.opacity(tintOpacity + 0.03),
                                    Color.black.opacity(0.32)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                (highlightBorder ?? Color.white).opacity(highlightBorder != nil ? 0.55 : 0.26),
                                Color.white.opacity(0.06),
                                (highlightBorder ?? Color.white).opacity(0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            )
            .shadow(color: Color.black.opacity(0.35), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func liquidGlassCard(
        cornerRadius: CGFloat = 20,
        tint: Color = .white,
        tintOpacity: Double = 0.055,
        highlightBorder: Color? = nil
    ) -> some View {
        modifier(
            LiquidGlassCardModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                tintOpacity: tintOpacity,
                highlightBorder: highlightBorder
            )
        )
    }

    @ViewBuilder
    func numericContentTransitionIfAvailable() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }
}

/// Shared bundle resource lookup that supports both folder-reference and flattened Xcode bundling.
enum BundledResourceResolver {
    static func url(subpath: String) -> URL? {
        let cleanSubpath = subpath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let resourceURL = Bundle.main.resourceURL {
            let direct = resourceURL.appendingPathComponent(cleanSubpath)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let prefixed = resourceURL.appendingPathComponent("Resources/\(cleanSubpath)")
            if FileManager.default.fileExists(atPath: prefixed.path) {
                return prefixed
            }
        }
        let ns = cleanSubpath as NSString
        let ext = ns.pathExtension
        let name = (ns.lastPathComponent as NSString).deletingPathExtension
        let subdir = ns.deletingLastPathComponent
        if !subdir.isEmpty,
           let url = Bundle.main.url(forResource: name, withExtension: ext.isEmpty ? nil : ext, subdirectory: subdir) {
            return url
        }
        return Bundle.main.url(forResource: name, withExtension: ext.isEmpty ? nil : ext)
    }
}

// MARK: - Synced ccNC Wallpaper Background

/// Renders the live synced `ccnc_wallpaper.jpg` from `SharedVehicleStore` / `HeadUnitThemeSync`,
/// falling back cleanly to bundled `Wallpapers/nebula.jpg` (or `starfield.jpg` when `themeId == "starfield"`),
/// with a Midnight Obsidian radial vignette, Crimson/Nebula showcase aura, and smooth 0.6s crossfade.
struct SyncedWallpaperView: View {
    let theme: HeadUnitThemeInfo
    let wallpaperData: Data?
    let sharedStore: SharedVehicleStore

    @State private var displayedImage: UIImage?
    @State private var displayedKey: String = ""

    private var accentColor: Color {
        Color(hex: theme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    private var targetWallpaperKey: String {
        let filename = theme.cachedWallpaperFilename ?? SharedVehicleStore.defaultWallpaperFilename
        let dataTag = wallpaperData.map { "\($0.count)" } ?? "nil"
        return "\(theme.themeId)|\(theme.hasWallpaper)|\(theme.wallpaperHash ?? "none")|\(filename)|\(dataTag)"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Base Obsidian gradient derived from synced ccNC bgHexes
                LinearGradient(
                    colors: backgroundGradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Crossfading wallpaper image layer
                Group {
                    if let img = displayedImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .saturation(1.06)
                            .brightness(-0.08)
                            .transition(.opacity)
                    }
                }
                .id(displayedKey)

                // Crimson Velvet + Synced ccNC Nebula Aura Glow behind the car
                RadialGradient(
                    colors: [
                        DuoGlassPalette.velvetCrimson.opacity(0.32),
                        accentColor.opacity(0.14),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.48),
                    startRadius: 20,
                    endRadius: max(geo.size.width, geo.size.height) * 0.62
                )
                .blendMode(.screen)

                // Midnight Obsidian radial vignette for razor-sharp thin typography contrast
                RadialGradient(
                    colors: [
                        Color.black.opacity(0.18),
                        Color(red: 0.02, green: 0.03, blue: 0.07).opacity(0.64),
                        Color(red: 0.01, green: 0.015, blue: 0.04).opacity(0.90)
                    ],
                    center: .center,
                    startRadius: min(geo.size.width, geo.size.height) * 0.18,
                    endRadius: max(geo.size.width, geo.size.height) * 0.78
                )

                // Subtle top & bottom linear scrims for header pill and bottom glass strips
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.45),
                        Color.clear,
                        Color.clear,
                        Color.black.opacity(0.62)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onAppear {
            reloadWallpaper(animated: false)
        }
        .onChange(of: targetWallpaperKey) { _ in
            reloadWallpaper(animated: true)
        }
    }

    private var backgroundGradientColors: [Color] {
        let parsed = theme.bgHexes.map { Color(hex: $0, fallback: DuoGlassPalette.obsidian) }
        if parsed.count >= 2 {
            return parsed
        }
        return [
            Color(hex: "#060A14"),
            Color(hex: "#0D1528"),
            Color(hex: "#070B14")
        ]
    }

    private func reloadWallpaper(animated: Bool) {
        let key = targetWallpaperKey
        guard key != displayedKey || displayedImage == nil else { return }
        let resolved = resolveWallpaperImage()
        if animated {
            withAnimation(.easeInOut(duration: 0.6)) {
                displayedImage = resolved
                displayedKey = key
            }
        } else {
            displayedImage = resolved
            displayedKey = key
        }
    }

    private func resolveWallpaperImage() -> UIImage? {
        // 1. Live synced ccNC wallpaper (in-memory or persisted in SharedVehicleStore)
        if theme.hasWallpaper {
            if let data = wallpaperData, let img = UIImage(data: data) {
                return img
            }
            let filename = theme.cachedWallpaperFilename ?? SharedVehicleStore.defaultWallpaperFilename
            if let diskData = sharedStore.loadWallpaperData(filename: filename),
               let img = UIImage(data: diskData) {
                return img
            }
        }

        // 2. Bundled Starfield fallback when ccNC theme is Starfield
        let isStarfield = theme.themeId.lowercased().contains("starfield")
            || theme.name.lowercased().contains("starfield")
        if isStarfield,
           let url = BundledResourceResolver.url(subpath: "Wallpapers/starfield.jpg"),
           let img = UIImage(contentsOfFile: url.path) {
            return img
        }

        // 3. Default bundled Nebula wallpaper
        if let url = BundledResourceResolver.url(subpath: "Wallpapers/nebula.jpg"),
           let img = UIImage(contentsOfFile: url.path) {
            return img
        }
        if let url = BundledResourceResolver.url(subpath: "Wallpapers/starfield.jpg"),
           let img = UIImage(contentsOfFile: url.path) {
            return img
        }
        return nil
    }
}
