import SwiftUI
import Combine
import ScreenCaptureKit
import Vision
import CoreMedia
import AVFoundation

final class DisplayCapture: ObservableObject {
    @Published var status = "Ready"
    @Published var active = false
    @Published var readings: [Reading] = []
    @Published var frames = 0
    @Published var latency = 0
    @Published var matches = 0
    @Published var hint = "Look for a price, trip distance and action button."
    let detected = PassthroughSubject<Reading,Never>()
    private var session: AnyObject?
    private let voice = AVSpeechSynthesizer()

    struct Reading: Identifiable {
        let id = UUID()
        let offer: LiveOffer
        let time = Date()
    }

    func start() {
        guard session == nil else { return }
        if #available(iOS 27.0, *) {
            let driver = DisplayDriver(owner:self)
            session = driver
            active = true
            frames = 0
            matches = 0
            latency = 0
            hint = "Waiting for the first frame."
            status = "Waiting for iOS approval"
            driver.present()
        } else { status = "Requires iOS 27" }
    }

    func stop(_ message: String = "Stopped") {
        if #available(iOS 27.0, *) { (session as? DisplayDriver)?.close() }
        session = nil
        active = false
        status = message
        voice.stopSpeaking(at:.immediate)
        readings = []
    }

    func receive(_ offer: LiveOffer) {
        let reading = Reading(offer:offer)
        matches += 1
        readings = [reading] + Array(readings.prefix(1))
        detected.send(reading)
    }

    func mute() { voice.stopSpeaking(at:.immediate) }

    func say(_ phrase: String) {
        voice.usesApplicationAudioSession = false
        let utterance = AVSpeechUtterance(string:phrase)
        utterance.voice = AVSpeechSynthesisVoice(language:"en-AU")
        voice.stopSpeaking(at:.immediate)
        voice.speak(utterance)
    }
}

@available(iOS 27.0, *)
private final class DisplayDriver: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    private weak var owner: DisplayCapture?
    private var stream: SCStream?
    private let worker = DispatchQueue(label:"dashiq.vision", qos:.userInitiated)
    private var gate = LiveGate()
    private var last = -10.0
    private var count = 0

    init(owner: DisplayCapture) { self.owner = owner; super.init() }

    func present() {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func close() {
        owner = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { self.owner?.stop("Capture cancelled") }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { self.owner?.stop("Picker failed · try again") }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.owner?.stop("Capture ended by iOS") }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.owner != nil, self.stream == nil else { return }
            let config = SCStreamConfiguration()
            let bounds = UIScreen.main.nativeBounds
            config.width = Int(min(bounds.width,bounds.height))
            config.height = Int(max(bounds.width,bounds.height))
            config.minimumFrameInterval = CMTime(value:1,timescale:2)
            config.queueDepth = 3
            let next = SCStream(filter:filter, configuration:config, delegate:self)
            self.stream = next
            do {
                try next.addStreamOutput(self, type:.screen, sampleHandlerQueue:self.worker)
                try await next.startCapture()
                guard self.owner != nil else { try? await next.stopCapture(); return }
                self.owner?.status = "Live · open a driver app"
            } catch { self.owner?.stop("Unable to start · check screen sharing") }
        }
    }

    // Serial queue. Never retain a sample buffer or send OCR text to the UI.
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixel = CMSampleBufferGetImageBuffer(buffer) else { return }
        let tick = ProcessInfo.processInfo.systemUptime
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .critical {
            DispatchQueue.main.async { self.owner?.stop("Stopped to cool down") }
            return
        }
        let slow = thermal == .serious || ProcessInfo.processInfo.isLowPowerModeEnabled
        guard tick - last >= (slow ? 1.9 : 0.9) else { return }
        last = tick
        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            do {
                try VNImageRequestHandler(cvPixelBuffer:pixel, options:[:]).perform([request])
                let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                let rows = observations.compactMap { $0.topCandidates(1).first }
                let lines = rows.map(\.string)
                let raw = lines.joined(separator:"\n")
                let candidate = LiveOffer.looksLikeCard(raw)
                // Suppress uncertain prices and counts, ignoring unrelated map labels.
                let weak = candidate && rows.contains { item in
                    item.confidence < 0.65 && item.string.range(of:#"(?i)\$|\d\s*(?:km|m\b|min|orders?|deliveries|drop|pick)"#,options:.regularExpression) != nil
                }
                let offer = candidate && !weak ? LiveOffer(raw) : nil
                let hint = !candidate ? "No visible offer card." :
                    weak ? "Unclear price, distance or count. Hold the offer still." :
                    offer == nil ? "Missing or conflicting figures. Check the driver app." :
                    "Offer detected. Checking repeated readings."
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - tick) * 1000)
                let event = gate.read(offer, at:Date())
                count += 1
                let processed = count
                DispatchQueue.main.async {
                    guard let owner = self.owner else { return }
                    if processed == 1 || processed % 5 == 0 || event != nil {
                        owner.frames = processed
                        owner.latency = elapsed
                    }
                    if owner.hint != hint { owner.hint = hint }
                    if let event { owner.receive(event) }
                }
            } catch {
                DispatchQueue.main.async { self.owner?.stop("Vision failed · restart capture") }
            }
        }
    }
}
