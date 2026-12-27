import CoreText
import Foundation
import SwiftUI
import UIKit
import UndertoneCore
import UniformTypeIdentifiers

extension UTType {
    static let undertone = UTType(exportedAs: "app.undertone.backup")
    static let docx = UTType(filenameExtension: "docx") ?? .data
    static let markdownText = UTType(filenameExtension: "md") ?? .plainText
    static let importable: [UTType] = [.undertone, .plainText, .markdownText, .docx, .rtf]
}

enum Importer {
    enum Result { case backup(Data), story(title: String, chapters: [ChapterText]) }

    static func read(_ url: URL) throws -> Result {
        var data = Data()
        var failure: Error?
        var coordination: NSError?
        // Coordinated reading downloads files that are still in iCloud.
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { u in
            do { data = try Data(contentsOf: u) } catch { failure = error }
        }
        if let e = failure ?? coordination { throw e }
        let name = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "undertone": return .backup(data)
        case "docx":
            let r = try Documents.parseDocx(data, fallbackTitle: name)
            return .story(title: r.title, chapters: r.chapters)
        case "rtf":
            let s = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
            return .story(title: name, chapters: Documents.parsePlain(s, fallbackTitle: name))
        case "md", "markdown":
            let r = Documents.parseMarkdown(try decode(data), fallbackTitle: name)
            return .story(title: r.title, chapters: r.chapters)
        default:
            return .story(title: name, chapters: Documents.parsePlain(try decode(data), fallbackTitle: name))
        }
    }

    private static func decode(_ d: Data) throws -> String {
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]), let s = String(data: d, encoding: .utf16) { return s }
        if var s = String(data: d, encoding: .utf8) {
            if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
            return s
        }
        if let s = String(data: d, encoding: .windowsCP1252) { return s }
        throw Zip.ZipError.notZip
    }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, docx, markdown, text, backup
    var id: String { rawValue }
    var label: String {
        switch self { case .pdf: "PDF"; case .docx: "Word"; case .markdown: "Markdown"; case .text: "Plain text"; case .backup: "Undertone backup" }
    }
    var fileExtension: String {
        switch self { case .pdf: "pdf"; case .docx: "docx"; case .markdown: "md"; case .text: "txt"; case .backup: "undertone" }
    }
}

enum Exporter {
    /// Writes the file to a temporary folder and returns its address, ready for the share sheet.
    static func write(title: String, chapters: [ChapterText], format: ExportFormat, titles: Bool = true) throws -> URL {
        let data: Data
        switch format {
        case .text: data = Data(Documents.plainText(title: title, chapters: chapters, includeTitles: titles).utf8)
        case .markdown: data = Data(Documents.markdown(title: title, chapters: chapters).utf8)
        case .docx: data = Documents.docx(title: title, chapters: chapters)
        case .pdf: data = pdf(title: title, chapters: chapters)
        case .backup: throw Zip.ZipError.unsupported
        }
        return try save(data, name: title, ext: format.fileExtension)
    }

    static func save(_ data: Data, name: String, ext: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Export")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ").trimmed
        let url = dir.appendingPathComponent(String((safe.isEmpty ? "Story" : safe).prefix(80))).appendingPathExtension(ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// A4 pages in New York, with page numbers. Text is laid out by Core Text, so any length works.
    static func pdf(title: String, chapters: [ChapterText]) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let area = page.insetBy(dx: 78, dy: 84)
        let body = NSMutableParagraphStyle()
        body.lineHeightMultiple = 1.3
        body.paragraphSpacing = 7
        body.hyphenationFactor = 0.6
        let heading = NSMutableParagraphStyle()
        heading.paragraphSpacing = 22
        let serif = WritingFont.serif

        var pieces: [NSAttributedString] = []
        for (i, c) in chapters.enumerated() {
            let s = NSMutableAttributedString(string: "")
            if i == 0 { s.append(NSAttributedString(string: title + "\n", attributes: [.font: serif.uiFont(size: 26, bold: true), .paragraphStyle: heading, .foregroundColor: UIColor.black])) }
            if chapters.count > 1 { s.append(NSAttributedString(string: c.title + "\n", attributes: [.font: serif.uiFont(size: 17, bold: true), .paragraphStyle: heading, .foregroundColor: UIColor.black])) }
            let text = TextScan.paragraphs(c.text).map { c.text.slice($0) }.joined(separator: "\n")
            s.append(NSAttributedString(string: text, attributes: [.font: serif.uiFont(size: 11.5), .paragraphStyle: body, .foregroundColor: UIColor.black]))
            pieces.append(s)
        }

        let info = UIGraphicsPDFRendererFormat()
        info.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Undertone"]
        return UIGraphicsPDFRenderer(bounds: page, format: info).pdfData { context in
            var number = 0
            for piece in pieces where piece.length > 0 {
                let setter = CTFramesetterCreateWithAttributedString(piece as CFAttributedString)
                var at = 0
                while at < piece.length {
                    context.beginPage()
                    number += 1
                    let g = context.cgContext
                    g.saveGState()
                    g.textMatrix = .identity
                    g.translateBy(x: 0, y: page.height)
                    g.scaleBy(x: 1, y: -1)
                    let frame = CTFramesetterCreateFrame(setter, CFRange(location: at, length: 0), CGPath(rect: area, transform: nil), nil)
                    CTFrameDraw(frame, g)
                    g.restoreGState()
                    let label = "\(number)" as NSString
                    let font = serif.uiFont(size: 9)
                    let size = label.size(withAttributes: [.font: font])
                    label.draw(at: CGPoint(x: page.midX - size.width / 2, y: page.height - 50), withAttributes: [.font: font, .foregroundColor: UIColor.darkGray])
                    let drawn = CTFrameGetVisibleStringRange(frame).length
                    if drawn == 0 { break }
                    at += drawn
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
