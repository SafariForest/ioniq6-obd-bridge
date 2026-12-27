import QuartzCore
import SwiftUI
import UIKit

// MARK: - 48-Frame 1A Velvet Satin Asset Metadata & Bounded Cache

struct CarLampCrop: Sendable {
    let frame: Int
    let group: String
    let x: CGFloat
    let y: CGFloat
    let w: CGFloat
    let h: CGFloat
    let file: String
}

enum CarOpenPatchKind: String, Sendable {
    case handle = "h"
    case recess = "r"
    case panel = "p"
}

struct CarOpenPatch: Sendable {
    let frame: Int
    let part: String
    let kind: CarOpenPatchKind
    let x: CGFloat
    let y: CGFloat
    let w: CGFloat
    let h: CGFloat
    let file: String
}

/// Thread-safe bounded `NSCache` + metadata parser for the 48-frame 900x420 1A Velvet Satin IONIQ 6.
final class CarTurntableAssetStore: @unchecked Sendable {
    static let shared = CarTurntableAssetStore()

    static let canvasWidth: CGFloat = 900.0
    static let canvasHeight: CGFloat = 420.0
    static let frameCount: Int = 48

    private let cache = NSCache<NSString, UIImage>()
    private let prefetchQueue = DispatchQueue(label: "dev.ioniq6.carhome.prefetch", qos: .utility)

    let lampsByFrame: [Int: [String: CarLampCrop]]
    let openOrderByFrame: [Int: [String]]
    let openPatchesByFrame: [Int: [CarOpenPatch]]

    private init() {
        cache.countLimit = 110
        cache.totalCostLimit = 36 * 1024 * 1024 // ~36 MB ceiling

        self.lampsByFrame = Self.parseLampsMetadata()
        let parsedOpen = Self.parseOpenMetadata()
        self.openOrderByFrame = parsedOpen.orders
        self.openPatchesByFrame = parsedOpen.patches
    }

    func baseFrameImage(frame: Int) -> UIImage? {
        let idx = ((frame % Self.frameCount) + Self.frameCount) % Self.frameCount
        let file = String(format: "car_off_%02d.webp", idx)
        return loadCachedImage(subpath: "CarHome/frames/\(file)")
    }

    func lampImage(crop: CarLampCrop) -> UIImage? {
        loadCachedLampImage(subpath: "CarHome/lamps/\(crop.file)")
    }

    func openPatchImage(patch: CarOpenPatch) -> UIImage? {
        loadCachedImage(subpath: "CarHome/open/\(patch.file)")
    }

    /// Prefetches neighboring base frames so interactive 360° spinning feels instantaneous.
    func prefetchAround(frame: Int, radius: Int = 6) {
        let baseIdx = ((frame % Self.frameCount) + Self.frameCount) % Self.frameCount
        prefetchQueue.async { [weak self] in
            guard let self else { return }
            for offset in 1...radius {
                for dir in [-1, 1] {
                    let f = ((baseIdx + offset * dir) % Self.frameCount + Self.frameCount) % Self.frameCount
                    let file = String(format: "car_off_%02d.webp", f)
                    _ = self.loadCachedImage(subpath: "CarHome/frames/\(file)")
                }
            }
        }
    }

    private func loadCachedImage(subpath: String) -> UIImage? {
        let key = subpath as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let url = BundledResourceResolver.url(subpath: subpath),
              let img = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
        cache.setObject(img, forKey: key, cost: max(cost, 1))
        return img
    }

    private func loadCachedLampImage(subpath: String) -> UIImage? {
        let key = ("lamp_alpha::" + subpath) as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let url = BundledResourceResolver.url(subpath: subpath),
              let raw = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        let processed = Self.stripBlackToAlpha(raw)
        let cost = Int(processed.size.width * processed.size.height * processed.scale * processed.scale * 4)
        cache.setObject(processed, forKey: key, cost: max(cost, 1))
        return processed
    }

