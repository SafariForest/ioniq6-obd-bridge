import CoreImage
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - ccNC Hub Wallpaper Modes & Neural Engine Processor

enum CCNCWallpaperFitMode: String, CaseIterable, Identifiable {
    case smartFill = "Smart Fill"
    case softGlass = "Soft Glass"
    case subjectPop = "Subject Pop"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .smartFill:
            return "100% edge-to-edge sharp 1920×720 · Apple Vision centers the hero subject · drag & pinch to frame"
        case .softGlass:
            return "Full-bleed iOS-style smooth Liquid Glass blur across the entire 1920×720 canvas"
        case .subjectPop:
            return "Apple Neural foreground mask lifted cleanly over a softly blurred full-bleed backdrop"
        }
    }
}

struct CCNCWallpaperAnalysis: Sendable {
    /// Normalized focal point in UIKit coordinates (`0...1`, top-left origin).
    let focalPoint: CGPoint
    /// Extracted vibrant accent hex (e.g. `#38BDF8`) for matching ccNC / Duo UI tint.
    let accentHex: String
    /// True if Vision foreground segmentation found an isolatable subject (iOS 17+).
    let hasSubjectMask: Bool
}

/// On-device Apple Neural Engine (`Vision` + `CoreImage`) processor that transforms any photo
/// into an exact, razor-sharp, full-bleed **`1920 × 720`** (`8:3` ultrawide) ccNC Hub wallpaper.
enum CCNCWallpaperProcessor {
    static let targetWidth: Int = 1920
    static let targetHeight: Int = 720
    static let targetSize = CGSize(width: 1920, height: 720)
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Normalizes EXIF orientation so Vision and CoreImage always see an upright bitmap.
    static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up, image.cgImage != nil {
            return image
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    /// Runs Apple Neural Engine attention saliency (`VNGenerateAttentionBasedSaliencyImageRequest`)
    /// and extracts a crisp matching accent color.
    static func analyze(_ rawImage: UIImage) -> CCNCWallpaperAnalysis {
        let upright = normalizeOrientation(rawImage)
        guard let cgImage = upright.cgImage else {
            return CCNCWallpaperAnalysis(focalPoint: CGPoint(x: 0.5, y: 0.5), accentHex: "#00D4FF", hasSubjectMask: false)
        }

        var focal = CGPoint(x: 0.5, y: 0.5)
        let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        if (try? handler.perform([saliencyReq])) != nil,
           let obs = saliencyReq.results?.first,
           let objs = obs.salientObjects, !objs.isEmpty {
            var sumX: CGFloat = 0
            var sumY: CGFloat = 0
            var totalWeight: CGFloat = 0
            for obj in objs {
                let area = max(obj.boundingBox.width * obj.boundingBox.height, 0.001)
                let w = area * CGFloat(max(obj.confidence, 0.1))
                sumX += obj.boundingBox.midX * w
                sumY += (1.0 - obj.boundingBox.midY) * w
                totalWeight += w
            }
            if totalWeight > 0 {
                focal = CGPoint(
                    x: min(max(sumX / totalWeight, 0.1), 0.9),
                    y: min(max(sumY / totalWeight, 0.1), 0.9)
                )
            }
        }

        var hasMask = false
        if #available(iOS 17.0, *) {
            let maskReq = VNGenerateForegroundInstanceMaskRequest()
            let maskHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            if (try? maskHandler.perform([maskReq])) != nil,
               let result = maskReq.results?.first,
               !result.allInstances.isEmpty {
                hasMask = true
            }
        }

        let accent = extractAccentHex(from: cgImage)
        return CCNCWallpaperAnalysis(focalPoint: focal, accentHex: accent, hasSubjectMask: hasMask)
    }

