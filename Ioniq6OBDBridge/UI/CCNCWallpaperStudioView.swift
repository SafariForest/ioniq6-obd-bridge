import CoreImage
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - ccNC Hub Wallpaper Fit Modes & Neural Engine Processor

enum CCNCWallpaperFitMode: String, CaseIterable, Identifiable {
    case neuralCrop = "Neural Crop"
    case ambientExtend = "Ambient Extend"
    case subjectPop = "Subject Extend"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .neuralCrop:
            return "Apple Vision saliency centers the hero subject for 1920×720"
        case .ambientExtend:
            return "Keeps full photo uncropped with liquid-glass blurred ultrawide edges"
        case .subjectPop:
            return "Neural foreground mask + blurred ambient ultrawide backdrop"
        }
    }
}

enum CCNCSubjectAlignment: String, CaseIterable, Identifiable {
    case left = "Left"
    case center = "Center"
    case right = "Right"

    var id: String { rawValue }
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
/// into an exact **`1920 × 720`** (`8:3` ultrawide) ccNC Hub wallpaper with zero distortion.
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

        // 1. Attention-Based Saliency on Apple Neural Engine
        var focal = CGPoint(x: 0.5, y: 0.5)
        let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        if (try? handler.perform([saliencyReq])) != nil,
           let obs = saliencyReq.results?.first,
           let objs = obs.salientObjects, !objs.isEmpty {
            // Weighted average of salient regions (Vision uses bottom-left origin -> flip Y)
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

        // 2. Check whether iOS 17+ Neural Foreground Subject Mask is available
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

        // 3. Extract dominant vibrant accent hex
        let accent = extractAccentHex(from: cgImage)
        return CCNCWallpaperAnalysis(focalPoint: focal, accentHex: accent, hasSubjectMask: hasMask)
    }

    /// Renders an exact `1920 × 720` ccNC Hub wallpaper using CoreImage Lanczos scaling,
    /// Neural Saliency smart framing, optional Vision foreground segmentation, and OLED vignette.
    static func render1920x720(
        source rawImage: UIImage,
        mode: CCNCWallpaperFitMode,
        focalPoint: CGPoint,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat,
        alignment: CCNCSubjectAlignment,
        dimmer: CGFloat,
        vignetteStrength: CGFloat,
        blurRadius: CGFloat
    ) -> UIImage? {
        let upright = normalizeOrientation(rawImage)
        guard let cgImage = upright.cgImage else { return nil }

        let targetRect = CGRect(origin: .zero, size: targetSize)
        let baseCI = CIImage(cgImage: cgImage)
        var composed: CIImage

        switch mode {
        case .neuralCrop:
            composed = buildSmartCrop(
                ciImage: baseCI,
                focalPoint: focalPoint,
                panX: panX,
                panY: panY,
                zoom: max(zoom, 1.0)
            )

        case .ambientExtend:
            composed = buildAmbientExtend(
                ciImage: baseCI,
                alignment: alignment,
                panX: panX,
                panY: panY,
                zoom: zoom,
                blurRadius: blurRadius
            )

        case .subjectPop:
            if #available(iOS 17.0, *),
               let fgSubject = extractForegroundSubject(from: cgImage) {
                composed = buildSubjectExtend(
                    fullBackground: baseCI,
                    foregroundSubject: fgSubject,
                    alignment: alignment,
                    panX: panX,
                    panY: panY,
                    zoom: zoom,
                    blurRadius: blurRadius
                )
            } else {
                composed = buildAmbientExtend(
                    ciImage: baseCI,
                    alignment: alignment,
                    panX: panX,
                    panY: panY,
                    zoom: zoom,
                    blurRadius: blurRadius
                )
            }
        }

        // Subtle Lanczos-friendly sharpening for crisp 1920x720 automotive panel rendering
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = composed.cropped(to: targetRect)
        sharpen.sharpness = 0.24
        composed = (sharpen.outputImage ?? composed).cropped(to: targetRect)

        // Optional OLED legibility dimmer (keeps ccNC Hub white clock/cards super readable)
        if dimmer > 0.005 {
            let darkOverlay = CIImage(color: CIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: min(max(dimmer, 0), 0.70)))
                .cropped(to: targetRect)
            composed = darkOverlay.composited(over: composed)
        }