    /// Converts opaque black-background lamp WebP crops into clean alpha-transparent
    /// RGBA glow sprites so pure black pixels have `alpha = 0` and can never render
    /// as a dark rectangle over the car in SwiftUI.
    private static func stripBlackToAlpha(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return image }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let totalBytes = pixels.count
        var i = 0
        while i < totalBytes {
            let r = pixels[i]
            let g = pixels[i + 1]
            let b = pixels[i + 2]
            let m = max(r, max(g, b))
            if m <= 4 {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            } else {
                pixels[i + 3] = m
            }
            i += 4
        }

        guard let outCG = ctx.makeImage() else { return image }
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    // MARK: - Metadata Parsers

    private static func parseLampsMetadata() -> [Int: [String: CarLampCrop]] {
        guard let url = BundledResourceResolver.url(subpath: "CarHome/lamps/lamps.txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        var result: [Int: [String: CarLampCrop]] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("lamp ") else { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            // lamp <frame> <group> <x> <y> <w> <h> <file>
            guard parts.count >= 8,
                  let frame = Int(parts[1]),
                  let x = Double(parts[3]),
                  let y = Double(parts[4]),
                  let w = Double(parts[5]),
                  let h = Double(parts[6]) else { continue }
            let group = String(parts[2])
            let file = String(parts[7])
            let crop = CarLampCrop(
                frame: frame,
                group: group,
                x: CGFloat(x),
                y: CGFloat(y),
                w: CGFloat(w),
                h: CGFloat(h),
                file: file
            )
            result[frame, default: [:]][group] = crop
        }
        return result
    }

    private static func parseOpenMetadata() -> (orders: [Int: [String]], patches: [Int: [CarOpenPatch]]) {
        guard let url = BundledResourceResolver.url(subpath: "CarHome/open/open.txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ([:], [:])
        }
        var orders: [Int: [String]] = [:]
        var patches: [Int: [CarOpenPatch]] = [:]

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("order ") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 3, let frame = Int(parts[1]) else { continue }
                orders[frame] = parts.dropFirst(2).map(String.init)
            } else if line.hasPrefix("patch ") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                // patch <frame> <part> <r|p|h> <x> <y> <w> <h> <file>
                guard parts.count >= 9,
                      let frame = Int(parts[1]),
                      let kind = CarOpenPatchKind(rawValue: String(parts[3])),
                      let x = Double(parts[4]),
                      let y = Double(parts[5]),
                      let w = Double(parts[6]),
                      let h = Double(parts[7]) else { continue }
                let patch = CarOpenPatch(
                    frame: frame,
                    part: String(parts[2]),
                    kind: kind,
                    x: CGFloat(x),
                    y: CGFloat(y),
                    w: CGFloat(w),
                    h: CGFloat(h),
                    file: String(parts[8])
                )
                patches[frame, default: []].append(patch)
            }
        }
        return (orders, patches)
    }
}

// MARK: - 120Hz ProMotion Turntable Physics & Auto-Spin Controller

/// Weak-referencing `NSObject` proxy for `CADisplayLink` so `TurntablePhysicsController`
/// avoids retain cycles and works cleanly under Swift 5.9 and strict Swift 6 concurrency.
private final class DisplayLinkProxy: NSObject {
    var onTick: ((CFTimeInterval) -> Void)?

    @objc func tick(_ link: CADisplayLink) {
        onTick?(link.timestamp)
    }
}

private final class DisplayLinkHolder: @unchecked Sendable {
    var link: CADisplayLink?

    deinit {
        link?.invalidate()
    }
}

/// Drives smooth horizontal drag inertia, shortest-arc ease-out targeting, smart door-opening
/// viewpoint choreography, Fold -> Unfold showcase spin (`12 -> 18` + Amber DRL wake pulse),
/// and pauses its `CADisplayLink` whenever completely settled (0% idle CPU/battery).
@MainActor
final class TurntablePhysicsController: ObservableObject {
    static let heroFrame: Double = 18.0
    static let rightSideFrame: Double = 6.0
    static let trunkFrame: Double = 30.0
    static let frameCount: Double = 48.0