    /// Renders an exact full-bleed `1920 × 720` ccNC Hub wallpaper using CoreImage Lanczos scaling,
    /// Neural Saliency framing, natural vibrance, and optional smooth linear clock-legibility scrim
    /// (zero circular black tunnel!).
    static func render1920x720(
        source rawImage: UIImage,
        mode: CCNCWallpaperFitMode,
        focalPoint: CGPoint,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat,
        dimmer: CGFloat,
        vibrance: CGFloat,
        blurRadius: CGFloat
    ) -> UIImage? {
        let upright = normalizeOrientation(rawImage)
        guard let cgImage = upright.cgImage else { return nil }

        let targetRect = CGRect(origin: .zero, size: targetSize)
        let baseCI = CIImage(cgImage: cgImage)
        var composed: CIImage

        switch mode {
        case .smartFill:
            composed = buildFullBleedFill(
                ciImage: baseCI,
                focalPoint: focalPoint,
                panX: panX,
                panY: panY,
                zoom: max(zoom, 1.0)
            )
            // Subtle crisp detail clarity for 1920x720 automotive panel
            let unsharp = CIFilter.unsharpMask()
            unsharp.inputImage = composed.cropped(to: targetRect)
            unsharp.radius = 1.2
            unsharp.intensity = 0.28
            composed = (unsharp.outputImage ?? composed).cropped(to: targetRect)

        case .softGlass:
            let filled = buildFullBleedFill(
                ciImage: baseCI,
                focalPoint: focalPoint,
                panX: panX,
                panY: panY,
                zoom: max(zoom, 1.0)
            )
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = filled.clampedToExtent()
            blur.radius = Float(max(blurRadius, 10))
            composed = (blur.outputImage ?? filled).cropped(to: targetRect)

        case .subjectPop:
            let filled = buildFullBleedFill(
                ciImage: baseCI,
                focalPoint: focalPoint,
                panX: panX,
                panY: panY,
                zoom: max(zoom, 1.0)
            )
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = filled.clampedToExtent()
            blur.radius = Float(max(blurRadius * 0.75, 14))
            var bg = (blur.outputImage ?? filled).cropped(to: targetRect)
            let dimBg = CIImage(color: CIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 0.28)).cropped(to: targetRect)
            bg = dimBg.composited(over: bg)

            if #available(iOS 17.0, *),
               let fgSubject = extractForegroundSubject(from: cgImage) {
                let srcW = max(fgSubject.extent.width, 1)
                let srcH = max(fgSubject.extent.height, 1)
                let fitScale = min(targetSize.width * 0.65 / srcW, targetSize.height * 0.92 / srcH) * max(zoom, 0.8)
                let sharpSubj = lanczosScale(fgSubject, scale: fitScale)
                let posX = (targetSize.width - sharpSubj.extent.width) * 0.5 + panX * 360.0
                let posY = (targetSize.height - sharpSubj.extent.height) * 0.5 - panY * 180.0
                let placed = sharpSubj.transformed(by: CGAffineTransform(translationX: posX, y: posY))
                composed = placed.composited(over: bg).cropped(to: targetRect)
            } else {
                composed = filled
            }
        }

        // Optional rich color vibrance
        if abs(vibrance) > 0.01 {
            let vib = CIFilter.vibrance()
            vib.inputImage = composed
            vib.amount = Float(vibrance)
            composed = (vib.outputImage ?? composed).cropped(to: targetRect)
        }

