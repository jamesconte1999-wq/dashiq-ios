import AVFoundation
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
    func setInFront(_ inFront: Bool) { session?.setInFront(inFront) }
    func expect(_ platform: Platform) { session?.expect(platform) }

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

/// Runs on its own serial queue. Frames are analysed in memory and never stored or sent anywhere.
private final class CaptureSession: NSObject, @unchecked Sendable {
    private let send: (CaptureUpdate) -> Void
    private let queue = DispatchQueue(label: "dashiq.reader", qos: .userInitiated)
    private var tracker = OfferTracker()
    private var policy = SamplingPolicy()
    private var inFront = true
    private var expecting: (Platform, Date)?
    private var held: CVPixelBuffer?
    private var heldFrame: UInt64 = 0
    private var frameSerial: UInt64 = 0
    private var fallback = false
    private var fallbackFrames = DistinctFrames()
    private var secondLook: DispatchWorkItem?
    private var cooling = false
    #if !targetEnvironment(simulator)
    private var stream: SCStream?
    #endif

    init(send: @escaping (CaptureUpdate) -> Void) { self.send = send; super.init() }

    func setInFront(_ value: Bool) {
        queue.async { [self] in
            inFront = value
            if value { held = nil; fallback = false; fallbackFrames.reset(); emit(tracker.close(at: Date()), nil) }
        }
    }
    func expect(_ platform: Platform) { queue.async { [self] in expecting = (platform, Date()) } }

    private func emit(_ events: [OfferTracker.Event], _ scene: (MapMarks, Double, [TextBox])?) {
        for e in events { send(.event(.offer(e, scene?.0, scene?.1 ?? 2.17, scene?.2 ?? []))) }
    }

    private func handle(_ pixels: CVPixelBuffer, careful: Bool = false, frame: UInt64) {
        let process = ProcessInfo.processInfo, start = process.systemUptime
        policy.lowPower = process.isLowPowerModeEnabled
        policy.heat = [.nominal: .normal, .fair: .warm, .serious: .hot, .critical: .critical][process.thermalState] ?? .normal
        if cooling != (policy.heat == .critical) { cooling.toggle(); send(.cooling(cooling)) }
        guard let grid = PixelGrid(pixels) else { return }
        let cue = SceneCue(grid), now = Date()
        let hint = expecting.flatMap { now.timeIntervalSince($0.1) < 90 ? $0.0 : nil }
        guard careful || policy.shouldRead(at: start, fingerprint: grid.fingerprint, button: cue.button != nil, undecided: tracker.isUndecided,
                                           tracking: tracker.isTracking, expecting: hint != nil, fallback: fallback) else { return }
        // The second look zooms in on the card, which gives Vision more pixels per letter.
        let region = careful ? Box(0, 0.4, 1, 0.6) : Box(0, 0, 1, 1)
        let boxes: [TextBox]
        var usedFast = false
        do {
            boxes = try ScreenText.read(pixels, region: region)
            fallback = false
        } catch {
            let accurate = error as NSError
            do {
                boxes = try ScreenText.readFast(pixels, region: region)
                usedFast = true
                fallback = true
            } catch {
                let fast = error as NSError
                send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((process.systemUptime - start) * 1000),
                               seen: "OCR failed accurate \(accurate.domain) \(accurate.code), fast \(fast.domain) \(fast.code)"))
                return
            }
        }
        if boxes.isEmpty {
            send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((process.systemUptime - start) * 1000),
                           seen: usedFast ? "Fast OCR found no text" : "OCR found no text"))
            return
        }
        // A second look at the same buffer is not a new fast-fallback vote.
        if usedFast, !fallbackFrames.accept(frame) {
            send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((process.systemUptime - start) * 1000),
                           seen: "Fast OCR waiting for a new frame"))
            return
        }
        let reading = OfferReader.read(boxes, cue: cue, expecting: hint)
        let events = tracker.ingest(reading, at: now)
        var seen = reading == nil ? "Parser found no offer" : "No offer on screen"
        if let reading {
            if tracker.live != nil { seen = usedFast ? "Offer read with fast OCR" : "Offer read" }
            else { seen = usedFast ? "Fast OCR found an offer, checking the figures" : "Offer found, checking the figures" }
            var scene: (MapMarks, Double, [TextBox])?
            if !events.isEmpty, !careful {
                let marks = MapMarks(grid, mapBottom: reading.panelTop, avoiding: reading.labels.map(\.box))
                scene = (marks, Double(grid.height) / Double(grid.width), reading.labels)
            }
            emit(events, scene)
        } else {
            emit(events, nil)
            if let stage = StageReading.read(boxes) {
                seen = "Driver app: \(stage.stage.rawValue)"
                send(.event(.stage(stage, boxes.map(\.text))))
            }
            let signals = PlatformSignal.read(boxes, at: now)
            if !signals.isEmpty { send(.event(.signals(signals))) }
        }
        held = tracker.isUndecided ? pixels : nil
        heldFrame = frame
        secondLook?.cancel()
        if tracker.isUndecided, !usedFast {
            // A still screen sends no further frames, so the same one is read again more closely.
            let work = DispatchWorkItem { [weak self] in
                guard let self, let pixels = self.held, !self.inFront else { return }
                let frame = self.heldFrame
                self.held = nil
                self.handle(pixels, careful: true, frame: frame)
            }
            secondLook = work
            queue.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
        if tracker.live != nil { fallback = false; fallbackFrames.reset() }
        send(.progress(read: policy.reads, skipped: policy.skipped, ms: Int((process.systemUptime - start) * 1000), seen: seen))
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
        queue.async { [self] in held = nil; fallback = false; fallbackFrames.reset(); secondLook?.cancel() }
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
                try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await next.startCapture()
                self.send(.started)
            } catch { self.fail("Screen reading could not start") }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !inFront, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        frameSerial += 1
        let frame = frameSerial
        autoreleasepool { handle(pixels, frame: frame) }
    }
}
#endif
