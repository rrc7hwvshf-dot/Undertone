import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A chapter on its way in or out of the app.
public struct ChapterText: Equatable, Sendable {
    public var title: String
    public var text: String
    public init(title: String, text: String) { self.title = title; self.text = text }
}

public enum Documents {
    // MARK: Plain text and Markdown

    public static func plainText(title: String, chapters: [ChapterText], includeTitles: Bool = true) -> String {
        var parts: [String] = []
        if includeTitles, !title.isEmpty { parts.append(title) }
        for c in chapters {
            if includeTitles, chapters.count > 1, !c.title.isEmpty { parts.append(c.title) }
            parts.append(c.text.trimmed)
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    public static func markdown(title: String, chapters: [ChapterText]) -> String {
        var parts = ["# \(title)"]
        for c in chapters {
            if chapters.count > 1 { parts.append("## \(c.title)") }
            parts.append(c.text.trimmed)
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// Splits Markdown at level-one and level-two headings. Deeper headings stay in the text.
    public static func parseMarkdown(_ source: String, fallbackTitle: String) -> (title: String, chapters: [ChapterText]) {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        func heading(_ l: String) -> (Int, String)? {
            for level in 1...2 where l.hasPrefix(String(repeating: "#", count: level) + " ") {
                return (level, String(l.dropFirst(level + 1)).trimmed)
            }
            return nil
        }
        let h1 = lines.filter { heading($0)?.0 == 1 }.count
        var title = fallbackTitle
        var chapters: [ChapterText] = []
        var current = ChapterText(title: "", text: "")
        var body: [String] = []
        var titleTaken = false
        func close() {
            current.text = body.joined(separator: "\n").trimmed
            if !current.text.isEmpty || !current.title.isEmpty { chapters.append(current) }
            body = []
        }
        for l in lines {
            guard let (level, name) = heading(l) else { body.append(l); continue }
            if level == 1, h1 == 1, !titleTaken { title = name; titleTaken = true; continue }
            close()
            current = ChapterText(title: name, text: "")
        }
        close()
        if chapters.isEmpty { chapters = [ChapterText(title: title, text: "")] }
        for i in chapters.indices where chapters[i].title.isEmpty { chapters[i].title = chapters.count == 1 ? title : "Opening" }
        return (title, chapters)
    }

    /// Finds lines such as "Chapter 3" or "Chapter Three: The Library" standing alone in plain text.
    public static func parsePlain(_ source: String, fallbackTitle: String) -> [ChapterText] {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = text.components(separatedBy: "\n")
        func isHeading(_ l: String) -> Bool {
            let t = l.trimmed.lowercased()
            guard t.count <= 60 else { return false }
            if ["prologue", "epilogue"].contains(t) { return true }
            guard t.hasPrefix("chapter ") || t.hasPrefix("part ") else { return false }
            guard let last = t.last, !".!?,;".contains(last) else { return false }
            let second = t.split(separator: " ").dropFirst().first.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? ""
            let numbers: Set<String> = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]
            return Int(second) != nil || numbers.contains(second) || (!second.isEmpty && second.allSatisfy { "ivxlc".contains($0) })
        }
        guard lines.filter(isHeading).count >= 2 else { return [ChapterText(title: fallbackTitle, text: text.trimmed)] }
        var out: [ChapterText] = [], title = "Opening", body: [String] = []
        func close() {
            let t = body.joined(separator: "\n").trimmed
            if !t.isEmpty || title != "Opening" { out.append(ChapterText(title: title, text: t)) }
            body = []
        }
        for l in lines {
            if isHeading(l) { close(); title = l.trimmed } else { body.append(l) }
        }
        close()
        return out
    }

    // MARK: DOCX

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            // Control characters are not allowed in XML and make Word refuse the whole file.
            case _ where c.value < 32 && c != "\t": continue
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    /// Runs with **bold** and *italic* turned into real formatting.
    static func runs(_ line: String) -> [(text: String, bold: Bool, italic: Bool)] {
        var out: [(String, Bool, Bool)] = []
        var bold = false, italic = false, buffer = ""
        let c = Array(line)
        func flush() { if !buffer.isEmpty { out.append((buffer, bold, italic)); buffer = "" } }
        func closes(_ mark: String, after i: Int) -> Bool {
            guard i < c.count, !c[i].isWhitespace else { return false }
            return String(c[i...]).contains(mark)
        }
        var i = 0
        while i < c.count {
            if c[i] == "*", i + 1 < c.count, c[i + 1] == "*", bold || closes("**", after: i + 2) {
                flush(); bold.toggle(); i += 2
            } else if c[i] == "*", italic || closes("*", after: i + 1) {
                flush(); italic.toggle(); i += 1
            } else { buffer.append(c[i]); i += 1 }
        }
        flush()
        return out
    }

    public static func docx(title: String, chapters: [ChapterText]) -> Data {
        func p(_ text: String, style: String? = nil, pageBreak: Bool = false) -> String {
            var props = ""
            if let style { props += "<w:pStyle w:val=\"\(style)\"/>" }
            if pageBreak { props += "<w:pageBreakBefore/>" }
            let body = runs(text).map { r in
                let f = (r.bold ? "<w:b/>" : "") + (r.italic ? "<w:i/>" : "")
                return "<w:r>\(f.isEmpty ? "" : "<w:rPr>\(f)</w:rPr>")<w:t xml:space=\"preserve\">\(escape(r.text))</w:t></w:r>"
            }.joined()
            return "<w:p>\(props.isEmpty ? "" : "<w:pPr>\(props)</w:pPr>")\(body)</w:p>"
        }
        var body = p(title, style: "Title")
        for (i, c) in chapters.enumerated() {
            if chapters.count > 1 { body += p(c.title, style: "Heading1", pageBreak: i > 0) }
            for line in c.text.trimmed.components(separatedBy: "\n") where !line.trimmed.isEmpty { body += p(line) }
        }
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        func style(_ id: String, _ name: String, _ size: Int, before: Int, after: Int, extra: String = "") -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:pPr><w:keepNext/><w:spacing w:before=\"\(before)\" w:after=\"\(after)\"/>\(extra)</w:pPr><w:rPr><w:b/><w:sz w:val=\"\(size)\"/></w:rPr></w:style>"
        }
        let styles = head + "<w:styles \(ns)><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Georgia\" w:hAnsi=\"Georgia\" w:cs=\"Georgia\"/><w:sz w:val=\"24\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"160\" w:line=\"336\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style>"
            + style("Title", "Title", 48, before: 0, after: 480) + style("Heading1", "heading 1", 32, before: 0, after: 320, extra: "<w:outlineLvl w:val=\"0\"/>") + "</w:styles>"
        let document = head + "<w:document \(ns)><w:body>\(body)<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        return Zip.write([
            .init("[Content_Types].xml", head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/></Types>"),
            .init("_rels/.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            .init("word/_rels/document.xml.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/></Relationships>"),
            .init("word/document.xml", document),
            .init("word/styles.xml", styles),
        ])
    }

    public static func parseDocx(_ data: Data, fallbackTitle: String) throws -> (title: String, chapters: [ChapterText]) {
        guard let xml = try Zip.read(data).first(where: { $0.name == "word/document.xml" }) else { throw Zip.ZipError.notZip }
        let reader = DocxReader()
        let parser = XMLParser(data: xml.data)
        parser.delegate = reader
        guard parser.parse() else { throw Zip.ZipError.damaged }
        var title = fallbackTitle, chapters: [ChapterText] = [], current = ChapterText(title: "", text: ""), body: [String] = []
        func close() {
            current.text = body.joined(separator: "\n\n").trimmed
            if !current.text.isEmpty || !current.title.isEmpty { chapters.append(current) }
            body = []
        }
        for (style, text) in reader.paragraphs {
            let s = style.lowercased()
            if s == "title", !text.trimmed.isEmpty { title = text.trimmed }
            else if s == "heading1" || s == "heading 1" || s == "kop1", !text.trimmed.isEmpty { close(); current = ChapterText(title: text.trimmed, text: "") }
            else if !text.trimmed.isEmpty { body.append(text) }
        }
        close()
        if chapters.isEmpty { chapters = [ChapterText(title: title, text: "")] }
        for i in chapters.indices where chapters[i].title.isEmpty { chapters[i].title = chapters.count == 1 ? title : "Opening" }
        return (title, chapters)
    }

    private final class DocxReader: NSObject, XMLParserDelegate {
        var paragraphs: [(style: String, text: String)] = []
        private var text = "", style = "", inText = false, deleted = 0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            switch name {
            case "w:p": text = ""; style = ""
            case "w:pStyle": style = attributes["w:val"] ?? ""
            case "w:t": inText = true
            case "w:tab": if !inText, !text.isEmpty { text += "\t" }
            case "w:br", "w:cr": if attributes["w:type"] == nil { text += "\n" }
            case "w:del": deleted += 1
            default: break
            }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "w:p": paragraphs.append((style, text)); text = ""
            case "w:t": inText = false
            case "w:del": deleted -= 1
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { if inText, deleted == 0 { text += s } }
    }
}

/// The portable backup format: a ZIP whose chapters are plain text, so the writing is readable
/// even without this app.
public enum BackupArchive {
    struct Manifest: Codable { var format = 1; var projects: [UUID]; var exported: Date }

    public static func export(_ ids: [UUID], from library: Library) throws -> Data {
        var entries: [Zip.Entry] = []
        var done: [UUID] = []
        for id in ids {
            let loaded = try library.open(id)
            let base = "projects/\(id.uuidString)/"
            entries.append(.init(base + "project.json", try LenientJSON.encode(loaded.project)))
            for s in loaded.project.sections {
                entries.append(.init(base + "sections/\(s.id.uuidString).txt", loaded.texts[s.id] ?? ""))
                if let n = library.narration(project: id, section: s.id) { entries.append(.init(base + "narration/\(s.id.uuidString).txt", n)) }
                for v in library.versions(project: id, section: s.id) where v.reason == .manual {
                    entries.append(.init(base + "versions/\(s.id.uuidString)/\(v.id.uuidString).json", try LenientJSON.encode(v)))
                }
            }
            done.append(id)
        }
        entries.insert(.init("undertone.json", try LenientJSON.encode(Manifest(projects: done, exported: Date()))), at: 0)
        return Zip.write(entries)
    }

    /// Imports as new copies when a project with the same id already exists, so nothing is overwritten.
    @discardableResult
    public static func restore(_ data: Data, into library: Library) throws -> [Project] {
        let entries = try Zip.read(data)
        let files = Dictionary(entries.map { ($0.name, $0.data) }, uniquingKeysWith: { a, _ in a })
        guard let m = files["undertone.json"] else { throw Zip.ZipError.notZip }
        let manifest = try LenientJSON.decode(Manifest.self, from: m)
        let existing = Set(library.list().projects.map(\.id))
        var out: [Project] = []
        for id in manifest.projects {
            let base = "projects/\(id.uuidString)/"
            guard let d = files[base + "project.json"] else { throw Zip.ZipError.damaged }
            var p = try LenientJSON.decode(Project.self, from: d, defaults: Project(title: "Untitled", kind: .single))
            var texts: [UUID: String] = [:]
            for s in p.sections { texts[s.id] = files[base + "sections/\(s.id.uuidString).txt"].map { String(decoding: $0, as: UTF8.self) } ?? "" }
            if existing.contains(p.id) { p.id = UUID(); p.title += " (restored)" }
            p = try library.create(p, texts: texts)
            for s in p.sections {
                if let n = files[base + "narration/\(s.id.uuidString).txt"] { try library.saveNarration(String(decoding: n, as: UTF8.self), project: p.id, section: s.id) }
                let prefix = base + "versions/\(s.id.uuidString)/"
                for (name, d) in files where name.hasPrefix(prefix) {
                    if let v = try? LenientJSON.decode(DraftVersion.self, from: d) {
                        try library.snapshot(v.text, project: p.id, section: s.id, reason: .manual, label: v.label, date: v.date)
                    }
                }
            }
            out.append(p)
        }
        return out
    }
}