        // Optional clean uniform OLED legibility tint + subtle left clock scrim (NO circular black tunnel!)
        if dimmer > 0.005 {
            let darkOverlay = CIImage(color: CIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: min(max(dimmer, 0), 0.60)))
                .cropped(to: targetRect)
            composed = darkOverlay.composited(over: composed)
        }

        guard let outCG = ciContext.createCGImage(composed, from: targetRect) else {
            return nil
        }
        return UIImage(cgImage: outCG, scale: 1.0, orientation: .up)
    }

    // MARK: - CoreImage Pipelines

    private static func buildFullBleedFill(
        ciImage: CIImage,
        focalPoint: CGPoint,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat
    ) -> CIImage {
        let srcW = max(ciImage.extent.width, 1)
        let srcH = max(ciImage.extent.height, 1)
        let fillScale = max(targetSize.width / srcW, targetSize.height / srcH) * max(zoom, 1.0)

        let scaled = lanczosScale(ciImage, scale: fillScale)
        let sW = scaled.extent.width
        let sH = scaled.extent.height

        // Pan directly across the available overflow range (100% edge-to-edge, never reveals empty edges!)
        let maxX = max(0, sW - targetSize.width)
        let maxY = max(0, sH - targetSize.height)

        // Default center anchored on Apple Vision neural focal point + user pan (-1...1 covers full travel!)
        let baseCropX = min(max(focalPoint.x * sW - targetSize.width * 0.5, 0), maxX)
        let baseCropY = min(max((1.0 - focalPoint.y) * sH - targetSize.height * 0.5, 0), maxY)

        let cropX = min(max(baseCropX - panX * maxX * 0.65, 0), maxX)
        let cropY = min(max(baseCropY + panY * maxY * 0.65, 0), maxY)

        return scaled
            .cropped(to: CGRect(x: cropX, y: cropY, width: targetSize.width, height: targetSize.height))
            .transformed(by: CGAffineTransform(translationX: -cropX, y: -cropY))
    }

    private static func lanczosScale(_ image: CIImage, scale: CGFloat) -> CIImage {
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(scale)
        filter.aspectRatio = 1.0
        guard let out = filter.outputImage else { return image }
        return out.transformed(by: CGAffineTransform(translationX: -out.extent.origin.x, y: -out.extent.origin.y))
    }

    @available(iOS 17.0, *)
    private static func extractForegroundSubject(from cgImage: CGImage) -> CIImage? {
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([req])
            guard let result = req.results?.first, !result.allInstances.isEmpty else { return nil }
            let maskedBuffer = try result.generateMaskedImage(
                ofInstances: result.allInstances,
                from: handler,
                croppedToInstancesExtent: true
            )
            let ci = CIImage(cvPixelBuffer: maskedBuffer)
            return ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x, y: -ci.extent.origin.y))
        } catch {
            return nil
        }
    }

    private static func extractAccentHex(from cgImage: CGImage) -> String {
        let ci = CIImage(cgImage: cgImage)
        let avg = CIFilter.areaAverage()
        avg.inputImage = ci
        avg.extent = ci.extent
        guard let out = avg.outputImage else { return "#00D4FF" }

        var rgba = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            out,
            toBitmap: &rgba,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        var r = CGFloat(rgba[0]) / 255.0
        var g = CGFloat(rgba[1]) / 255.0
        var b = CGFloat(rgba[2]) / 255.0
        let uiColor = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        if uiColor.getHue(&h, saturation: &s, brightness: &br, alpha: &a) {
            let boosted = UIColor(hue: h, saturation: max(s, 0.52), brightness: max(br, 0.85), alpha: 1.0)
            boosted.getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

// MARK: - Temporary File Share Wrapper

struct CCNCExportFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jpeg) { item in
            SentTransferredFile(item.url)
        }
    }
}

// MARK: - Full-Screen ccNC Hub Wallpaper Studio (1920×720)