    @Published private(set) var currentFrame: Double = TurntablePhysicsController.heroFrame
    @Published private(set) var wakePulseOpacity: Double = 0.0
    @Published private(set) var blinkPhaseOn: Bool = true
    @Published private(set) var manualSpinPausedAuto: Bool = false

    private var velocityFramesPerSec: Double = 0.0
    private var targetFrame: Double? = nil
    private var isDragging: Bool = false
    private var dragStartFrame: Double = TurntablePhysicsController.heroFrame

    // Smart auto-spin alternate viewpoints (when 2 opposite openings are open)
    private var alternateTargets: [Double] = []
    private var alternateIndex: Int = 0
    private var lastAlternateSwitchTime: CFTimeInterval = 0
    private var lastDoorSignature: String = ""

    // Wake pulse & preview hazard blinker
    private var wakePulseStartTime: CFTimeInterval? = nil
    private var blinkingEnabled: Bool = false
    private var lastBlinkToggle: CFTimeInterval = 0

    private let linkHolder = DisplayLinkHolder()
    private let linkProxy = DisplayLinkProxy()
    private var lastTimestamp: CFTimeInterval = 0

    var displayFrameIndex: Int {
        let rounded = Int(currentFrame.rounded())
        return ((rounded % 48) + 48) % 48
    }

    init() {
        CarTurntableAssetStore.shared.prefetchAround(frame: Int(Self.heroFrame), radius: 8)
        linkProxy.onTick = { [weak self] timestamp in
            Task { @MainActor [weak self] in
                self?.handleTick(timestamp: timestamp)
            }
        }
    }

    func stop() {
        linkHolder.link?.invalidate()
        linkHolder.link = nil
    }

    func setBlinkingActive(_ active: Bool) {
        blinkingEnabled = active
        if !active {
            blinkPhaseOn = true
        }
        updateDisplayLinkState()
    }

    // MARK: - Drag Gesture Physics

    func beginOrUpdateDrag(translationX: CGFloat, viewWidth: CGFloat) {
        if !isDragging {
            isDragging = true
            dragStartFrame = currentFrame
            velocityFramesPerSec = 0
            targetFrame = nil
            manualSpinPausedAuto = true
            alternateTargets = []
        }
        let width = max(viewWidth, 160)
        // Full-width drag rotates ~34 frames (~255 degrees) for tactile Porsche/Lucid feel
        let deltaFrames = -Double(translationX / width) * 34.0
        currentFrame = Self.wrap(dragStartFrame + deltaFrames)
        CarTurntableAssetStore.shared.prefetchAround(frame: displayFrameIndex, radius: 5)
    }

    func endDrag(predictedTranslationX: CGFloat, actualTranslationX: CGFloat, viewWidth: CGFloat) {
        isDragging = false
        let width = max(viewWidth, 160)
        let extraX = predictedTranslationX - actualTranslationX
        // Convert predicted fling distance into initial angular velocity (frames/sec)
        let v = -Double(extraX / width) * 34.0 * 3.1
        velocityFramesPerSec = max(-55.0, min(55.0, v))
        if abs(velocityFramesPerSec) < 0.8 {
            velocityFramesPerSec = 0
        }
        updateDisplayLinkState()
    }

    // MARK: - Smart Door Auto-Spin Choreography

