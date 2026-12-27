import Accelerate
import AVFoundation
import Combine
import Foundation
import os

// MARK: - 2023 IONIQ 6 SEL Stock 6-Speaker Target Curves & Models

/// Acoustic target curves tailored specifically for the 2023 Hyundai IONIQ 6 SEL
/// stock 6-speaker cabin acoustics (4 door woofers + 2 A-pillar tweeters).
public enum CabinEQTargetCurve: String, CaseIterable, Identifiable, Sendable {
    case harmanAuto = "harman_auto"
    case selWarmPunch = "sel_warm_punch"
    case crispVocals = "crisp_vocals"
    case studioFlat = "studio_flat"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .harmanAuto: return "Harman Auto"
        case .selWarmPunch: return "SEL Warm Punch"
        case .crispVocals: return "Crisp Vocals"
        case .studioFlat: return "Studio Flat"
        }
    }

    public var badge: String? {
        self == .harmanAuto ? "REC" : nil
    }

    public var subtitle: String {
        switch self {
        case .harmanAuto:
            return "Harman Auto Reference · Warm tight bass, clean un-muddy mids, fatigue-free highs"
        case .selWarmPunch:
            return "Extra 63–125 Hz door-woofer punch with smooth upper-mid composure for road noise"
        case .crispVocals:
            return "Forward 1–2 kHz vocal clarity and crisp acoustic detail without harsh sibilance"
        case .studioFlat:
            return "Pure 0 dB neutral in-cabin reference across all 10 ISO octave bands"
        }
    }

    /// 10-band ISO octave target offsets in dB for
    /// `[31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]` Hz.
    public var gainsDb: [Double] {
        switch self {
        case .harmanAuto:
            return [2.5, 4.0, 3.0, 1.0, 0.0, 0.0, -0.5, -1.0, -1.5, -2.5]
        case .selWarmPunch:
            return [2.5, 5.5, 3.5, 0.5, -0.5, 0.0, -0.5, -0.5, -1.0, -1.5]
        case .crispVocals:
            return [1.5, 3.0, 1.0, -0.5, 0.5, 1.5, 1.5, 0.5, 0.0, -1.0]
        case .studioFlat:
            return [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        }
    }
}

/// Measurement excitation mode for live cabin acoustic tuning.
public enum CabinEQSourceMode: String, CaseIterable, Identifiable, Sendable {
    case pinkNoise15s = "pink_noise"
    case liveMusicRTA = "live_music"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pinkNoise15s: return "Pink Noise (15s)"
        case .liveMusicRTA: return "Live Music RTA"
        }
    }

    public var icon: String {
        switch self {
        case .pinkNoise15s: return "waveform"
        case .liveMusicRTA: return "music.note"
        }
    }
}

/// Real-time acoustic guard state reported to the UI.
public enum CabinGuardStatus: Equatable, Sendable {
    case ready
    case tooQuiet
    case transientSpike
    case convergedLocked
    case micDenied
    case audioError(String)

    public var bannerText: String? {
        switch self {
        case .ready:
            return nil
        case .tooQuiet:
            return "Cabin too quiet (< -52 dBFS) · Raise CarPlay volume"
        case .transientSpike:
            return "Door slam or voice spike detected · Holding correction"
        case .convergedLocked:
            return "Cabin curve converged & locked · Compare A/B or save to User 1–4"
        case .micDenied:
            return "Microphone access denied · Enable in iOS Settings to measure cabin"
        case .audioError(let msg):
            return msg
        }
    }

    public var isWarning: Bool {
        switch self {
        case .tooQuiet, .transientSpike, .micDenied, .audioError:
            return true
        case .ready, .convergedLocked:
            return false
        }
    }
}

// MARK: - Lock-Free / Real-Time Safe Audio DSP Components

private struct SpectrumFrame: Sendable {
    let rta30Db: [Double]        // 30-band 1/3-octave smoothed levels (relative / dBFS)
    let octave10Db: [Double]     // 10-band ISO octave exponentially averaged energy (dBFS)
    let rmsDb: Double            // Instantaneous wideband mic RMS (dBFS)
    let peakDb: Double           // Instantaneous wideband mic peak (dBFS)
    let spikeDetected: Bool      // True on sudden door slam / speech transient / clip
}

