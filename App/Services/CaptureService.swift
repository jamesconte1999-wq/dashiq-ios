import AVFoundation
import CoreVideo
import DashCore
import DashVision
import Foundation
import Observation
import UIKit
#if !targetEnvironment(simulator)
import ScreenCaptureKit
#endif

/// Everything one processed frame can tell the app.
enum ScreenEvent {
    case offer(OfferTracker.Event, MapMarks?, Double, [TextBox])
    case stage(StageReading, [String])
    case signals([PlatformSignal])
}

@MainActor @Observable final class CaptureService {
    enum Status: Equatable {
        case off, asking, live, cooling
        case stopped(String)
    }
    private(set) var status = Status.off
    private(set) var framesRead = 0
    private(set) var framesSkipped = 0
    private(set) var latency = 0
    private(set) var lastSeen = "Nothing read yet"
    var onEvent: ((ScreenEvent) -> Void)?
    var isLive: Bool { status == .live || status == .cooling }

    private var session: CaptureSession?

    func start() {
        guard session == nil else { return }
        #if targetEnvironment(simulator)
        status = .stopped("Screen reading needs a real iPhone")
        #else
        let next = CaptureSession { [weak self] update in DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(update) } } }
        session = next
        status = .asking
        next.present()
        #endif
    }
    func stop(_ reason: String? = nil) {
        session?.close()
        session = nil
        status = reason.map(Status.stopped) ?? .off
    }
    /// DashIQ's own cards contain prices and buttons, so frames are ignored while it is in front.
    /// The ScreenCaptureKit stream stays up: leaving DashIQ for Dasher must keep reading offers.
    func setInFront(_ inFront: Bool) { session?.setInFront(inFront) }
    func expect(_ platform: Platform) { session?.expect(platform) }
    /// Lets an in-flight read finish before iOS suspends the process. Does not stop the stream.
    func finishInFlight(_ done: @escaping () -> Void) {
        guard let session else { done(); return }
        session.finishInFlight(done)
    }

    fileprivate func receive(_ update: CaptureUpdate) {
        switch update {
        case .started: status = .live
        case .ended(let why): session = nil; status = .stopped(why)
        case .cooling(let on): if isLive { status = on ? .cooling : .live }
        case .progress(let read, let skipped, let ms, let seen): framesRead = read; framesSkipped = skipped; latency = ms; lastSeen = seen
        case .event(let e): onEvent?(e)
        }
    }
}

enum CaptureUpdate {
    case started, ended(String), cooling(Bool)
    case progress(read: Int, skipped: Int, ms: Int, seen: String)
    case event(ScreenEvent)
}

/// Stream callbacks land on `intake` and return quickly. OCR runs on `queue`. Frames are analysed in memory and never stored or sent anywhere.
private final class CaptureSession: NSObject, @unchecked Sendable {
    private let send: (CaptureUpdate) -> Void
    private let queue = DispatchQueue(label: "dashiq.reader", qos: .userInitiated)
    private let intake = DispatchQueue(label: "dashiq.intake", qos: .userInitiated)
    private var tracker = OfferTracker()
    private var policy = SamplingPolicy()
    private var inFront = true
    private var expecting: (Platform, Date)?
    /// At most one uncompressed buffer, held only for the second look at an undecided card.
    private var held: CVPixelBuffer?
    /// Downsampled first-pass grid for that same held frame. Not a second full-resolution copy.
    private var heldScene: HeldMapScene?
    private var secondLook: DispatchWorkItem?
    private var cooling = false
    /// True while one frame is being recognised. Later frames are dropped, not queued.
    private var busy = false
    private var undecided = false
    private var tracking = false
    private var lastHint: Platform?
    private var lastCue: SceneCue?
    #if !targetEnvironment(simulator)
    private var stream: SCStream?
    #endif

    init(send: @escaping (CaptureUpdate) -> Void) { self.send = send; super.init() }