    func syncOpenParts(doorFL: Bool, doorFR: Bool, doorRL: Bool, doorRR: Bool, trunkOpen: Bool) {
        let sig = "\(doorFL ? 1 : 0)\(doorFR ? 1 : 0)\(doorRL ? 1 : 0)\(doorRR ? 1 : 0)\(trunkOpen ? 1 : 0)"
        guard sig != lastDoorSignature else { return }
        lastDoorSignature = sig

        // Fresh door state change resumes smart auto-spin
        manualSpinPausedAuto = false
        velocityFramesPerSec = 0

        var openList: [String] = []
        if doorFL { openList.append("fl") }
        if doorFR { openList.append("fr") }
        if doorRL { openList.append("rl") }
        if doorRR { openList.append("rr") }
        if trunkOpen { openList.append("trunk") }

        alternateTargets = []
        alternateIndex = 0

        switch openList.count {
        case 0:
            spinTo(Self.heroFrame)
        case 1:
            let part = openList[0]
            spinTo(Self.idealFrame(for: part))
        case 2:
            let f1 = Self.idealFrame(for: openList[0])
            let f2 = Self.idealFrame(for: openList[1])
            if abs(f1 - f2) > 1.0 {
                // Opposite / distinct viewpoints: alternate smoothly every ~3.2s
                alternateTargets = [f1, f2]
                alternateIndex = 0
                lastAlternateSwitchTime = CACurrentMediaTime()
                spinTo(f1)
            } else {
                spinTo(f1)
            }
        default:
            // >2 doors open: return to Hero 18
            spinTo(Self.heroFrame)
        }
    }

    /// Triggers Fold -> Unfold showcase spin (`12 -> 18`) with a brief Amber DRL wake pulse.
    func triggerUnfoldShowcaseSpin() {
        manualSpinPausedAuto = false
        velocityFramesPerSec = 0
        currentFrame = 12.0
        targetFrame = Self.heroFrame
        wakePulseStartTime = CACurrentMediaTime()
        wakePulseOpacity = 0.95
        CarTurntableAssetStore.shared.prefetchAround(frame: 15, radius: 8)
        updateDisplayLinkState()
    }

    /// Triggers a brief Amber DRL / hazard wake flash (e.g. when user taps Lights orb).
    func triggerLampFlashPulse() {
        wakePulseStartTime = CACurrentMediaTime()
        wakePulseOpacity = 1.0
        updateDisplayLinkState()
    }

    func resetToHero() {
        manualSpinPausedAuto = false
        alternateTargets = []
        velocityFramesPerSec = 0
        spinTo(Self.heroFrame)
    }

    func spinTo(_ frame: Double) {
        targetFrame = Self.wrap(frame)
        updateDisplayLinkState()
    }

    // MARK: - CADisplayLink Loop

    private var needsTick: Bool {
        abs(velocityFramesPerSec) > 0.08
            || targetFrame != nil
            || !alternateTargets.isEmpty
            || wakePulseStartTime != nil
            || blinkingEnabled
    }

