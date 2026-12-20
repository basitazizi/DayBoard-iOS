import Foundation
import Vision
import CoreGraphics

/// Reads an image with Apple's on-device Vision framework. Nothing is sent anywhere: the image and
/// the recognised text stay in memory on the phone and are dropped when the scan ends.
nonisolated enum Recognizer {
    enum Failure: Error, Equatable {
        case tooMuchText, timedOut

        var message: String {
            switch self {
            case .tooMuchText: "This image has too much text to scan. Crop it to just the schedule."
            case .timedOut: "Reading this image took too long. Try cropping it to just the schedule."
            }
        }
    }

    /// Reads tables, then the text around them. Gives up after 90 seconds (the very first scan loads Apple's text model, which can take a while), and stops early when cancelled.
    static func read(_ image: CGImage, languages: [Locale.Language]) async throws -> ScanDocument {
        try await withThrowingTaskGroup(of: ScanDocument.self) { group in
            group.addTask { try await recognize(image, languages: languages) }
            group.addTask {
                try await Task.sleep(for: .seconds(90))
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    /// The weakest score among lines with some substance: a lone "9" scores low even when it's crisp.
    private static func score(_ lines: [RecognizedTextObservation]) -> Float {
        let substantial = lines.filter { ($0.topCandidates(1).first?.string.count ?? 0) >= 3 }
        return (substantial.isEmpty ? lines : substantial).map(\.confidence).min() ?? 1
    }

    private static func recognize(_ image: CGImage, languages: [Locale.Language]) async throws -> ScanDocument {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        if !languages.isEmpty { request.textRecognitionOptions.recognitionLanguages = languages }
        let observations = try await request.perform(on: image)
        try Task.checkCancellation()

        var doc = ScanDocument()
        for observation in observations {
            let container = observation.document
            if doc.title == nil, let title = container.title { doc.title = title.transcript }
            for table in container.tables {
                let rows = table.rows.map { row in
                    row.map { cell in
                        let text = cell.content.text
                        let confidence = score(text.lines)
                        return ScanDocument.Cell(text: text.transcript, confidence: confidence)
                    }
                }
                doc.tables.append(rows)
            }
            for paragraph in container.paragraphs {
                let confidence = score(paragraph.lines)
                for line in paragraph.transcript.split(whereSeparator: \.isNewline) {
                    doc.lines.append(.init(text: String(line), confidence: confidence))
                }
            }
        }

        // Nothing structured came back: fall back to plain lines, top to bottom.
        if doc.tables.isEmpty && doc.lines.isEmpty {
            var plain = RecognizeTextRequest()
            plain.recognitionLevel = .accurate
            plain.usesLanguageCorrection = true
            let lines = try await plain.perform(on: image)
            doc.lines = lines
                .sorted { a, b in
                    let ay = a.boundingBox.cgRect.midY, by = b.boundingBox.cgRect.midY
                    return abs(ay - by) > 0.01 ? ay > by : a.boundingBox.cgRect.minX < b.boundingBox.cgRect.minX
                }
                .compactMap { line in line.topCandidates(1).first.map { ScanDocument.Line(text: $0.string, confidence: line.confidence) } }
        }
        try Task.checkCancellation()
        guard doc.characterCount <= ScanLimits.maxCharacters else { throw Failure.tooMuchText }
        return doc
    }
}