    func setInFront(_ value: Bool) {
        intake.async { [self] in inFront = value }
        // Keep OfferTracker and any held Dasher frame so a second look can finish and the offer is still there on return.
    }
    func expect(_ platform: Platform) { intake.async { [self] in expecting = (platform, Date()) } }
    func finishInFlight(_ done: @escaping () -> Void) {
        queue.async { [self] in
            // Finish a pending second look now rather than leaving a held frame across suspension.
            if let pixels = held {
                secondLook?.cancel()
                let scene = heldScene
                held = nil
                heldScene = nil
                autoreleasepool { _ = recognise(pixels, grid: scene?.grid, cue: lastCue, hint: lastHint, careful: true, started: ProcessInfo.processInfo.systemUptime) }
                intake.async { [self] in busy = false }
            }
            DispatchQueue.main.async(execute: done)
        }
    }

    private func emit(_ events: [OfferTracker.Event], _ scene: (MapMarks, Double, [TextBox])?) {
        for e in events { send(.event(.offer(e, scene?.0, scene?.1 ?? 2.17, scene?.2 ?? []))) }
    }

    /// Cheap look at a live frame. Button and fingerprint stay here; Vision runs only when `SamplingPolicy` says so.
    private func consider(_ pixels: CVPixelBuffer) {
        let process = ProcessInfo.processInfo
        policy.lowPower = process.isLowPowerModeEnabled
        policy.heat = SamplingPolicy.Heat(thermalRawValue: process.thermalState.rawValue)
        if cooling != (policy.heat == .critical) { cooling.toggle(); send(.cooling(cooling)) }
        guard policy.heat != .critical else { return }
        guard !busy else { policy.noteDropped(); return }
        guard let grid = PixelGrid(pixels) else { return }
        let cue = SceneCue(grid), now = Date()
        let hint = expecting.flatMap { now.timeIntervalSince($0.1) < 90 ? $0.0 : nil }
        guard policy.shouldRead(at: process.systemUptime, fingerprint: grid.fingerprint, button: cue.button != nil, undecided: undecided,
                                tracking: tracking, expecting: hint != nil) else { return }
        // Copy only the frame that will be read. The sample buffer is not valid after this callback returns.
        guard let frame = Self.copy(pixels) else { policy.noteDropped(); return }
        busy = true
        let started = process.systemUptime
        queue.async { [self] in
            lastHint = hint
            lastCue = cue
            var pendingSecondLook = false
            autoreleasepool { pendingSecondLook = recognise(frame, grid: grid, cue: cue, hint: hint, careful: false, started: started) }
            // Keep the slot until a scheduled second look finishes, so another full-resolution copy cannot pile up.
            if !pendingSecondLook { intake.async { [self] in busy = false } }
        }
    }