    private func updateDisplayLinkState() {
        if needsTick {
            if linkHolder.link == nil {
                let link = CADisplayLink(target: linkProxy, selector: #selector(DisplayLinkProxy.tick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
                link.add(to: .main, forMode: .common)
                linkHolder.link = link
                lastTimestamp = CACurrentMediaTime()
            } else if linkHolder.link?.isPaused == true {
                lastTimestamp = CACurrentMediaTime()
                linkHolder.link?.isPaused = false
            }
        } else {
            linkHolder.link?.isPaused = true
        }
    }

    private func handleTick(timestamp now: CFTimeInterval) {
        let dt = min(max(now - lastTimestamp, 1.0 / 120.0), 0.05)
        lastTimestamp = now

        // 1. Drag inertia decay
        if !isDragging && abs(velocityFramesPerSec) > 0.08 {
            currentFrame = Self.wrap(currentFrame + velocityFramesPerSec * dt)
            // Exponential damping (~92% per 1/60s -> natural heavy turntable coast)
            velocityFramesPerSec *= pow(0.06, dt)
            if abs(velocityFramesPerSec) <= 0.15 {
                velocityFramesPerSec = 0
                currentFrame = Self.wrap(currentFrame.rounded())
            }
            CarTurntableAssetStore.shared.prefetchAround(frame: displayFrameIndex, radius: 5)
        }

        // 2. Smooth shortest-arc ease-out toward targetFrame
        if !isDragging, let target = targetFrame {
            let diff = Self.shortestArcDelta(from: currentFrame, to: target)
            if abs(diff) < 0.08 {
                currentFrame = Self.wrap(target)
                targetFrame = nil
            } else {
                // Smooth critically damped step
                let step = diff * min(1.0, dt * 6.8)
                currentFrame = Self.wrap(currentFrame + step)
                CarTurntableAssetStore.shared.prefetchAround(frame: displayFrameIndex, radius: 4)
            }
        }

        // 3. Alternating 2 opposite open doors every ~3.2s
        if !isDragging && !manualSpinPausedAuto && alternateTargets.count == 2 {
            if now - lastAlternateSwitchTime >= 3.2 {
                lastAlternateSwitchTime = now
                alternateIndex = (alternateIndex + 1) % 2
                targetFrame = alternateTargets[alternateIndex]
            }
        }

        // 4. Amber DRL Wake Pulse envelope (~1.05s total)
        if let start = wakePulseStartTime {
            let elapsed = now - start
            if elapsed < 0.18 {
                wakePulseOpacity = elapsed / 0.18
            } else if elapsed < 0.45 {
                wakePulseOpacity = 1.0
            } else if elapsed < 1.05 {
                let t = (elapsed - 0.45) / 0.60
                wakePulseOpacity = max(0.0, 1.0 - t * t)
            } else {
                wakePulseOpacity = 0.0
                wakePulseStartTime = nil
            }
        }

        // 5. Turn / Hazard blinker (~1.4 Hz)
        if blinkingEnabled && (now - lastBlinkToggle >= 0.36) {
            lastBlinkToggle = now
            blinkPhaseOn.toggle()
        }

        if !needsTick {
            linkHolder.link?.isPaused = true
        }
    }

    private static func idealFrame(for part: String) -> Double {
        switch part {
        case "fr", "rr": return rightSideFrame
        case "trunk": return trunkFrame
        default: return heroFrame
        }
    }

    private static func wrap(_ frame: Double) -> Double {
        let m = frame.truncatingRemainder(dividingBy: frameCount)
        return m < 0 ? m + frameCount : m
    }

    private static func shortestArcDelta(from: Double, to: Double) -> Double {
        var diff = wrap(to) - wrap(from)
        if diff > frameCount * 0.5 { diff -= frameCount }
        if diff < -frameCount * 0.5 { diff += frameCount }
        return diff
    }
}

// MARK: - Interactive 48-Frame 360° Car Turntable View

struct CarTurntableView: View {
    let snapshot: VehicleSnapshot
    let unfoldSpinToken: Int
    let lampPulseToken: Int
    let accentColor: Color
    var onHint: ((String) -> Void)? = nil

    @StateObject private var physics = TurntablePhysicsController()
    @State private var localLampPreviewMode: Int = 0 // 0: Off, 1: DRL+Tail, 2: Night+Hazards

    private let assets = CarTurntableAssetStore.shared

    private var hasAnyOpenDoorOrTrunk: Bool {
        snapshot.doorFL || snapshot.doorFR || snapshot.doorRL || snapshot.doorRR || snapshot.trunkOpen
    }

    private var needsEvenOpenAlignment: Bool {
        hasAnyOpenDoorOrTrunk || !snapshot.locked
    }

    /// Snaps to even frame whenever open-door or pop-out handle patches are active so
    /// base `car_off_NN.webp` and `NN_<part>_<r|p|h>.webp` align pixel-for-pixel.
    private var effectiveFrame: Int {
        let raw = physics.displayFrameIndex
        return needsEvenOpenAlignment ? ((raw / 2) * 2) % 48 : raw
    }

