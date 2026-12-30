import SwiftUI
import ScreenCaptureKit
import Vision
import CoreMedia
import AVFoundation

final class DisplayCapture: ObservableObject {
    @Published var status = "Ready"
    @Published var active = false
    @Published var readings: [Reading] = []
    @Published var frames = 0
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
        readings = [Reading(offer:offer)] + Array(readings.prefix(1))
    }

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
                let rows = (request.results ?? []).compactMap { $0.topCandidates(1).first }
                let weak = rows.contains { $0.confidence < 0.65 && $0.string.contains(where: { $0.isNumber }) }
                let offer = weak ? nil : LiveOffer(rows.map(\.string).joined(separator:"\n"))
                let event = gate.read(offer, at:Date())
                count += 1
                let processed = count
                DispatchQueue.main.async {
                    guard let owner = self.owner else { return }
                    if processed == 1 || processed % 5 == 0 || event != nil { owner.frames = processed }
                    if let event { owner.receive(event) }
                }
            } catch {
                DispatchQueue.main.async { self.owner?.stop("Vision failed · restart capture") }
            }
        }
    }
}