/// Real-time safe band-limited Paul Kellet 7-stage Voss-McCartney pink noise generator.
/// Runs exclusively inside `AVAudioSourceNode`'s real-time audio render callback with zero allocations.
private final class PinkNoiseDSP: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var targetGain: Float = 0.0
    private var currentGain: Float = 0.0

    // Paul Kellet 7-stage pink filter states
    private var b0: Float = 0
    private var b1: Float = 0
    private var b2: Float = 0
    private var b3: Float = 0
    private var b4: Float = 0
    private var b5: Float = 0
    private var b6: Float = 0

    // 2nd-order Butterworth HPF (~24 Hz) to keep subsonic excursion off stock SEL paper woofers
    private var hpB0: Float = 0.99778
    private var hpB1: Float = -1.99556
    private var hpB2: Float = 0.99778
    private var hpA1: Float = -1.99555
    private var hpA2: Float = 0.99557
    private var hpX1: Float = 0
    private var hpX2: Float = 0
    private var hpY1: Float = 0
    private var hpY2: Float = 0

    // Gentle 1-pole LPF (~18.5 kHz) for smooth top-end rolloff
    private var lpAlpha: Float = 0.72
    private var lpY1: Float = 0

    // Smooth gain slew (~140 ms ramp) to eliminate clicks/pops through CarPlay speakers
    private var gainSlewCoeff: Float = 0.0005

    // Fast deterministic xorshift64* PRNG
    private var rngState: UInt64 = 0x5EED_C0DE_1066_ABCD

    // Calibrated linear scale so Paul Kellet pink output lands gently around -14 dBFS RMS
    private let nominalScale: Float = 0.105

    init() {
        lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func configure(sampleRate: Double) {
        let fs = max(sampleRate, 22_050.0)
        // Compute 2nd-order Butterworth HPF at 24 Hz
        let fc = 24.0
        let w0 = 2.0 * Double.pi * fc / fs
        let cosW0 = cos(w0)
        let alpha = sin(w0) / sqrt(2.0)
        let a0 = 1.0 + alpha

        let nb0 = Float(((1.0 + cosW0) * 0.5) / a0)
        let nb1 = Float(-(1.0 + cosW0) / a0)
        let nb2 = nb0
        let na1 = Float((-2.0 * cosW0) / a0)
        let na2 = Float((1.0 - alpha) / a0)

        let lpFc = min(18_500.0, fs * 0.42)
        let dt = 1.0 / fs
        let rc = 1.0 / (2.0 * Double.pi * lpFc)
        let nLpAlpha = Float(dt / (rc + dt))
        let nSlew = Float(1.0 - exp(-1.0 / (0.12 * fs)))

        os_unfair_lock_lock(lockPtr)
        hpB0 = nb0
        hpB1 = nb1
        hpB2 = nb2
        hpA1 = na1
        hpA2 = na2
        lpAlpha = nLpAlpha
        gainSlewCoeff = nSlew
        os_unfair_lock_unlock(lockPtr)
    }

    func setEnabled(_ enabled: Bool) {
        os_unfair_lock_lock(lockPtr)
        targetGain = enabled ? 1.0 : 0.0
        os_unfair_lock_unlock(lockPtr)
    }

    @inline(__always)
    private func nextWhite() -> Float {
        var x = rngState
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        rngState = x
        let mixed = x &* 0x2545_F491_4F6C_DD1D
        // Map top 24 bits to [-1.0, +1.0]
        let u = Float(mixed >> 40) * (1.0 / 8_388_608.0) - 1.0
        return u
    }

    func render(frameCount: AVAudioFrameCount, into audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        var desired: Float = 0.0
        var cHpB0: Float = 0.99778
        var cHpB1: Float = -1.99556
        var cHpB2: Float = 0.99778
        var cHpA1: Float = -1.99555
        var cHpA2: Float = 0.99557
        var cLpAlpha: Float = 0.72
        var cSlew: Float = 0.0005

        if os_unfair_lock_trylock(lockPtr) {
            desired = targetGain
            cHpB0 = hpB0
            cHpB1 = hpB1
            cHpB2 = hpB2
            cHpA1 = hpA1
            cHpA2 = hpA2
            cLpAlpha = lpAlpha
            cSlew = gainSlewCoeff
            os_unfair_lock_unlock(lockPtr)
        } else {
            desired = currentGain
        }

        let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let count = Int(frameCount)

        // Fast silence path when fully faded out
        if desired < 0.0001 && currentGain < 0.0001 {
            currentGain = 0.0
            for buf in abl {
                if let ptr = buf.mData {
                    memset(ptr, 0, Int(buf.mDataByteSize))
                }
            }
            return
        }

        for i in 0..<count {
            currentGain += (desired - currentGain) * cSlew

            let white = nextWhite()
            // Paul Kellet 7-stage Voss-McCartney pink noise approximation
            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            let rawPink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
            b6 = white * 0.115926

            // 24 Hz 2nd-order Butterworth HPF
            let hp = cHpB0 * rawPink + cHpB1 * hpX1 + cHpB2 * hpX2 - cHpA1 * hpY1 - cHpA2 * hpY2
            hpX2 = hpX1
            hpX1 = rawPink
            hpY2 = hpY1
            hpY1 = hp

            // 18.5 kHz gentle LPF
            lpY1 = lpY1 + cLpAlpha * (hp - lpY1)

            // Gentle -14 dBFS RMS target with soft-clipper protection
            let scaled = lpY1 * nominalScale * currentGain
            let outSample = tanhf(scaled * 1.15) * 0.87

            for buf in abl {
                if let data = buf.mData?.assumingMemoryBound(to: Float.self) {
                    data[i] = outSample
                }
            }
        }
    }
}

/// 4096-point Hann-windowed real FFT analyzer (`Accelerate` / `vDSP`) producing:
/// - 30-band ISO 1/3-octave RTA levels (`25 Hz ... 20 kHz`)
/// - 10-band ISO octave band levels (`31.25 Hz ... 16 kHz`) with exponential energy averaging
/// - Ambient noise-floor and transient spike detection
private final class RealTimeSpectrumDSP: @unchecked Sendable {
    static let fftSize = 4096
    static let halfSize = fftSize / 2
    static let log2n = vDSP_Length(12)

    /// 30 standard ISO 1/3-octave centers (25 Hz .. 20 kHz) for smooth RTA visualization.
    static let rta30CentersHz: [Double] = [
        25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200,
        250, 315, 400, 500, 630, 800, 1000, 1250, 1600, 2000,
        2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000
    ]

    /// 10 standard ISO octave centers matching the Gen5W EQ Engine bands.
    static let octave10CentersHz: [Double] = [
        31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0
    ]

    private let fftSetup: FFTSetup
    private let realp: UnsafeMutablePointer<Float>
    private let imagp: UnsafeMutablePointer<Float>

    private var ringBuffer: [Float]
    private var ringWriteIndex: Int = 0
    private var samplesFilled: Int = 0

    private var timeBuffer: [Float]
    private var hannWindow: [Float]
    private var windowedBuffer: [Float]
    private var magSq: [Float]

    // Exponentially averaged linear power for RTA (snappy ~30 FPS) and 10-band solver (smooth)
    private var rta30Power: [Double]
    private var octave10Power: [Double]
    private var slowRmsDb: Double = -60.0
    private var lastEmitUptime: TimeInterval = 0
    private var spikeHoldUntil: TimeInterval = 0