    private var openPartsSet: Set<String> {
        var s = Set<String>()
        if snapshot.doorFL { s.insert("fl") }
        if snapshot.doorFR { s.insert("fr") }
        if snapshot.doorRL { s.insert("rl") }
        if snapshot.doorRR { s.insert("rr") }
        if snapshot.trunkOpen { s.insert("trunk") }
        return s
    }

    var body: some View {
        GeometryReader { geo in
            let containerW = geo.size.width
            let containerH = geo.size.height
            let aspect = CarTurntableAssetStore.canvasWidth / CarTurntableAssetStore.canvasHeight
            let fittedW = min(containerW, containerH * aspect)
            let fittedH = fittedW / aspect
            let scaleX = fittedW / CarTurntableAssetStore.canvasWidth
            let scaleY = fittedH / CarTurntableAssetStore.canvasHeight

            ZStack {
                // Subtle Lucid/Porsche elliptical glass pedestal ring under the IONIQ 6
                pedestalRing(width: fittedW, height: fittedH)
                    .offset(y: fittedH * 0.34)

                // Exact 900x420 single-pass compositing stage (eliminates black boxes on lamp screen blend!)
                Group {
                    if let baseImage = assets.baseFrameImage(frame: effectiveFrame) {
                        let handles = !snapshot.locked ? handlePatches(for: effectiveFrame) : []
                        let openPatches = hasAnyOpenDoorOrTrunk ? orderedOpenPatches(for: effectiveFrame) : []
                        let lamps = activeLampLayers(for: effectiveFrame)

                        Canvas { ctx, size in
                            // 1. Base 1A Velvet Satin Red 48-frame body
                            ctx.draw(Image(uiImage: baseImage), in: CGRect(origin: .zero, size: size))

                            // 2. Pop-out flush handles (unlocked & closed doors)
                            for patch in handles {
                                if let img = assets.openPatchImage(patch: patch) {
                                    let rect = CGRect(
                                        x: patch.x * scaleX,
                                        y: patch.y * scaleY,
                                        width: patch.w * scaleX,
                                        height: patch.h * scaleY
                                    )
                                    ctx.draw(Image(uiImage: img), in: rect)
                                }
                            }

                            // 3. Compositional Open Doors & Trunk in back-to-front painter's order
                            for patch in openPatches {
                                if let img = assets.openPatchImage(patch: patch) {
                                    let rect = CGRect(
                                        x: patch.x * scaleX,
                                        y: patch.y * scaleY,
                                        width: patch.w * scaleX,
                                        height: patch.h * scaleY
                                    )
                                    ctx.draw(Image(uiImage: img), in: rect)
                                }
                            }

                            // 4. Live US-Spec Photorealistic OBD Lamps (alpha-stripped + .screen blend inside single Canvas)
                            for layer in lamps {
                                if let img = assets.lampImage(crop: layer.crop) {
                                    var lampCtx = ctx
                                    lampCtx.blendMode = .screen
                                    lampCtx.opacity = layer.opacity
                                    let rect = CGRect(
                                        x: layer.crop.x * scaleX,
                                        y: layer.crop.y * scaleY,
                                        width: layer.crop.w * scaleX,
                                        height: layer.crop.h * scaleY
                                    )
                                    lampCtx.draw(Image(uiImage: img), in: rect)
                                }
                            }
                        }
                        .frame(width: fittedW, height: fittedH)
                    } else {
                        fallbackCarSilhouette(width: fittedW, height: fittedH)
                    }
                }
                .shadow(color: Color.black.opacity(0.65), radius: 22, x: 0, y: 16)
            }
            .frame(width: containerW, height: containerH)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        physics.beginOrUpdateDrag(
                            translationX: value.translation.width,
                            viewWidth: containerW
                        )
                    }
                    .onEnded { value in
                        physics.endDrag(
                            predictedTranslationX: value.predictedEndTranslation.width,
                            actualTranslationX: value.translation.width,
                            viewWidth: containerW
                        )
                    }
            )
            .onTapGesture {
                handleCarTap()
            }
        }
        .onAppear {
            physics.syncOpenParts(
                doorFL: snapshot.doorFL,
                doorFR: snapshot.doorFR,
                doorRL: snapshot.doorRL,
                doorRR: snapshot.doorRR,
                trunkOpen: snapshot.trunkOpen
            )
            updateBlinkingState()
        }
        .onDisappear {
            physics.stop()
        }
        .onChange(of: doorChangeSignature) { _ in
            physics.syncOpenParts(
                doorFL: snapshot.doorFL,
                doorFR: snapshot.doorFR,
                doorRL: snapshot.doorRL,
                doorRR: snapshot.doorRR,
                trunkOpen: snapshot.trunkOpen
            )
        }
        .onChange(of: unfoldSpinToken) { _ in
            physics.triggerUnfoldShowcaseSpin()
        }
        .onChange(of: lampPulseToken) { _ in
            physics.triggerLampFlashPulse()
        }
        .onChange(of: snapshot.dongleConnected) { connected in
            if connected {
                localLampPreviewMode = 0
            }
            updateBlinkingState()
        }
        .onChange(of: localLampPreviewMode) { _ in
            updateBlinkingState()
        }
    }

    private var doorChangeSignature: String {
        "\(snapshot.doorFL)\(snapshot.doorFR)\(snapshot.doorRL)\(snapshot.doorRR)\(snapshot.trunkOpen)"
    }

    private func updateBlinkingState() {
        let shouldBlink = !snapshot.dongleConnected && localLampPreviewMode == 2
        physics.setBlinkingActive(shouldBlink)
    }

    private func handleCarTap() {
        let haptic = UIImpactFeedbackGenerator(style: .light)
        haptic.impactOccurred()

        // If spun away from Hero 18, gently return to Hero 18
        if abs(physics.displayFrameIndex - Int(TurntablePhysicsController.heroFrame)) > 2 && !hasAnyOpenDoorOrTrunk {
            physics.resetToHero()
            onHint?("Centered to Hero 3/4 View")
            return
        }

        // When OBD is offline, tapping cycles local US-spec photorealistic lamp preview!
        if !snapshot.dongleConnected {
            localLampPreviewMode = (localLampPreviewMode + 1) % 3
            switch localLampPreviewMode {
            case 1:
                onHint?("Lamp Preview: DRL + Parametric Tail")
            case 2:
                onHint?("Lamp Preview: Low Beam + Hazards")
            default:
                onHint?("Lamp Preview: Off")
            }
        } else {
            physics.resetToHero()
            onHint?("Hero 3/4 View")
        }
    }

    // MARK: - Pedestal & Layer Builders

    private func pedestalRing(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            // Soft dark floor shadow beneath tires
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.black.opacity(0.82),
                            Color.black.opacity(0.32),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: width * 0.44
                    )
                )
                .frame(width: width * 0.86, height: height * 0.30)

            // Crisp hairline Liquid Glass turntable ring
            Ellipse()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.05),
                            accentColor.opacity(0.38),
                            DuoGlassPalette.velvetBright.opacity(0.30),
                            Color.white.opacity(0.06)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 1.15
                )
                .frame(width: width * 0.90, height: height * 0.32)
                .blur(radius: 0.4)

            // Inner faint specular ring
            Ellipse()
                .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
                .frame(width: width * 0.72, height: height * 0.22)
        }
        .allowsHitTesting(false)
    }

    private func handlePatches(for frame: Int) -> [CarOpenPatch] {
        guard let all = assets.openPatchesByFrame[frame] else { return [] }
        let open = openPartsSet
        return all.filter { $0.kind == .handle && !open.contains($0.part) }
    }

    private func orderedOpenPatches(for frame: Int) -> [CarOpenPatch] {
        guard let all = assets.openPatchesByFrame[frame] else { return [] }
        let open = openPartsSet
        guard !open.isEmpty else { return [] }

        let order = assets.openOrderByFrame[frame] ?? ["fl", "rl", "trunk", "rr", "fr"]
        var ordered: [CarOpenPatch] = []
        for part in order where open.contains(part) {
            if let recess = all.first(where: { $0.part == part && $0.kind == .recess }) {
                ordered.append(recess)
            }
            if let panel = all.first(where: { $0.part == part && $0.kind == .panel }) {
                ordered.append(panel)
            }
        }
        return ordered
    }

    private struct ActiveLampLayer {
        let id: String
        let crop: CarLampCrop
        let opacity: Double
    }

    private func activeLampLayers(for frame: Int) -> [ActiveLampLayer] {
        guard let frameLamps = assets.lampsByFrame[frame] else { return [] }
        var layers: [ActiveLampLayer] = []
        var addedGroups = Set<String>()

        func add(_ group: String, opacity: Double = 1.0) {
            guard opacity > 0.01, !addedGroups.contains(group), let crop = frameLamps[group] else { return }
            addedGroups.insert(group)
            layers.append(ActiveLampLayer(id: "\(frame)_\(group)", crop: crop, opacity: opacity))
        }

        if snapshot.dongleConnected {
            let l = snapshot.lamps
            let lowOn = (l.lowBeam == true)
                || (l.lowBeam == nil && l.lowBeamFromHeadFallback && l.headlampsOn == true)
            let highOn = (l.highBeam == true)
            let posOn = (l.position == true) || lowOn || highOn
            let brakeOn = (l.brake == true) || (l.brakeSw == true)
            let turnLOn = (l.turnL == true) || (l.hazards == true)
            let turnROn = (l.turnR == true) || (l.hazards == true)

            // Only illuminate DRL when parking/headlamps are active or car is actively driving
            let drlActive = posOn || lowOn || highOn || (snapshot.powerKw.map { abs($0) > 1.2 } ?? false)
            if drlActive { add("drl", opacity: 0.92) }
            if posOn { add("tail", opacity: 0.95) }
            if lowOn { add("low", opacity: 1.0) }
            if highOn { add("high", opacity: 1.0) }
            if brakeOn { add("brake", opacity: 1.0) }
            if turnLOn {
                add("turnL", opacity: 1.0)
                add("turnL_rear", opacity: 1.0)
            }
            if turnROn {
                add("turnR", opacity: 1.0)
                add("turnR_rear", opacity: 1.0)
            }
        } else {
            // Optional local preview mode when OBD is offline
            if localLampPreviewMode == 1 {
                add("drl", opacity: 0.95)
                add("tail", opacity: 0.92)
            } else if localLampPreviewMode == 2 {
                add("drl", opacity: 1.0)
                add("low", opacity: 0.95)
                add("tail", opacity: 0.95)
                if physics.blinkPhaseOn {
                    add("turnL", opacity: 0.95)
                    add("turnR", opacity: 0.95)
                    add("turnL_rear", opacity: 0.95)
                    add("turnR_rear", opacity: 0.95)
                }
            }
        }

        // Brief subtle Amber DRL / Welcome Wake pulse on Fold -> Unfold or Lights orb tap
        if physics.wakePulseOpacity > 0.01 {
            let p = physics.wakePulseOpacity
            add("drl", opacity: p * 0.95)
            add("turnL", opacity: p * 0.72)
            add("turnR", opacity: p * 0.72)
            add("tail", opacity: p * 0.65)
        }

        return layers
    }

    private func fallbackCarSilhouette(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "car.side.fill")
                .font(.system(size: min(width, height) * 0.36, weight: .ultraLight))
                .foregroundStyle(DuoGlassPalette.velvetBright)
            Text("IONIQ 6 · 1A Velvet Satin")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
        }
        .frame(width: width, height: height)
    }
}
