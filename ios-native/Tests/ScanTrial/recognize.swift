import Foundation
import Vision
import ImageIO
// Phase 0 trial: run Apple's on-device document (table) and text recognition and print what comes back.
func load(_ path: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2560,
                                 kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)!
}
func clean(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " / ") }
for path in CommandLine.arguments.dropFirst() {
    let image = load(path)
    print("\n=== \(URL(fileURLWithPath: path).lastPathComponent)  (\(image.width)x\(image.height))")
    var t0 = Date()
    let docs = try await RecognizeDocumentsRequest().perform(on: image)
    let docTime = Date().timeIntervalSince(t0)
    t0 = Date()
    var text = RecognizeTextRequest(); text.recognitionLevel = .accurate; text.usesLanguageCorrection = true
    let lines = try await text.perform(on: image)
    let textTime = Date().timeIntervalSince(t0)
    print(String(format: "time: documents %.2fs, text %.2fs; text lines: %d", docTime, textTime, lines.count))
    for doc in docs {
        let d = doc.document
        if let title = d.title { print("title: \(clean(title.transcript))") }
        print("tables: \(d.tables.count), lists: \(d.lists.count), paragraphs: \(d.paragraphs.count)")
        for (ti, table) in d.tables.enumerated() {
            print("-- table \(ti): \(table.rows.count) rows x \(table.columns.count) cols")
            for row in table.rows {
                print("   | " + row.map { c in
                    let span = c.columnRange.count > 1 || c.rowRange.count > 1 ? "[r\(c.rowRange) c\(c.columnRange)]" : ""
                    return clean(c.content.text.transcript) + span } .joined(separator: " | "))
            }
        }
        for list in d.lists { print("-- list: " + list.items.map { clean($0.itemString) }.joined(separator: " || ")) }
        if d.tables.isEmpty { for p in d.paragraphs { print("   para: \(clean(p.transcript))") } }
        let found = d.text.detectedData.map { "\($0.match.details)" }
        if !found.isEmpty { print("detected: " + found.prefix(12).map { String($0.prefix(400)) }.joined(separator: "\n          ")) }
    }
    let low = lines.filter { $0.confidence < 0.5 }.map { $0.topCandidates(1).first?.string ?? "" }
    if !low.isEmpty { print("low-confidence lines: \(low)") }
}