    init?() {
        guard let setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2)) else {
            return nil
        }
        self.fftSetup = setup
        self.realp = UnsafeMutablePointer<Float>.allocate(capacity: Self.halfSize)
        self.imagp = UnsafeMutablePointer<Float>.allocate(capacity: Self.halfSize)
        self.realp.initialize(repeating: 0, count: Self.halfSize)
        self.imagp.initialize(repeating: 0, count: Self.halfSize)

        self.ringBuffer = [Float](repeating: 0, count: Self.fftSize)
        self.timeBuffer = [Float](repeating: 0, count: Self.fftSize)
        self.hannWindow = [Float](repeating: 0, count: Self.fftSize)
        self.windowedBuffer = [Float](repeating: 0, count: Self.fftSize)
        self.magSq = [Float](repeating: 0, count: Self.halfSize)

        vDSP_hann_window(&self.hannWindow, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))

        self.rta30Power = [Double](repeating: 1e-10, count: Self.rta30CentersHz.count)
        self.octave10Power = [Double](repeating: 1e-10, count: Self.octave10CentersHz.count)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
        realp.deinitialize(count: Self.halfSize)
        realp.deallocate()
        imagp.deinitialize(count: Self.halfSize)
        imagp.deallocate()
    }

    func resetAverages() {
        for i in 0..<rta30Power.count { rta30Power[i] = 1e-10 }
        for i in 0..<octave10Power.count { octave10Power[i] = 1e-10 }
        slowRmsDb = -60.0
        spikeHoldUntil = 0
    }

    /// Ingests an incoming microphone PCM buffer and returns a throttled ~30 FPS `SpectrumFrame`.
    func process(buffer: AVAudioPCMBuffer) -> SpectrumFrame? {
        guard let channelData = buffer.floatChannelData else { return nil }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return nil }
        let samples = channelData[0]
        let sampleRate = max(buffer.format.sampleRate, 16_000.0)

        // Append samples into 4096-sample ring buffer
        let n = Self.fftSize
        var idx = ringWriteIndex
        for i in 0..<frameCount {
            ringBuffer[idx] = samples[i]
            idx += 1
            if idx == n { idx = 0 }
        }
        ringWriteIndex = idx
        samplesFilled = min(n, samplesFilled + frameCount)

        // Throttle FFT + UI publish to ~30 FPS (every 33 ms)
        let now = ProcessInfo.processInfo.systemUptime
        guard samplesFilled >= n, now - lastEmitUptime >= 0.032 else { return nil }
        lastEmitUptime = now

        // Unwrap ring buffer in chronological order into timeBuffer
        let tailCount = n - ringWriteIndex
        if tailCount > 0 {
            ringBuffer.withUnsafeBufferPointer { src in
                timeBuffer.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress!.update(from: src.baseAddress!.advanced(by: ringWriteIndex), count: tailCount)
                }
            }
        }
        if ringWriteIndex > 0 {
            ringBuffer.withUnsafeBufferPointer { src in
                timeBuffer.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress!.advanced(by: tailCount).update(from: src.baseAddress!, count: ringWriteIndex)
                }
            }
        }

        // Wideband RMS and peak in dBFS
        var rmsVal: Float = 0
        var peakVal: Float = 0
        vDSP_rmsqv(timeBuffer, 1, &rmsVal, vDSP_Length(n))
        vDSP_maxmgv(timeBuffer, 1, &peakVal, vDSP_Length(n))
        let rmsDb = 20.0 * log10(max(Double(rmsVal), 1e-6))
        let peakDb = 20.0 * log10(max(Double(peakVal), 1e-6))

        // Transient spike / door slam / talking detector
        let crestDb = peakDb - rmsDb
        let suddenJump = (rmsDb - slowRmsDb) > 8.5 && slowRmsDb > -58.0
        let hardPeak = peakDb > -1.5
        let sharpTransient = crestDb > 22.0 && rmsDb > -45.0
        if suddenJump || hardPeak || sharpTransient {
            spikeHoldUntil = now + 0.85
        }
        let spikeActive = now < spikeHoldUntil

        // Update slow RMS tracker only during non-spike frames
        if !spikeActive {
            if slowRmsDb <= -59.5 {
                slowRmsDb = rmsDb
            } else {
                slowRmsDb = 0.93 * slowRmsDb + 0.07 * rmsDb
            }
        }

        // Apply Hann window -> 4096-point real forward FFT via Accelerate vDSP
        vDSP_vmul(timeBuffer, 1, hannWindow, 1, &windowedBuffer, 1, vDSP_Length(n))

        var split = DSPSplitComplex(realp: realp, imagp: imagp)
        windowedBuffer.withUnsafeBufferPointer { ptr in
            ptr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { complexPtr in
                vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfSize))
            }
        }

        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &magSq, 1, vDSP_Length(Self.halfSize))
        // Clear packed DC/Nyquist bin 0 so low-end bands never pick up DC offset
        magSq[0] = 0

        // Normalize squared magnitudes for Hann window + vDSP_fft_zrip factor
        // Power sum across a fractional-octave band yields a flat horizontal line for pink noise!
        let binScale = 1.0 / Double(n * n)
        let binHz = sampleRate / Double(n)
        let maxBin = Double(Self.halfSize - 1)

        // 1. 30-band 1/3-octave RTA (half-bandwidth factor = 2^(1/6))
        let thirdOctFactor = pow(2.0, 1.0 / 6.0)
        var rtaOut = [Double](repeating: -90.0, count: Self.rta30CentersHz.count)
        for i in 0..<Self.rta30CentersHz.count {
            let fc = Self.rta30CentersHz[i]
            let p = integrateBandPower(
                fLow: fc / thirdOctFactor,
                fHigh: fc * thirdOctFactor,
                binHz: binHz,
                maxBin: maxBin,
                binScale: binScale
            )
            // Fast attack, smooth decay for fluid 30 FPS visualizer bars
            let alpha = (p > rta30Power[i]) ? 0.38 : 0.78
            rta30Power[i] = alpha * rta30Power[i] + (1.0 - alpha) * p
            rtaOut[i] = 10.0 * log10(max(rta30Power[i], 1e-10))
        }

        // 2. 10-band ISO octave centers (half-bandwidth factor = sqrt(2))
        let octFactor = sqrt(2.0)
        var octOut = [Double](repeating: -90.0, count: Self.octave10CentersHz.count)
        for i in 0..<Self.octave10CentersHz.count {
            let fc = Self.octave10CentersHz[i]
            let p = integrateBandPower(
                fLow: fc / octFactor,
                fHigh: fc * octFactor,
                binHz: binHz,
                maxBin: maxBin,
                binScale: binScale
            )
            // Freeze octave energy accumulator during transient spikes so door slams don't corrupt averages
            if !spikeActive {
                let alpha = 0.80
                octave10Power[i] = alpha * octave10Power[i] + (1.0 - alpha) * p
            }
            octOut[i] = 10.0 * log10(max(octave10Power[i], 1e-10))
        }

        return SpectrumFrame(
            rta30Db: rtaOut,
            octave10Db: octOut,
            rmsDb: rmsDb,
            peakDb: peakDb,
            spikeDetected: spikeActive
        )
    }

    /// Exact fractional-bin power summation across `[fLow, fHigh]`.
    /// Summing bin power (energy integration) guarantees pink noise (`-3 dB/oct` PSD)
    /// produces a perfectly flat 0 dB line across all octave and 1/3-octave bands.
    @inline(__always)
    private func integrateBandPower(
        fLow: Double,
        fHigh: Double,
        binHz: Double,
        maxBin: Double,
        binScale: Double
    ) -> Double {
        let lowF = max(1.0, fLow / binHz)
        let highF = min(maxBin, fHigh / binHz)
        guard highF > lowF else { return 1e-10 }

        let kStart = Int(floor(lowF))
        let kEnd = Int(ceil(highF))
        var sum: Double = 0.0

        for k in kStart...min(kEnd, Self.halfSize - 1) {
            let binLo = Double(k) - 0.5
            let binHi = Double(k) + 0.5
            let overlap = min(binHi, highF) - max(binLo, lowF)
            if overlap > 0 {
                sum += Double(magSq[k]) * overlap
            }
        }
        return max(sum * binScale, 1e-10)
    }
}