        // Optional cinema edge vignette
        if vignetteStrength > 0.01 {
            let vig = CIFilter.vignette()
            vig.inputImage = composed
            vig.intensity = Float(vignetteStrength * 1.4)
            vig.radius = 1.65
            composed = (vig.outputImage ?? composed).cropped(to: targetRect)
        }

        guard let outCG = ciContext.createCGImage(composed, from: targetRect) else {
            return nil
        }
        return UIImage(cgImage: outCG, scale: 1.0, orientation: .up)
    }

    // MARK: - CoreImage Composition Pipelines

    private static func buildSmartCrop(
        ciImage: CIImage,
        focalPoint: CGPoint,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat
    ) -> CIImage {
        let srcW = ciImage.extent.width
        let srcH = ciImage.extent.height
        let fillScale = max(targetSize.width / max(srcW, 1), targetSize.height / max(srcH, 1)) * max(zoom, 1.0)

        let scaled = lanczosScale(ciImage, scale: fillScale)
        let sW = scaled.extent.width
        let sH = scaled.extent.height

        // Center crop on Vision neural focal point + user pan offset
        // Note: CoreImage Y=0 is bottom, UIKit focalPoint.y=0 is top
        let focusX = (focalPoint.x + panX * 0.45) * sW
        let focusY = (1.0 - (focalPoint.y + panY * 0.45)) * sH

        let maxX = max(0, sW - targetSize.width)
        let maxY = max(0, sH - targetSize.height)
        let cropX = min(max(focusX - targetSize.width * 0.5, 0), maxX)
        let cropY = min(max(focusY - targetSize.height * 0.5, 0), maxY)

        return scaled
            .cropped(to: CGRect(x: cropX, y: cropY, width: targetSize.width, height: targetSize.height))
            .transformed(by: CGAffineTransform(translationX: -cropX, y: -cropY))
    }

    private static func buildAmbientExtend(
        ciImage: CIImage,
        alignment: CCNCSubjectAlignment,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat,
        blurRadius: CGFloat
    ) -> CIImage {
        let targetRect = CGRect(origin: .zero, size: targetSize)

        // 1. Stretched, deeply blurred color-matched ambient background
        let bg = buildBlurredBackdrop(ciImage: ciImage, blurRadius: blurRadius)

        // 2. Aspect-fit sharp hero photo scaled cleanly to 720px height (or zoomed)
        let srcW = ciImage.extent.width
        let srcH = ciImage.extent.height
        let fitScale = min(targetSize.width / max(srcW, 1), targetSize.height / max(srcH, 1)) * max(zoom, 0.8)
        let sharp = lanczosScale(ciImage, scale: fitScale)
        let sW = sharp.extent.width
        let sH = sharp.extent.height

        let baseX: CGFloat = {
            switch alignment {
            case .left: return min(max(targetSize.width * 0.08, 0), max(0, targetSize.width - sW))
            case .center: return (targetSize.width - sW) * 0.5
            case .right: return max(0, targetSize.width - sW - targetSize.width * 0.08)
            }
        }()
        let posX = baseX + panX * 260.0
        let posY = (targetSize.height - sH) * 0.5 - panY * 180.0

        // Soft feathered horizontal alpha mask so the photo melts organically into the blurred ultrawide sides
        let feathered = applyHorizontalEdgeFeather(to: sharp, featherFraction: 0.12)
        let placed = feathered.transformed(by: CGAffineTransform(translationX: posX, y: posY))
        return placed.composited(over: bg).cropped(to: targetRect)
    }

    private static func buildSubjectExtend(
        fullBackground: CIImage,
        foregroundSubject: CIImage,
        alignment: CCNCSubjectAlignment,
        panX: CGFloat,
        panY: CGFloat,
        zoom: CGFloat,
        blurRadius: CGFloat
    ) -> CIImage {
        let targetRect = CGRect(origin: .zero, size: targetSize)

        // 1. Soft atmospheric backdrop from original scene
        let bg = buildBlurredBackdrop(ciImage: fullBackground, blurRadius: max(blurRadius, 24))

        // 2. Crisp Vision-segmented hero subject floated over the ultrawide ambient canvas
        let srcW = foregroundSubject.extent.width
        let srcH = foregroundSubject.extent.height
        let fitScale = min(targetSize.width / max(srcW, 1), targetSize.height / max(srcH, 1)) * max(zoom, 0.85)
        let sharpSubject = lanczosScale(foregroundSubject, scale: fitScale)
        let sW = sharpSubject.extent.width
        let sH = sharpSubject.extent.height

        let baseX: CGFloat = {
            switch alignment {
            case .left: return targetSize.width * 0.06
            case .center: return (targetSize.width - sW) * 0.5
            case .right: return targetSize.width - sW - targetSize.width * 0.06
            }
        }()
        let posX = baseX + panX * 280.0
        let posY = (targetSize.height - sH) * 0.5 - panY * 180.0

        let placed = sharpSubject.transformed(by: CGAffineTransform(translationX: posX, y: posY))
        return placed.composited(over: bg).cropped(to: targetRect)
    }

    private static func buildBlurredBackdrop(ciImage: CIImage, blurRadius: CGFloat) -> CIImage {
        let targetRect = CGRect(origin: .zero, size: targetSize)
        let srcW = max(ciImage.extent.width, 1)
        let srcH = max(ciImage.extent.height, 1)
        let fillScale = max(targetSize.width / srcW, targetSize.height / srcH) * 1.08
        let scaled = lanczosScale(ciImage, scale: fillScale)
        let offsetX = (targetSize.width - scaled.extent.width) * 0.5
        let offsetY = (targetSize.height - scaled.extent.height) * 0.5
        let centered = scaled.transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

        let clamped = centered.clampedToExtent()
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = clamped
        blur.radius = Float(max(blurRadius, 12))
        let blurred = (blur.outputImage ?? centered).cropped(to: targetRect)

        // Slightly deepen ambient wings so the sharp foreground pops cleanly
        let wingShade = CIImage(color: CIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 0.30)).cropped(to: targetRect)
        return wingShade.composited(over: blurred)
    }

    private static func applyHorizontalEdgeFeather(to image: CIImage, featherFraction: CGFloat) -> CIImage {
        let rect = image.extent
        let w = rect.width
        let featherW = max(16.0, w * featherFraction)
        guard w > featherW * 2.2 else { return image }

        // Build linear alpha feather on left and right edges via smoothstep gradients
        let leftGrad = CIFilter.linearGradient()
        leftGrad.point0 = CGPoint(x: rect.minX, y: rect.midY)
        leftGrad.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        leftGrad.point1 = CGPoint(x: rect.minX + featherW, y: rect.midY)
        leftGrad.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)

        let rightGrad = CIFilter.linearGradient()
        rightGrad.point0 = CGPoint(x: rect.maxX, y: rect.midY)
        rightGrad.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        rightGrad.point1 = CGPoint(x: rect.maxX - featherW, y: rect.midY)
        rightGrad.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)

        guard let leftMask = leftGrad.outputImage?.cropped(to: rect),
              let rightMask = rightGrad.outputImage?.cropped(to: rect) else {
            return image
        }

        let mult = CIFilter.multiplyCompositing()
        mult.inputImage = leftMask
        mult.backgroundImage = rightMask
        guard let combinedMask = mult.outputImage?.cropped(to: rect) else { return image }

        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = image
        blend.backgroundImage = CIImage(color: .clear).cropped(to: rect)
        blend.maskImage = combinedMask
        return blend.outputImage?.cropped(to: rect) ?? image
    }

    private static func lanczosScale(_ image: CIImage, scale: CGFloat) -> CIImage {
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(scale)
        filter.aspectRatio = 1.0
        guard let out = filter.outputImage else { return image }
        // Normalize origin to (0, 0)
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

        // Boost luminance slightly so dark photos still yield a crisp luminous UI accent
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

// MARK: - ccNC Hub Wallpaper Studio Sheet (1920×720 Neural Engine Resizer)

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

    @State private var fitMode: CCNCWallpaperFitMode = .neuralCrop
    @State private var alignment: CCNCSubjectAlignment = .left
    @State private var panX: Double = 0.0
    @State private var panY: Double = 0.0
    @State private var zoom: Double = 1.0
    @State private var dimmer: Double = 0.14
    @State private var vignette: Double = 0.35
    @State private var blurRadius: Double = 32.0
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
                        headerCard
                        live1920x720PreviewCard
                        photoPickerCard

                        if sourceImage != nil {
                            fitModeCard
                            fineTuneCard
                            actionButtonsCard
                        }
                    }
                    .padding(16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("ccNC Hub Studio · 1920×720")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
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
        "\(fitMode.rawValue)|\(alignment.rawValue)|\(Int(panX * 100))|\(Int(panY * 100))|\(Int(zoom * 100))|\(Int(dimmer * 100))|\(Int(vignette * 100))|\(Int(blurRadius))"
    }

    // MARK: - Cards

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(accentColor.opacity(0.18)).frame(width: 44, height: 44)
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(accentColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("APPLE NEURAL ENGINE · 8:3 ULTRAWIDE")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(accentColor)
                Text("Smart-fits any photo to exact 1920×720 for ccNC Hub & syncs your iPhone Duo theme.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.06)
    }

    private var live1920x720PreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("1920 × 720 CCNC HUB PREVIEW", systemImage: "rectangle.ratio.16.to.9")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.62))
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

            // Exact 8:3 ultrawide live preview container
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.65))

                if let rendered = renderedImage {
                    Image(uiImage: rendered)
                        .resizable()
                        .aspectRatio(1920.0 / 720.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 28, weight: .ultraLight))
                            .foregroundStyle(.white.opacity(0.45))
                        Text("Choose a photo to fit to 1920×720")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                // Optional IONIQ 6 ccNC Hub overlay preview (left clock + right 1A Velvet Satin car)
                if showCarOverlay && renderedImage != nil {
                    GeometryReader { geo in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("4:20")
                                    .font(.system(size: max(18, geo.size.height * 0.24), weight: .ultraLight, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.92))
                                Text("IONIQ 6 · ccNC Hub")
                                    .font(.system(size: max(8, geo.size.height * 0.08), weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                            .padding(.leading, geo.size.width * 0.05)

                            Spacer()

                            if let carImg = CarTurntableAssetStore.shared.baseFrameImage(frame: 18) {
                                Image(uiImage: carImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(height: geo.size.height * 0.78)
                                    .padding(.trailing, geo.size.width * 0.03)
                                    .shadow(color: .black.opacity(0.6), radius: 10, y: 6)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .allowsHitTesting(false)
                }

                if isProcessing {
                    ZStack {
                        Color.black.opacity(0.45)
                        ProgressView()
                            .tint(.white)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .aspectRatio(1920.0 / 720.0, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9)
            )

            Toggle("Preview with IONIQ 6 & ccNC Clock Overlay", isOn: $showCarOverlay)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.82))
                .tint(accentColor)
            // 4. Push exact 1920x720 wallpaper wirelessly to IONIQ 6 ccNC Hub over CarPlay Wi-Fi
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
                .padding(.vertical, 12)
                .background(DuoGlassPalette.velvetCrimson.opacity(0.26), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DuoGlassPalette.velvetBright.opacity(0.55), lineWidth: 0.85))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil || isPushingToCar)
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
                Text("NEURAL FIT MODE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                if analysis?.hasSubjectMask == true {
                    Text("SUBJECT DETECTED")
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

            if fitMode != .neuralCrop {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SUBJECT POSITION (KEEP CLEAR OF CAR ON RIGHT)")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(1.0)
                        .foregroundStyle(.white.opacity(0.55))
                    Picker("Alignment", selection: $alignment) {
                        ForEach(CCNCSubjectAlignment.allCases) { pos in
                            Text(pos.rawValue).tag(pos)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.045)
    }

    private var fineTuneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FRAMING & CCNC POLISH")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button("Reset") {
                    panX = 0
                    panY = 0
                    zoom = 1.0
                    dimmer = 0.14
                    vignette = 0.35
                    blurRadius = 32.0
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accentColor)
            }

            studioSlider(label: "Zoom", value: $zoom, range: fitMode == .neuralCrop ? 1.0...2.8 : 0.8...1.8, format: "%.2f×")
            studioSlider(label: "Pan Left / Right", value: $panX, range: -1.0...1.0, format: "%+.0f%%", multiplier: 100)
            studioSlider(label: "Pan Up / Down", value: $panY, range: -1.0...1.0, format: "%+.0f%%", multiplier: 100)
            studioSlider(label: "OLED Text Dimmer", value: $dimmer, range: 0.0...0.55, format: "%.0f%%", multiplier: 100)
            studioSlider(label: "Edge Vignette", value: $vignette, range: 0.0...1.0, format: "%.0f%%", multiplier: 100)
            if fitMode != .neuralCrop {
                studioSlider(label: "Ambient Wing Blur", value: $blurRadius, range: 12.0...65.0, format: "%.0f px")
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

            // 1. Save exact 1920x720 JPEG to Photos
            Button {
                saveToPhotos()
            } label: {
                Label("Save 1920×720 to Photos (for ccNC Hub)", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(DuoGlassPalette.emerald.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DuoGlassPalette.emerald.opacity(0.58), lineWidth: 0.9))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil)

            // 2. Share / Save to Files (AirDrop or USB for ccNC Hub Theme Pack)
            if let url = exportURL {
                ShareLink(item: CCNCExportFile(url: url), preview: SharePreview("ccNC Hub Wallpaper (1920×720)")) {
                    Label("Export 1920×720 JPEG to Files / AirDrop", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                        .foregroundStyle(.white)
                }
            }

            // 3. Apply directly to iPhone Duo App + Clear-Glass Widgets
            Button {
                applyToDuoAppAndWidgets()
            } label: {
                Label("Apply to iPhone Duo App & Widgets Now", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accentColor.opacity(0.55), lineWidth: 0.85))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil)
            // 4. Push exact 1920x720 wallpaper wirelessly to IONIQ 6 ccNC Hub over CarPlay Wi-Fi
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
                .padding(.vertical, 12)
                .background(DuoGlassPalette.velvetCrimson.opacity(0.26), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DuoGlassPalette.velvetBright.opacity(0.55), lineWidth: 0.85))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(renderedImage == nil || isPushingToCar)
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
            zoom = 1.0
            // Automatically pick Ambient Extend if user chose a tall portrait photo!
            if result.0.size.height > result.0.size.width * 1.1 {
                fitMode = result.1.hasSubjectMask ? .subjectPop : .ambientExtend
            } else {
                fitMode = .neuralCrop
            }
            scheduleRender()
        }
    }

    private func scheduleRender() {
        guard let src = sourceImage else { return }
        let focal = analysis?.focalPoint ?? CGPoint(x: 0.5, y: 0.5)
        let curMode = fitMode
        let curAlign = alignment
        let curPanX = CGFloat(panX)
        let curPanY = CGFloat(panY)
        let curZoom = CGFloat(zoom)
        let curDimmer = CGFloat(dimmer)
        let curVig = CGFloat(vignette)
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
                    alignment: curAlign,
                    dimmer: curDimmer,
                    vignetteStrength: curVig,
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
        statusBanner = "Saved exact 1920×720 JPEG to Photos!"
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
                statusBanner = "Connect to your IONIQ 6 Wireless CarPlay Wi-Fi to push directly, or Save to Photos above."
                onToast("Car not on Wi-Fi — saved options ready above", true)
            }
        }
    }
}