    @discardableResult
    private func recognise(_ pixels: CVPixelBuffer, grid: PixelGrid?, cue: SceneCue?, hint: Platform?, careful: Bool, started: Double) -> Bool {
        // The second look zooms in on the card, which gives Vision more pixels per letter.
        let region = careful ? Box(0, 0.4, 1, 0.6) : Box(0, 0, 1, 1)
        let boxes: [TextBox]
        do { boxes = try ScreenText.read(pixels, region: region) }
        catch {
            // Failure is not "no offer". Keep domain and code only.
            held = nil
            heldScene = nil
            let fault = CaptureRead.Fault(error)
            send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000), seen: fault.summary))
            return false
        }
        let reading = OfferReader.read(boxes, cue: cue, expecting: hint)
        let events = tracker.ingest(reading, at: Date())
        var seen = CaptureRead.seen(reading: reading, announced: tracker.live != nil, fault: nil)
        if let reading {
            var scene: (MapMarks, Double, [TextBox])?
            // First pass uses this frame's grid. Second look is given that same preserved grid, never another offer's.
            if !events.isEmpty, let grid {
                scene = HeldMapScene(grid).map(reading: reading)
            }
            emit(events, scene)
        } else {
            emit(events, nil)
            if let stage = StageReading.read(boxes) {
                seen = "Driver app: \(stage.stage.rawValue)"
                send(.event(.stage(stage, boxes.map(\.text))))
            }
            let signals = PlatformSignal.read(boxes, at: Date())
            if !signals.isEmpty { send(.event(.signals(signals))) }
        }
        let nowUndecided = tracker.isUndecided, nowTracking = tracker.isTracking
        intake.async { [self] in
            undecided = nowUndecided
            tracking = nowTracking
            send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((ProcessInfo.processInfo.systemUptime - started) * 1000), seen: seen))
        }
        held = tracker.isUndecided && !careful ? pixels : nil
        heldScene = tracker.isUndecided && !careful ? grid.map(HeldMapScene.init) : nil
        secondLook?.cancel()
        if tracker.isUndecided && !careful {
            // A still screen sends no further frames, so the same one is read again more closely.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                guard let pixels = self.held else { self.intake.async { self.busy = false }; return }
                let scene = self.heldScene
                self.held = nil
                self.heldScene = nil
                autoreleasepool { _ = self.recognise(pixels, grid: scene?.grid, cue: cue, hint: hint, careful: true, started: ProcessInfo.processInfo.systemUptime) }
                self.intake.async { self.busy = false }
            }
            secondLook = work
            queue.asyncAfter(deadline: .now() + 0.35, execute: work)
            return true
        }
        held = nil
        heldScene = nil
        return false
    }

    /// One uncompressed copy, used only while that frame is being read or held for a second look.
    private static func copy(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(src), height = CVPixelBufferGetHeight(src)
        var dst: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, CVPixelBufferGetPixelFormatType(src), attrs, &dst) == kCVReturnSuccess, let dst else { return nil }
        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        if CVPixelBufferGetPlaneCount(src) == 0 {
            guard let s = CVPixelBufferGetBaseAddress(src), let d = CVPixelBufferGetBaseAddress(dst) else { return nil }
            let srcStride = CVPixelBufferGetBytesPerRow(src), dstStride = CVPixelBufferGetBytesPerRow(dst)
            let row = min(srcStride, dstStride)
            for y in 0..<height { memcpy(d.advanced(by: y * dstStride), s.advanced(by: y * srcStride), row) }
        } else {
            for plane in 0..<CVPixelBufferGetPlaneCount(src) {
                guard let s = CVPixelBufferGetBaseAddressOfPlane(src, plane), let d = CVPixelBufferGetBaseAddressOfPlane(dst, plane) else { return nil }
                let srcStride = CVPixelBufferGetBytesPerRowOfPlane(src, plane), dstStride = CVPixelBufferGetBytesPerRowOfPlane(dst, plane)
                let rows = CVPixelBufferGetHeightOfPlane(src, plane), row = min(srcStride, dstStride)
                for y in 0..<rows { memcpy(d.advanced(by: y * dstStride), s.advanced(by: y * srcStride), row) }
            }
        }
        return dst
    }

    /// Pixel size of the display, so small text is captured at full resolution.
    static func nativePixels() -> (Int, Int)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let screen = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen else { return nil }
        let size = screen.nativeBounds.size
        return size.width > 0 && size.height > 0 ? (Int(size.width), Int(size.height)) : nil
    }
    #if targetEnvironment(simulator)
    func present() {}
    func close() {}
    #else
    func present() {
        let picker = SCContentSharingPicker.shared
        var options = SCContentSharingPickerConfiguration()
        options.showsMicrophoneControl = false
        picker.defaultConfiguration = options
        picker.add(self)
        picker.isActive = true
        picker.present()
    }
    func close() {
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        intake.async { [self] in busy = false }
        queue.async { [self] in held = nil; heldScene = nil; secondLook?.cancel() }
    }
    private func fail(_ why: String) { close(); send(.ended(why)) }
    #endif
}

#if !targetEnvironment(simulator)
extension CaptureSession: SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { if self.stream == nil { fail("Screen reading was not allowed") } }
    func contentSharingPickerStartDidFailWithError(_ error: Error) { fail("iOS could not open the sharing picker") }
    func stream(_ stream: SCStream, didStopWithError error: Error) { fail("iOS ended screen reading") }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.stream == nil else { return }
            let config = SCStreamConfiguration()
            // Full resolution keeps small text legible. Frame rate, pixel format and queue depth are not
            // adjustable on iOS; SamplingPolicy decides which of the delivered frames are worth reading.
            if let pixels = Self.nativePixels() {
                config.width = pixels.0
                config.height = pixels.1
            }
            let next = SCStream(filter: filter, configuration: config, delegate: self)
            self.stream = next
            do {
                try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.intake)
                try await next.startCapture()
                self.send(.started)
            } catch { self.fail("Screen reading could not start") }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !inFront, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        autoreleasepool { consider(pixels) }
    }
}
#endif