/// Non-actor holder so `AVAudioEngine` can always be stopped cleanly from `deinit` without Swift concurrency warnings.
private final class AudioEngineHolder: @unchecked Sendable {
    var engine: AVAudioEngine?
    var sourceNode: AVAudioSourceNode?
    var routeObserver: NSObjectProtocol?
    var interruptionObserver: NSObjectProtocol?
    let pinkDSP = PinkNoiseDSP()
    let spectrumDSP = RealTimeSpectrumDSP()

    func stopAll(deactivateSession: Bool) {
        pinkDSP.setEnabled(false)
        if let eng = engine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
            eng.reset()
        }
        engine = nil
        sourceNode = nil
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func removeObservers() {
        if let obs = routeObserver {
            NotificationCenter.default.removeObserver(obs)
            routeObserver = nil
        }
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
            interruptionObserver = nil
        }
    }

    deinit {
        removeObservers()
        stopAll(deactivateSession: false)
    }
}

// MARK: - Live iPhone Duo Microphone Auto-EQ Cabin Tuner Engine

/// Live closed-loop cabin acoustics measurement & auto-EQ solver engineered specifically
/// for the 2023 Hyundai IONIQ 6 SEL stock 6-speaker audio system talking live to `ObdReceiver`
/// (`GET/POST /api/eq`, `POST /api/eq/save`, `POST /api/eq/release` on `<HU_IP>:8765`).
@MainActor
public final class CabinAutoEQEngine: ObservableObject {
    public static let bandFrequenciesHz: [Double] = [
        31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0
    ]

    public static let bandLabels: [String] = [
        "31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"
    ]

    /// Stock SEL door-woofer protection limits
    public static let minGainDb: Double = -9.0
    public static let maxGainDb: Double = 7.5
    public static let max31HzGainDb: Double = 3.0
    public static let pinkTuneDurationSec: Double = 15.0
    public static let noiseFloorThresholdDb: Double = -52.0

    // MARK: - Published State for 30 FPS SwiftUI UI

    @Published public var targetCurve: CabinEQTargetCurve = .harmanAuto {
        didSet {
            recomputeConvergenceMetrics()
        }
    }
    @Published public var sourceMode: CabinEQSourceMode = .pinkNoise15s {
        didSet {
            if isAutoTuning {
                holder.pinkDSP.setEnabled(sourceMode == .pinkNoise15s && !isBypassed)
            }
        }
    }

    /// 30-band 1/3-octave RTA values normalized for display (`0.0 ... 1.0`).
    @Published public private(set) var rta30Normalized: [Double] = Array(repeating: 0.06, count: 30)
    /// Raw 10-band relative measured cabin response in dB (centered around 500–2000 Hz mean).
    @Published public private(set) var measuredRelative10Db: [Double] = Array(repeating: 0.0, count: 10)
    /// Active 10-band EQ curve in dB (`0.25 dB` steps, `31 Hz` strictly capped `<= +3.0 dB`).
    @Published public private(set) var eqBandsDb: [Double] = Array(repeating: 0.0, count: 10)

    @Published public private(set) var isMicRunning: Bool = false
    @Published public private(set) var isAutoTuning: Bool = false
    @Published public private(set) var isBypassed: Bool = false
    @Published public private(set) var isHeadUnitConnected: Bool = false
    @Published public private(set) var lastHttpRttMs: Int? = nil

    @Published public private(set) var convergencePct: Double = 0.0
    @Published public private(set) var rmsErrorDb: Double = 0.0
    @Published public private(set) var cabinRmsDb: Double = -72.0
    @Published public private(set) var cabinPeakDb: Double = -72.0
    @Published public private(set) var livePreampDb: Double = 0.0
    @Published public private(set) var tuneElapsedSec: Double = 0.0
    @Published public private(set) var guardStatus: CabinGuardStatus = .ready
    @Published public private(set) var lastSavedSlot: Int? = nil
    @Published public private(set) var isSavingSlot: Int? = nil

    public var isPinkNoisePlaying: Bool {
        isAutoTuning && sourceMode == .pinkNoise15s && !isBypassed
    }

    public var tuneRemainingSec: Int {
        max(0, Int(ceil(Self.pinkTuneDurationSec - tuneElapsedSec)))
    }

