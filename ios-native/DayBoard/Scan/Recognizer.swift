import Foundation
import Vision
import CoreGraphics
import CoreImage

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

    /// Straightens a photographed page, reads it, and tries the other ways up if hardly anything was readable.
    private static func recognize(_ picture: CGImage, languages: [Locale.Language]) async throws -> ScanDocument {
        var image = picture
        var best = try await page(picture, languages: languages)
        // Straightening can cut writing off, so it only wins when it loses nothing.
        if let flat = await straightened(picture) {
            let found = try await page(flat, languages: languages)
            if Double(found.letters) >= Double(best.letters) * 0.97 { best = found; image = flat }
        }
        if best.letters < 12 {
            // A picture lying on its side or upside down.
            var turned = image
            for _ in 0..<3 {
                try Task.checkCancellation()
                guard let next = ImageGate.rotateClockwise(turned) else { break }
                turned = next
                let found = try await page(turned, languages: languages)
                if found.letters > best.letters * 2, found.letters >= 12 { best = found; break }
            }
        }
        guard best.characterCount <= ScanLimits.maxCharacters else { throw Failure.tooMuchText }
        return best
    }

    /// A sheet of paper photographed at an angle, flattened to a straight page. Nil for screenshots and
    /// pictures where no clear sheet stands out.
    private static func straightened(_ image: CGImage) async -> CGImage? {
        guard let page = try? await DetectDocumentSegmentationRequest().perform(on: image), page.confidence > 0.8 else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        func point(_ p: NormalizedPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }
        let tl = point(page.topLeft), tr = point(page.topRight), bl = point(page.bottomLeft), br = point(page.bottomRight)
        let area = abs((tl.x * tr.y - tr.x * tl.y) + (tr.x * br.y - br.x * tr.y) + (br.x * bl.y - bl.x * br.y) + (bl.x * tl.y - tl.x * bl.y)) / 2 / (w * h)
        // Too small to be the page, or already the whole picture.
        guard area > 0.3, area < 0.95 else { return nil }
        // Already straight (a grid drawn on a screenshot): nothing to fix.
        let tilt = max(abs(tl.y - tr.y) / h, abs(bl.y - br.y) / h, abs(tl.x - bl.x) / w, abs(tr.x - br.x) / w)
        guard tilt > 0.015 else { return nil }
        let corrected = CIImage(cgImage: image).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": CIVector(cgPoint: tl), "inputTopRight": CIVector(cgPoint: tr),
            "inputBottomLeft": CIVector(cgPoint: bl), "inputBottomRight": CIVector(cgPoint: br)])
        guard corrected.extent.width > 200, corrected.extent.height > 200 else { return nil }
        return CIContext().createCGImage(corrected, from: corrected.extent)
    }

    private static func page(_ image: CGImage, languages: [Locale.Language]) async throws -> ScanDocument {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        if !languages.isEmpty { request.textRecognitionOptions.recognitionLanguages = languages }
        var text = RecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        let documentRequest = request, textRequest = text
        // Both readers at once: one understands tables and paragraphs, the other finds every line and its size.
        async let documents = documentRequest.perform(on: image)
        async let plain = textRequest.perform(on: image)
        let observations = try await documents
        let lines = ((try? await plain) ?? [])
        try Task.checkCancellation()

        var heights: [String: Double] = [:]
        for line in lines {
            if let words = line.topCandidates(1).first?.string { heights[MatchText.normalize(words)] = line.boundingBox.cgRect.height }
        }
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
                    doc.lines.append(.init(text: String(line), confidence: confidence, height: heights[MatchText.normalize(String(line))] ?? 0))
                }
            }
        }

        // The document reader found no table and missed a good part of the writing (flyers, chats): use
        // the plain lines, top to bottom and left to right.
        let plainLetters = lines.reduce(0) { $0 + ($1.topCandidates(1).first?.string.filter(\.isLetter).count ?? 0) }
        if doc.tables.isEmpty, Double(plainLetters) > Double(doc.letters) * 1.25 {
            doc.lines = lines
                .sorted { a, b in
                    let x = a.boundingBox.cgRect, y = b.boundingBox.cgRect
                    return abs(x.midY - y.midY) > min(x.height, y.height) * 0.5 ? x.midY > y.midY : x.minX < y.minX
                }
                .compactMap { line in line.topCandidates(1).first.map {
                    ScanDocument.Line(text: $0.string, confidence: line.confidence, height: line.boundingBox.cgRect.height)
                } }
        } else if !doc.tables.isEmpty {
            // A heading above a table ("March 2027") is sometimes left out, and the dates depend on it.
            let seen = MatchText.normalize(([doc.title ?? ""] + doc.lines.map(\.text) + doc.tables.flatMap { $0.flatMap { $0.map(\.text) } }).joined(separator: " "))
            for line in lines {
                guard let words = line.topCandidates(1).first?.string, words.count >= 4, !seen.contains(MatchText.normalize(words)) else { continue }
                doc.lines.insert(.init(text: words, confidence: line.confidence, height: line.boundingBox.cgRect.height), at: 0)
            }
        }
        return doc
    }
}

private nonisolated extension ScanDocument {
    /// How much writing was found, not counting numbers and marks.
    var letters: Int {
        lines.reduce(0) { $0 + $1.text.filter(\.isLetter).count } + tables.reduce(0) { $0 + $1.reduce(0) { $0 + $1.reduce(0) { $0 + $1.text.filter(\.isLetter).count } } }
    }
}