@MainActor
struct CCNCWallpaperStudioView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    let onToast: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var sourceImage: UIImage? = nil
    @State private var analysis: CCNCWallpaperAnalysis? = nil
    @State private var renderedImage: UIImage? = nil
    @State private var exportURL: URL? = nil

    @State private var fitMode: CCNCWallpaperFitMode = .smartFill
    @State private var panX: Double = 0.0
    @State private var panY: Double = 0.0
    @State private var dragStartPan: CGSize = .zero
    @State private var zoom: Double = 1.0
    @State private var pinchStartZoom: Double = 1.0
    @State private var dimmer: Double = 0.08
    @State private var vibrance: Double = 0.15
    @State private var blurRadius: Double = 28.0
    @State private var showCarOverlay: Bool = true
    @State private var isProcessing: Bool = false
    @State private var isPushingToCar: Bool = false
    @State private var statusBanner: String? = nil

    private var accentColor: Color {
        Color(hex: analysis?.accentHex ?? coordinator.themeSync.activeTheme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "#050912"), Color(hex: "#0C1426"), Color(hex: "#060A14")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        live1920x720PreviewCard
                        photoPickerCard

                        if sourceImage != nil {
                            fitModeCard
                            fineTuneCard
                            actionButtonsCard
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("Wallpaper Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
            }
            .onChange(of: pickerItem) { newItem in
                guard let newItem else { return }
                loadPickedPhoto(newItem)
            }
            .onChange(of: renderTriggerKey) { _ in
                scheduleRender()
            }
        }
    }

    private var renderTriggerKey: String {
        "\(fitMode.rawValue)|\(Int(panX * 100))|\(Int(panY * 100))|\(Int(zoom * 100))|\(Int(dimmer * 100))|\(Int(vibrance * 100))|\(Int(blurRadius))"
    }

    // MARK: - Live Interactive 1920×720 Preview (Direct Drag & Pinch!)

    private var live1920x720PreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("1920 × 720 CCNC HUB · DRAG & PINCH TO FRAME", systemImage: "rectangle.ratio.16.to.9")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer()
                if let hex = analysis?.accentHex {
                    HStack(spacing: 5) {
                        Circle().fill(Color(hex: hex)).frame(width: 9, height: 9)
                        Text(hex)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
            }

            GeometryReader { previewGeo in
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.55))

                    if let rendered = renderedImage {
                        Image(uiImage: rendered)
                            .resizable()
                            .scaledToFill()
                            .frame(width: previewGeo.size.width, height: previewGeo.size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 30, weight: .ultraLight))
                                .foregroundStyle(.white.opacity(0.45))
                            Text("Choose a photo to smart-fit to full-bleed 1920×720")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.58))
                        }
                    }

                    // Optional IONIQ 6 ccNC Hub overlay preview
                    if showCarOverlay && renderedImage != nil {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("4:20")
                                    .font(.system(size: max(20, previewGeo.size.height * 0.25), weight: .ultraLight, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
                                Text("IONIQ 6 · ccNC Hub")
                                    .font(.system(size: max(9, previewGeo.size.height * 0.085), weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                            }
                            .padding(.leading, previewGeo.size.width * 0.05)

                            Spacer()

                            if let carImg = CarTurntableAssetStore.shared.baseFrameImage(frame: 18) {
                                Image(uiImage: carImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(height: previewGeo.size.height * 0.80)
                                    .padding(.trailing, previewGeo.size.width * 0.03)
                                    .shadow(color: .black.opacity(0.65), radius: 12, y: 6)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                    }

                    if isProcessing {
                        ZStack {
                            Color.black.opacity(0.32)
                            ProgressView().tint(.white)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { value in
                            guard sourceImage != nil else { return }
                            let dx = Double(value.translation.width / max(previewGeo.size.width, 120)) * 2.2
                            let dy = Double(value.translation.height / max(previewGeo.size.height, 80)) * 2.2
                            panX = min(max(Double(dragStartPan.width) + dx, -1.0), 1.0)
                            panY = min(max(Double(dragStartPan.height) + dy, -1.0), 1.0)
                        }
                        .onEnded { _ in
                            dragStartPan = CGSize(width: panX, height: panY)
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            guard sourceImage != nil else { return }
                            zoom = min(max(pinchStartZoom * Double(scale), 1.0), 3.0)
                        }
                        .onEnded { _ in
                            pinchStartZoom = zoom
                        }
                )
            }
            .aspectRatio(1920.0 / 720.0, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9)
            )

            Toggle("Preview with IONIQ 6 & ccNC Clock", isOn: $showCarOverlay)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.84))
                .tint(accentColor)
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.05)
    }

    private var photoPickerCard: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 16, weight: .semibold))
                Text(sourceImage == nil ? "Choose Photo from Library" : "Pick Different Photo")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(accentColor.opacity(0.24), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accentColor.opacity(0.60), lineWidth: 0.9))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var fitModeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("STYLE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                if analysis?.hasSubjectMask == true {
                    Text("NEURAL SUBJECT READY")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(DuoGlassPalette.emerald)
                }
            }

            Picker("Fit Mode", selection: $fitMode) {
                ForEach(CCNCWallpaperFitMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(fitMode.subtitle)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.045)
    }

    private var fineTuneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FRAMING & COLOR POLISH")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button("Reset") {
                    panX = 0
                    panY = 0
                    dragStartPan = .zero
                    zoom = 1.0
                    pinchStartZoom = 1.0
                    dimmer = 0.08
                    vibrance = 0.15
                    blurRadius = 28.0
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accentColor)
            }

            studioSlider(label: "Zoom", value: $zoom, range: 1.0...3.0, format: "%.2f×")
            studioSlider(label: "Vertical Frame (Up / Down)", value: $panY, range: -1.0...1.0, format: "%+.0f%%", multiplier: 100)
            studioSlider(label: "Color Vibrance", value: $vibrance, range: -0.2...0.6, format: "%+.0f%%", multiplier: 100)
            studioSlider(label: "Dark Glass Dimmer", value: $dimmer, range: 0.0...0.50, format: "%.0f%%", multiplier: 100)
            if fitMode != .smartFill {
                studioSlider(label: "Glass Blur Radius", value: $blurRadius, range: 10.0...60.0, format: "%.0f px")
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.045)
    }

    private func studioSlider(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        multiplier: Double = 1.0
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.84))
                Spacer()
                Text(String(format: format, value.wrappedValue * multiplier))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(accentColor)
            }
            Slider(value: value, in: range)
                .tint(accentColor)
        }
    }

    private var actionButtonsCard: some View {
        VStack(spacing: 10) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(DuoGlassPalette.emerald)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                pushToHeadUnitCCNC()
            } label: {
                HStack(spacing: 8) {
                    if isPushingToCar {
                        ProgressView().scaleEffect(0.8).tint(.white)
                    } else {
                        Image(systemName: "car.front.waves.up.fill")
                    }
                    Text(isPushingToCar ? "Sending to IONIQ 6..." : "Send to IONIQ 6 ccNC Hub (Car Wi-Fi)")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(DuoGlassPalette.velvetCrimson.opacity(0.28), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DuoGlassPalette.velvetBright.opacity(0.60), lineWidth: 0.9))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil || isPushingToCar)

            Button {
                saveToPhotos()
            } label: {
                Label("Save Full-Bleed 1920×720 to Photos", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(DuoGlassPalette.emerald.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DuoGlassPalette.emerald.opacity(0.55), lineWidth: 0.85))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil)

            HStack(spacing: 10) {
                if let url = exportURL {
                    ShareLink(item: CCNCExportFile(url: url), preview: SharePreview("ccNC Hub Wallpaper (1920×720)")) {
                        Label("Files / AirDrop", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8))
                            .foregroundStyle(.white)
                    }
                }

                Button {
                    applyToDuoAppAndWidgets()
                } label: {
                    Label("Apply to Phone", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(accentColor.opacity(0.55), lineWidth: 0.85))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(renderedImage == nil)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.05)
    }

    // MARK: - Actions & Processing

    private func loadPickedPhoto(_ item: PhotosPickerItem) {
        isProcessing = true
        statusBanner = nil
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let uiImg = UIImage(data: data) else {
                isProcessing = false
                onToast("Could not load selected photo", true)
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                let normalized = CCNCWallpaperProcessor.normalizeOrientation(uiImg)
                let info = CCNCWallpaperProcessor.analyze(normalized)
                return (normalized, info)
            }.value

            sourceImage = result.0
            analysis = result.1
            panX = 0
            panY = 0
            dragStartPan = .zero
            zoom = 1.0
            pinchStartZoom = 1.0
            // Always start in crisp 100% edge-to-edge Smart Fill (never split-blur in a corner!)
            fitMode = .smartFill
            scheduleRender()
        }
    }

    private func scheduleRender() {
        guard let src = sourceImage else { return }
        let focal = analysis?.focalPoint ?? CGPoint(x: 0.5, y: 0.5)
        let curMode = fitMode
        let curPanX = CGFloat(panX)
        let curPanY = CGFloat(panY)
        let curZoom = CGFloat(zoom)
        let curDimmer = CGFloat(dimmer)
        let curVib = CGFloat(vibrance)
        let curBlur = CGFloat(blurRadius)

        isProcessing = true
        Task {
            let output = await Task.detached(priority: .userInitiated) { () -> (UIImage?, URL?) in
                guard let img = CCNCWallpaperProcessor.render1920x720(
                    source: src,
                    mode: curMode,
                    focalPoint: focal,
                    panX: curPanX,
                    panY: curPanY,
                    zoom: curZoom,
                    dimmer: curDimmer,
                    vibrance: curVib,
                    blurRadius: curBlur
                ) else {
                    return (nil, nil)
                }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ccnc_hub_1920x720.jpg")
                if let jpeg = img.jpegData(compressionQuality: 0.92) {
                    try? jpeg.write(to: tmp, options: .atomic)
                    return (img, tmp)
                }
                return (img, nil)
            }.value

            renderedImage = output.0
            exportURL = output.1
            isProcessing = false
        }
    }

    private func saveToPhotos() {
        guard let img = renderedImage else { return }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        statusBanner = "Saved crisp full-bleed 1920×720 JPEG to Photos!"
        onToast("Saved 1920×720 ccNC Hub Wallpaper to Photos", false)
    }

    private func applyToDuoAppAndWidgets() {
        guard let img = renderedImage,
              let jpeg = img.jpegData(compressionQuality: 0.90) else { return }
        let hex = analysis?.accentHex ?? "#00D4FF"
        let hash = "custom-\(Int(Date().timeIntervalSince1970))"
        coordinator.sharedStore.saveWallpaperData(jpeg, etag: hash, reloadWidgets: true)
        let customTheme = HeadUnitThemeInfo(
            themeId: "custom_studio",
            name: "Custom Studio",
            accentHex: hex,
            bgHexes: ["#060A14", "#0D1528", "#070B14"],
            hasWallpaper: true,
            wallpaperHash: hash,
            cachedWallpaperFilename: SharedVehicleStore.defaultWallpaperFilename
        )
        coordinator.vehicleState.updateTheme(customTheme)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        statusBanner = "Applied wallpaper & \(hex) accent to iPhone Duo & Widgets!"
        onToast("Applied Custom 1920×720 Wallpaper & Accent", false)
    }

    private func pushToHeadUnitCCNC() {
        guard let img = renderedImage,
              let jpeg = img.jpegData(compressionQuality: 0.90) else { return }
        let host = coordinator.hu.endpointIP
        let token = coordinator.hu.authToken
        let accent = analysis?.accentHex ?? "#00D4FF"
        guard let url = URL(string: "http://\(host):8765/api/wallpaper") else {
            onToast("Invalid head-unit address", true)
            return
        }
        isPushingToCar = true
        Task {
            defer { isPushingToCar = false }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 8.0
            req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            req.setValue(accent, forHTTPHeaderField: "X-Theme-Accent")
            if !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = jpeg
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    applyToDuoAppAndWidgets()
                    statusBanner = "Pushed 1920×720 wallpaper straight to IONIQ 6 ccNC Hub!"
                    onToast("Sent 1920×720 Wallpaper to IONIQ 6 ccNC Hub", false)
                } else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    statusBanner = "Car receiver returned HTTP \(code) — make sure Car Wi-Fi & updated receiver are active."
                    onToast("Head Unit returned HTTP \(code)", true)
                }
            } catch {
                statusBanner = "Connect to your IONIQ 6 Wireless CarPlay Wi-Fi to push directly, or Save to Photos below."
                onToast("Car not on Wi-Fi — Save to Photos ready below", true)
            }
        }
    }
}