    public var estimatedSplText: String {
        guard isMicRunning, cabinRmsDb > -78 else { return "-- dBFS" }
        return String(format: "%.0f dBFS", cabinRmsDb)
    }

    public var peakLevelText: String {
        guard isMicRunning, cabinPeakDb > -78 else { return "-- dBFS" }
        return String(format: "%.0f dBFS", cabinPeakDb)
    }

    public var preampText: String {
        String(format: "%.2f dB", livePreampDb)
    }

    // MARK: - Private Audio, Solver & Network State

    private let hostProvider: @MainActor () -> String
    private let authTokenProvider: @MainActor () -> String
    private let httpPort: UInt16
    private let eqSession: URLSession
    private let holder = AudioEngineHolder()

    private var solverTimer: Timer?
    private var manualPushTask: Task<Void, Never>?
    private var lastRawOctave10Db: [Double] = Array(repeating: -80.0, count: 10)
    private var hasValidMeasurement: Bool = false
    private var consecutiveConvergedTicks: Int = 0
    private var tuneStartDate: Date? = nil
    private var userModifiedBands: Bool = false
    private var isShuttingDown: Bool = false
    private var hasReleasedEQ: Bool = false

    public init(
        hostProvider: @escaping @MainActor () -> String,
        authTokenProvider: @escaping @MainActor () -> String,
        httpPort: UInt16 = 8765
    ) {
        self.hostProvider = hostProvider
        self.authTokenProvider = authTokenProvider
        self.httpPort = httpPort

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.6
        cfg.timeoutIntervalForResource = 2.8
        cfg.waitsForConnectivity = false
        self.eqSession = URLSession(configuration: cfg)

        installAudioNotifications()
    }

    // MARK: - Lifecycle

    /// Probes the head unit (`GET /api/eq`) and starts the live 30 FPS calibrated measurement mic.
    public func activate() async {
        isShuttingDown = false
        hasReleasedEQ = false
        async let huCheck: Void = probeHeadUnitEQ()
        let granted = await requestMicPermission()
        await huCheck

        guard !isShuttingDown else { return }
        guard granted else {
            guardStatus = .micDenied
            isMicRunning = false
            return
        }
        startAudioEngine()
    }

