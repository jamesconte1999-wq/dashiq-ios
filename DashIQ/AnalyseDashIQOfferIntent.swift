import AppIntents
import Foundation
import Vision
import UniformTypeIdentifiers
import ImageIO

struct AnalyseDashIQOfferIntent: AppIntent {
    static var title: LocalizedStringResource = "Analyse DashIQ Offer"
    static var description = IntentDescription("Analyse a user-supplied delivery screenshot locally, returning a spoken-friendly profitability estimate.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Analyse \(\.$screenshot) with DashIQ")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let data = screenshot.data
        guard !data.isEmpty, data.count <= 30_000_000 else {
            return .result(value: "DashIQ could not read this screenshot. Try again.")
        }
        do {
            let raw = try await Task.detached(priority: .userInitiated) { () throws -> String in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["en-US"]
                request.usesLanguageCorrection = false
                let handler = VNImageRequestHandler(data: data, options: [:])
                try handler.perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
            return .result(value: ProfitModel.saved().quickMessage(raw))
        } catch {
            return .result(value: "DashIQ could not analyse this screenshot. Check the offer manually.")
        }
    }
}