    /// Stops pink noise, tears down the measurement mic cleanly, and sends `POST /api/eq/release`.
    public func shutdownAndRelease() {
        isShuttingDown = true
        stopSolverLoop(keepLockedBanner: false)
        manualPushTask?.cancel()
        manualPushTask = nil
        holder.stopAll(deactivateSession: true)
        isMicRunning = false
        isAutoTuning = false

        guard !hasReleasedEQ else { return }
        hasReleasedEQ = true

        let host = resolvedHost()
        let token = authTokenProvider()
        let port = httpPort
        let session = eqSession
        Task.detached(priority: .userInitiated) {
            guard let url = URL(string: "http://\(host):\(port)/api/eq/release") else { return }
            var req = URLRequest(url: url, timeoutInterval: 1.5)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !token.isEmpty {
                req.setValue(token, forHTTPHeaderField: "X-OBD-Token")
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = Data("{}".utf8)
            _ = try? await session.data(for: req)
        }
    }

    // MARK: - User Actions

    /// Starts or stops the live closed-loop cabin Auto-Tune session.
    public func toggleAutoTune() {
        if isAutoTuning {
            stopAutoTune(converged: false)
        } else {
            startAutoTune()
        }
    }

    public func startAutoTune() {
        if !isMicRunning {
            Task {
                let granted = await requestMicPermission()
                guard granted else {
                    guardStatus = .micDenied
                    return
                }
                startAudioEngine()
                if isMicRunning {
                    beginClosedLoopTuning()
                }
            }
            return
        }
        beginClosedLoopTuning()
    }

    public func stopAutoTune(converged: Bool) {
        stopSolverLoop(keepLockedBanner: converged)
        // Push final locked curve cleanly once
        let activeBands = isBypassed ? Array(repeating: 0.0, count: 10) : eqBandsDb
        Task { await pushEQToHeadUnit(bands: activeBands) }
    }

    /// Instant A/B Compare (`Tuned` vs `Stock Flat`) pushed live with zero debounce (<25 ms on CarPlay Wi-Fi).
    public func toggleBypassAB() {
        isBypassed.toggle()
        if isAutoTuning && sourceMode == .pinkNoise15s {
            // Pause pink noise while auditioning flat bypass if user switches mid-run
            holder.pinkDSP.setEnabled(!isBypassed)
        }
        let bandsToPush = isBypassed ? Array(repeating: 0.0, count: 10) : eqBandsDb
        livePreampDb = Self.computeAutoPreampDb(for: bandsToPush)
        Task {
            await pushEQToHeadUnit(bands: bandsToPush)
        }
    }

    /// Updates a single EQ band from interactive slider drag (clamped & 0.25 dB snapped, pushed live!).
    public func setManualBandGain(index: Int, gainDb: Double) {
        guard (0..<10).contains(index) else { return }
        if isAutoTuning {
            stopSolverLoop(keepLockedBanner: false)
        }
        userModifiedBands = true
        if isBypassed {
            isBypassed = false
        }
        let clamped = Self.clampAndQuantize(gainDb, bandIndex: index)
        guard abs(eqBandsDb[index] - clamped) >= 0.001 else { return }
        eqBandsDb[index] = clamped
        livePreampDb = Self.computeAutoPreampDb(for: eqBandsDb)
        recomputeConvergenceMetrics()
        scheduleLiveManualPush()
    }

    /// Resets all 10 bands to 0.0 dB flat and pushes immediately to the head unit.
    public func resetToFlat() {
        stopSolverLoop(keepLockedBanner: false)
        userModifiedBands = true
        isBypassed = false
        eqBandsDb = Array(repeating: 0.0, count: 10)
        livePreampDb = 0.0
        guardStatus = .ready
        recomputeConvergenceMetrics()
        Task {
            await pushEQToHeadUnit(bands: eqBandsDb)
        }
    }

    /// Re-probes `GET /api/eq` on the head unit (useful after joining Wireless CarPlay Wi-Fi).
    public func retryHeadUnitConnection() async {
        await probeHeadUnitEQ()
    }

    /// Persists the tuned 10-band curve into EQ Engine `User 1`, `User 2`, `User 3`, or `User 4` (`POST /api/eq/save`).
    public func saveToPresetSlot(_ slot: Int) async -> (ok: Bool, message: String) {
        guard (1...4).contains(slot) else {
            return (false, "Invalid EQ slot \(slot)")
        }
        isSavingSlot = slot
        defer { isSavingSlot = nil }

        let host = resolvedHost()
        guard let url = URL(string: "http://\(host):\(httpPort)/api/eq/save") else {
            return (false, "Invalid head-unit IP")
        }

        let preamp = Self.computeAutoPreampDb(for: eqBandsDb)
        let payload: [String: Any] = [
            "slot": slot,
            "name": "Auto-EQ: \(targetCurve.title)",
            "eqOn": true,
            "cpEq": true,
            "mode": "easy",
            "guard": true,
            "autoPreamp": true,
            "preampDb": preamp,
            "bandsDb": eqBandsDb,
            "reloadService": true
        ]

        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return (false, "Failed to encode EQ preset")
        }

        var req = URLRequest(url: url, timeoutInterval: 2.5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(&req)
        req.httpBody = body

        do {
            let (data, resp) = try await eqSession.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                isHeadUnitConnected = true
                lastSavedSlot = slot
                parseOptionalServerMetrics(from: data)
                return (true, "Saved \(targetCurve.title) to EQ Engine User \(slot)")
            } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                return (false, "Head unit returned HTTP \(code) saving User \(slot)")
            }
        } catch {
            isHeadUnitConnected = false
            return (false, "Offline Demo · Connect to IONIQ 6 CarPlay Wi-Fi to save User \(slot)")
        }
    }

    // MARK: - Closed-Loop Acoustic Solver (450 ms Cadence)

    private func beginClosedLoopTuning() {
        isBypassed = false
        isAutoTuning = true
        userModifiedBands = true
        consecutiveConvergedTicks = 0
        tuneElapsedSec = 0.0
        tuneStartDate = Date()
        guardStatus = .ready
        holder.spectrumDSP?.resetAverages()

        // Engage built-in band-limited pink noise if in Pink Noise (15s) mode
        holder.pinkDSP.setEnabled(sourceMode == .pinkNoise15s)

        solverTimer?.invalidate()
        solverTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.runClosedLoopSolverTick()
            }
        }
    }

    private func stopSolverLoop(keepLockedBanner: Bool) {
        solverTimer?.invalidate()
        solverTimer = nil
        holder.pinkDSP.setEnabled(false)
        isAutoTuning = false
        if keepLockedBanner {
            guardStatus = .convergedLocked
        } else if guardStatus == .tooQuiet || guardStatus == .transientSpike {
            guardStatus = .ready
        }
    }

    private func runClosedLoopSolverTick() {
        guard isAutoTuning else { return }

        if let start = tuneStartDate {
            tuneElapsedSec = Date().timeIntervalSince(start)
        }

        // Wait ~0.65 s after starting pink noise so the cabin reverberation field stabilizes
        if sourceMode == .pinkNoise15s && tuneElapsedSec < 0.65 {
            return
        }

        // 1. Auto-stop at 15 seconds in Pink Noise mode
        if sourceMode == .pinkNoise15s && tuneElapsedSec >= Self.pinkTuneDurationSec {
            stopAutoTune(converged: true)
            return
        }

        // 2. Ambient noise-floor & transient spike guards
        guard hasValidMeasurement else { return }
        if guardStatus == .transientSpike {
            return
        }
        if cabinRmsDb < Self.noiseFloorThresholdDb {
            guardStatus = .tooQuiet
            return
        }

        // 3. Relative spectral error against midrange reference mean (500, 1000, 2000 Hz)
        let target = targetCurve.gainsDb
        let targetMid = (target[4] + target[5] + target[6]) / 3.0
        let measMid = (lastRawOctave10Db[4] + lastRawOctave10Db[5] + lastRawOctave10Db[6]) / 3.0

        var relMeasured = [Double](repeating: 0.0, count: 10)
        var errors = [Double](repeating: 0.0, count: 10)
        var nextGains = eqBandsDb

        // Damped proportional solver gain (slightly gentler in Live Music mode for musical stability)
        let gainStep: Double = (sourceMode == .pinkNoise15s) ? 0.42 : 0.24

        for i in 0..<10 {
            let relM = lastRawOctave10Db[i] - measMid
            relMeasured[i] = relM
            let relT = target[i] - targetMid
            let err = relT - relM
            errors[i] = err

            // In Live Music mode, ignore momentarily quiet bands (>18 dB below midrange) so sparse passages don't pull EQ wildly
            if sourceMode == .liveMusicRTA && relM < -18.0 {
                continue
            }

            let proposed = eqBandsDb[i] + err * gainStep
            nextGains[i] = proposed
        }

        // Anchor midrange mean gently near target midrange mean so gains don't walk uniformly upward/downward
        let nextMid = (nextGains[4] + nextGains[5] + nextGains[6]) / 3.0
        let driftOffset = nextMid - targetMid
        for i in 0..<10 {
            nextGains[i] = Self.clampAndQuantize(nextGains[i] - driftOffset * 0.5, bandIndex: i)
        }

        measuredRelative10Db = relMeasured
        eqBandsDb = nextGains
        livePreampDb = Self.computeAutoPreampDb(for: nextGains)

        // 4. Compute weighted RMS error & Convergence Score (0..100%)
        let rmsErr = Self.computeWeightedRmsError(errors: errors)
        rmsErrorDb = rmsErr
        convergencePct = Self.convergencePercent(fromRmsError: rmsErr)

        // 5. Push updated 10-band EQ live to ObdReceiver (every 450 ms)
        Task {
            await pushEQToHeadUnit(bands: nextGains)
        }

        // 6. Auto-lock once converged in Pink Noise mode (after >= 6.0 s and 3 consecutive settled ticks <= 1.15 dB RMS)
        if sourceMode == .pinkNoise15s {
            if tuneElapsedSec >= 6.0 && rmsErr <= 1.15 {
                consecutiveConvergedTicks += 1
                if consecutiveConvergedTicks >= 3 {
                    stopAutoTune(converged: true)
                }
            } else {
                consecutiveConvergedTicks = 0
            }
        }
    }

    private func recomputeConvergenceMetrics() {
        guard hasValidMeasurement else { return }
        let target = targetCurve.gainsDb
        let targetMid = (target[4] + target[5] + target[6]) / 3.0
        var errors = [Double](repeating: 0.0, count: 10)
        for i in 0..<10 {
            let relT = target[i] - targetMid
            errors[i] = relT - measuredRelative10Db[i]
        }
        let rmsErr = Self.computeWeightedRmsError(errors: errors)
        rmsErrorDb = rmsErr
        convergencePct = Self.convergencePercent(fromRmsError: rmsErr)
    }

    // MARK: - Spectrum Frame Consumption (30 FPS)

    private func consumeSpectrumFrame(_ frame: SpectrumFrame) {
        cabinRmsDb = frame.rmsDb
        cabinPeakDb = frame.peakDb
        lastRawOctave10Db = frame.octave10Db
        hasValidMeasurement = true

        // Update relative 10-band measured curve for live visualizer
        let measMid = (frame.octave10Db[4] + frame.octave10Db[5] + frame.octave10Db[6]) / 3.0
        var rel10 = [Double](repeating: 0.0, count: 10)
        for i in 0..<10 {
            rel10[i] = min(max(frame.octave10Db[i] - measMid, -18.0), 18.0)
        }
        measuredRelative10Db = rel10

        // Normalize 30-band RTA into [0.04 ... 1.0] dynamically centered around cabin energy
        // Maps [-80 dBFS .. -16 dBFS] smoothly so bars look alive at normal listening volume
        var norm30 = [Double](repeating: 0.05, count: frame.rta30Db.count)
        let floorDb = -82.0
        let ceilDb = -14.0
        let span = ceilDb - floorDb
        for i in 0..<frame.rta30Db.count {
            let v = (frame.rta30Db[i] - floorDb) / span
            norm30[i] = min(max(v, 0.04), 1.0)
        }
        rta30Normalized = norm30

        // Update real-time guard status while tuning
        if isAutoTuning {
            if frame.spikeDetected {
                guardStatus = .transientSpike
            } else if frame.rmsDb < Self.noiseFloorThresholdDb {
                guardStatus = .tooQuiet
            } else {
                guardStatus = .ready
            }
        } else if guardStatus != .convergedLocked && guardStatus != .micDenied {
            if frame.spikeDetected {
                guardStatus = .transientSpike
            } else {
                guardStatus = .ready
            }
        }
    }

    // MARK: - AVAudioEngine & Measurement Session Setup

    private func startAudioEngine() {
        holder.stopAll(deactivateSession: false)

        let session = AVAudioSession.sharedInstance()
        do {
            // `.measurement` disables Apple voice AGC, noise cancellation, echo cancellation, and HPF!
            // In CarPlay, `.playAndRecord` defaults input to the muted CarPlay vehicle mic — force iPhone built-in mic!
            if measurementSource == .liveMusicRTA {
                try session.setCategory(.record, mode: .measurement, options: [.mixWithOthers])
            } else {
                try session.setCategory(
                    .playAndRecord,
                    mode: .measurement,
                    options: [.allowBluetoothA2DP, .mixWithOthers, .defaultToSpeaker]
                )
            }
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.02133)
            try session.setActive(true, options: [])
            if let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try? session.setPreferredInput(builtInMic)
            }
        } catch {
            guardStatus = .audioError("Audio session error: \(error.localizedDescription)")
            isMicRunning = false
            return
        }

        let engine = AVAudioEngine()
        let hwOutputRate = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = hwOutputRate > 8_000 ? hwOutputRate : 48_000.0
        holder.pinkDSP.configure(sampleRate: sampleRate)

        let pinkDSP = holder.pinkDSP
        guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            guardStatus = .audioError("Could not create stereo audio format")
            isMicRunning = false
            return
        }
        let sourceNode = AVAudioSourceNode(format: sourceFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            pinkDSP.render(frameCount: frameCount, into: audioBufferList)
            return noErr
        }

        engine.attach(sourceNode)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: sourceFormat)

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            guardStatus = .audioError("Microphone input unavailable on this audio route")
            isMicRunning = false
            return
        }

        guard let spectrumDSP = holder.spectrumDSP else {
            guardStatus = .audioError("Failed to initialize vDSP FFT setup")
            isMicRunning = false
            return
        }
        spectrumDSP.resetAverages()

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            if let frame = spectrumDSP.process(buffer: buffer) {
                Task { @MainActor [weak self] in
                    self?.consumeSpectrumFrame(frame)
                }
            }
        }

        engine.prepare()
        do {
            try engine.start()
            holder.engine = engine
            holder.sourceNode = sourceNode
            isMicRunning = true
            if guardStatus == .micDenied {
                guardStatus = .ready
            }
        } catch {
            inputNode.removeTap(onBus: 0)
            guardStatus = .audioError("Could not start audio engine: \(error.localizedDescription)")
            isMicRunning = false
        }
    }

    private func installAudioNotifications() {
        holder.interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let typeRaw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
            let type = AVAudioSession.InterruptionType(rawValue: typeRaw)
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                if type == .began {
                    self.stopSolverLoop(keepLockedBanner: false)
                    self.holder.stopAll(deactivateSession: false)
                    self.isMicRunning = false
                } else if type == .ended {
                    self.startAudioEngine()
                }
            }
        }

        holder.routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let reasonRaw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
            let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw)
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, self.isMicRunning else { return }
                if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable {
                    let wasTuning = self.isAutoTuning
                    self.stopSolverLoop(keepLockedBanner: false)
                    self.startAudioEngine()
                    if wasTuning && self.isMicRunning {
                        self.beginClosedLoopTuning()
                    }
                }
            }
        }
    }

    private func requestMicPermission() async -> Bool {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true
            case .denied:
                return false
            case .undetermined:
                return await AVAudioApplication.requestRecordPermission()
            @unknown default:
                return false
            }
        } else {
            let session = AVAudioSession.sharedInstance()
            switch session.recordPermission {
            case .granted:
                return true
            case .denied:
                return false
            case .undetermined:
                return await withCheckedContinuation { cont in
                    session.requestRecordPermission { granted in
                        cont.resume(returning: granted)
                    }
                }
            @unknown default:
                return false
            }
        }
    }

    // MARK: - Head Unit HTTP Client (`GET/POST /api/eq`)

    private func resolvedHost() -> String {
        let raw = hostProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "192.168.0.1" : raw
    }

    private func applyAuthHeaders(_ req: inout URLRequest) {
        let token = authTokenProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-OBD-Token")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func probeHeadUnitEQ() async {
        let host = resolvedHost()
        guard let url = URL(string: "http://\(host):\(httpPort)/api/eq") else {
            isHeadUnitConnected = false
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 1.5)
        req.httpMethod = "GET"
        applyAuthHeaders(&req)

        let started = Date()
        do {
            let (data, resp) = try await eqSession.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                isHeadUnitConnected = true
                lastHttpRttMs = Int(Date().timeIntervalSince(started) * 1000.0)
                parseOptionalServerMetrics(from: data, hydrateBandsIfUntouched: !userModifiedBands)
            } else {
                isHeadUnitConnected = false
            }
        } catch {
            isHeadUnitConnected = false
        }
    }

    private func scheduleLiveManualPush() {
        manualPushTask?.cancel()
        let snapshotBands = eqBandsDb
        manualPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.pushEQToHeadUnit(bands: snapshotBands)
        }
    }

    private func pushEQToHeadUnit(bands: [Double]) async {
        let host = resolvedHost()
        guard let url = URL(string: "http://\(host):\(httpPort)/api/eq") else { return }

        let preamp = Self.computeAutoPreampDb(for: bands)
        let payload: [String: Any] = [
            "eqOn": true,
            "cpEq": true,
            "mode": "easy",
            "guard": true,
            "autoPreamp": true,
            "preampDb": preamp,
            "bandsDb": bands
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: []) else { return }

        var req = URLRequest(url: url, timeoutInterval: 1.2)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(&req)
        req.httpBody = body

        let started = Date()
        do {
            let (data, resp) = try await eqSession.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                isHeadUnitConnected = true
                lastHttpRttMs = Int(Date().timeIntervalSince(started) * 1000.0)
                parseOptionalServerMetrics(from: data)
            } else {
                isHeadUnitConnected = false
            }
        } catch {
            isHeadUnitConnected = false
        }
    }

    private func parseOptionalServerMetrics(from data: Data, hydrateBandsIfUntouched: Bool = false) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let preamp = (obj["preampDb"] as? NSNumber)?.doubleValue
            ?? (obj["preamp"] as? NSNumber)?.doubleValue
            ?? (obj["preamp_db"] as? NSNumber)?.doubleValue {
            livePreampDb = (preamp * 4.0).rounded() / 4.0
        } else if let preampCdB = (obj["preampCdB"] as? NSNumber)?.doubleValue {
            livePreampDb = ((preampCdB / 100.0) * 4.0).rounded() / 4.0
        }
        if hydrateBandsIfUntouched {
            if let rawDb = obj["bandsDb"] as? [NSNumber], rawDb.count == 10 {
                eqBandsDb = rawDb.enumerated().map { idx, num in
                    Self.clampAndQuantize(num.doubleValue, bandIndex: idx)
                }
                livePreampDb = Self.computeAutoPreampDb(for: eqBandsDb)
            } else if let rawBands = (obj["bands"] as? [NSNumber]) ?? (obj["gains"] as? [NSNumber]),
                      rawBands.count == 10 {
                let vals = rawBands.map { $0.doubleValue }
                // ObdReceiver returns centi-dB in `bands` (e.g. 250 = +2.5 dB); auto-detect if |v| > 12
                let scale = (vals.map { abs($0) }.max() ?? 0.0) > 12.0 ? 0.01 : 1.0
                eqBandsDb = vals.enumerated().map { idx, v in
                    Self.clampAndQuantize(v * scale, bandIndex: idx)
                }
                livePreampDb = Self.computeAutoPreampDb(for: eqBandsDb)
            }
        }
    }

    // MARK: - Math Helpers

    public static func clampAndQuantize(_ value: Double, bandIndex: Int) -> Double {
        let hi = (bandIndex == 0) ? max31HzGainDb : maxGainDb
        let clamped = min(max(value, minGainDb), hi)
        return (clamped * 4.0).rounded() / 4.0
    }

    public static func computeAutoPreampDb(for bands: [Double]) -> Double {
        let peakBoost = max(0.0, bands.max() ?? 0.0)
        guard peakBoost > 0.0 else { return 0.0 }
        let raw = -peakBoost
        return (raw * 4.0).rounded() / 4.0
    }

    private static func computeWeightedRmsError(errors: [Double]) -> Double {
        guard errors.count == 10 else { return 0.0 }
        // Slightly lower weight on extreme 31 Hz & 16 kHz cabin edge rolloff bands
        let weights: [Double] = [0.7, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.7]
        var weightedSumSq = 0.0
        var totalWeight = 0.0
        for i in 0..<10 {
            weightedSumSq += weights[i] * errors[i] * errors[i]
            totalWeight += weights[i]
        }
        return sqrt(weightedSumSq / max(totalWeight, 1.0))
    }

    private static func convergencePercent(fromRmsError rmsErr: Double) -> Double {
        let pct = 100.0 * (1.0 - rmsErr / 7.5)
        return min(max(pct, 0.0), 100.0)
    }
}
