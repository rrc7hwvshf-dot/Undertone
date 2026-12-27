import XCTest
@testable import UndertoneCore

final class StorageTests: XCTestCase {
    var root: URL!
    var library: Library!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("undertone-\(UUID().uuidString)")
        library = try Library(root: root)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func make(_ texts: [String]) throws -> Project {
        var p = Project(title: "Test", kind: .book)
        p.sections = texts.indices.map { Chapter(title: "Chapter \($0 + 1)") }
        return try library.create(p, texts: Dictionary(uniqueKeysWithValues: zip(p.sections.map(\.id), texts)))
    }
    private func sectionFile(_ p: Project, _ i: Int) -> URL { library.folder(p.id).appendingPathComponent("sections/\(p.sections[i].id).txt") }

    func testRoundTripAndRelaunch() throws {
        let p = try make(["First “chapter” 😀", "Second"])
        try library.saveText("First, changed", project: p.id, section: p.sections[0].id)
        let again = try Library(root: root).open(p.id)
        XCTAssertEqual(again.texts[p.sections[0].id], "First, changed")
        XCTAssertEqual(again.project.sections.map(\.title), ["Chapter 1", "Chapter 2"])
        XCTAssertTrue(again.recoveryNotes.isEmpty)
    }

    func testDamagedChapterComesBackFromBackup() throws {
        let p = try make(["one"])
        try library.saveText("two", project: p.id, section: p.sections[0].id)
        try Data([0xFF, 0xFE, 0x80]).write(to: sectionFile(p, 0))
        let r = try library.open(p.id)
        XCTAssertEqual(r.texts[p.sections[0].id], "one")
        XCTAssertEqual(r.recoveryNotes.count, 1)
    }

    func testMissingChapterComesBackFromDraft() throws {
        let p = try make(["one"])
        try library.snapshot("saved draft", project: p.id, section: p.sections[0].id, reason: .automatic)
        try FileManager.default.removeItem(at: sectionFile(p, 0))
        XCTAssertEqual(try library.open(p.id).texts[p.sections[0].id], "saved draft")
    }

    func testLostOutlineIsRebuiltFromChapters() throws {
        let p = try make(["alpha", "beta"])
        let m = library.folder(p.id).appendingPathComponent("project.json")
        try Data("{broken".utf8).write(to: m)
        try? FileManager.default.removeItem(at: AtomicFile.backupURL(m))
        XCTAssertEqual(library.list().damaged, [p.id.uuidString])
        let r = try library.open(p.id)
        XCTAssertEqual(Set(r.texts.values), ["alpha", "beta"])
        XCTAssertFalse(r.recoveryNotes.isEmpty)
    }

    func testOrphanChapterIsFoundAndHalfWrittenFilesAreIgnored() throws {
        let p = try make(["alpha"])
        try library.saveText("orphan", project: p.id, section: UUID())
        let junk = library.folder(p.id).appendingPathComponent("sections/.x.txt.1234.tmp")
        try Data("half".utf8).write(to: junk)
        let r = try library.open(p.id)
        XCTAssertEqual(r.project.sections.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: junk.path))
    }

    func testRemovedChapterCanBeRestored() throws {
        let p = try make(["alpha", "beta"])
        try library.removeSection(p.sections[1], text: "beta", project: p.id)
        var q = p; q.sections.removeLast(); try library.saveManifest(q)
        XCTAssertEqual(try library.open(p.id).project.sections.count, 1)
        XCTAssertEqual(library.removedSections(project: p.id).first?.text, "beta")
        let back = try library.restoreSection(p.sections[1].id, project: p.id)
        XCTAssertEqual(back.text, "beta")
        XCTAssertEqual(try library.text(project: p.id, section: p.sections[1].id), "beta")
        XCTAssertTrue(library.removedSections(project: p.id).isEmpty)
    }

    func testTrash() throws {
        let p = try make(["alpha"])
        try library.trash(p.id)
        XCTAssertTrue(library.list().projects.isEmpty)
        library.emptyOldTrash()
        XCTAssertEqual(library.trashed().count, 1)
        try library.restore(p.id)
        XCTAssertEqual(try library.open(p.id).texts[p.sections[0].id], "alpha")
        try library.trash(p.id)
        library.emptyOldTrash(now: Date().addingTimeInterval(40 * 86400))
        XCTAssertTrue(library.trashed().isEmpty)
    }

    func testVersions() throws {
        let p = try make(["alpha"]), s = p.sections[0].id
        XCTAssertTrue(try library.snapshot("a", project: p.id, section: s, reason: .automatic))
        XCTAssertFalse(try library.snapshot("a", project: p.id, section: s, reason: .automatic))
        try library.snapshot("named", project: p.id, section: s, reason: .manual, label: "Keep", date: Date(timeIntervalSince1970: 0))
        for i in 0..<60 { try library.snapshot("v\(i)", project: p.id, section: s, reason: .automatic) }
        let v = library.versions(project: p.id, section: s)
        XCTAssertEqual(v.first?.text, "v59")
        XCTAssertTrue(v.contains { $0.label == "Keep" })
        XCTAssertLessThanOrEqual(v.count, 43)
    }

    func testOldProjectFileStillOpens() throws {
        let p = try make(["alpha"])
        let url = library.folder(p.id).appendingPathComponent("project.json")
        var o = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        o["settings"] = ["wordGoal": 900]; o["checklist"] = nil
        try JSONSerialization.data(withJSONObject: o).write(to: url)
        let r = try library.open(p.id)
        XCTAssertEqual(r.project.settings.wordGoal, 900)
        XCTAssertTrue(r.project.settings.usePlanningContext)
        XCTAssertEqual(r.project.id, p.id)
    }

    func testDuplicateIsIndependent() throws {
        let p = try make(["alpha"])
        let d = try library.duplicate(p.id, title: "Copy")
        try library.saveText("changed", project: d.id, section: d.sections[0].id)
        XCTAssertEqual(try library.text(project: p.id, section: p.sections[0].id), "alpha")
    }

    func testBackupRestoresEverythingWithoutOverwriting() throws {
        let p = try make(["alpha", "beta"]), s = p.sections[0].id
        try library.saveNarration("alpha ⟦pause⟧", project: p.id, section: s)
        try library.snapshot("first", project: p.id, section: s, reason: .manual, label: "Draft one")
        let data = try BackupArchive.export([p.id], from: library)
        let copy = try BackupArchive.restore(data, into: library)[0]
        XCTAssertNotEqual(copy.id, p.id)
        XCTAssertEqual(library.list().projects.count, 2)
        let other = try Library(root: root.appendingPathComponent("other"))
        let r = try BackupArchive.restore(data, into: other)[0]
        XCTAssertEqual(r.id, p.id)
        XCTAssertEqual(other.narration(project: r.id, section: s), "alpha ⟦pause⟧")
        XCTAssertEqual(other.versions(project: r.id, section: s).first?.label, "Draft one")
        XCTAssertThrowsError(try BackupArchive.restore(Data("nope".utf8), into: other))
        XCTAssertNotNil(try library.dailyBackup())
        XCTAssertNil(try library.dailyBackup())
    }

    func testDamagedZipIsRejected() {
        var d = Zip.write([.init("a.txt", "hello world")])
        d[38] ^= 0xFF
        XCTAssertThrowsError(try Zip.read(d))
        XCTAssertThrowsError(try Zip.read(d.prefix(40)))
    }

    func testDocxRoundTrip() throws {
        let chapters = [ChapterText(title: "One & <two>", text: "Hello **bold** and *soft* 2 * 3.\n\nSecond “para”."), ChapterText(title: "Next", text: "End.")]
        let r = try Documents.parseDocx(Documents.docx(title: "My Story", chapters: chapters), fallbackTitle: "x")
        XCTAssertEqual(r.title, "My Story")
        XCTAssertEqual(r.chapters.map(\.title), ["One & <two>", "Next"])
        XCTAssertEqual(r.chapters[0].text, "Hello bold and soft 2 * 3.\n\nSecond “para”.")
    }

    func testMarkdownAndPlainImport() {
        let md = Documents.markdown(title: "T", chapters: [.init(title: "A", text: "x"), .init(title: "B", text: "### deep\ny")])
        let r = Documents.parseMarkdown(md, fallbackTitle: "f")
        XCTAssertEqual(r.title, "T")
        XCTAssertEqual(r.chapters, [.init(title: "A", text: "x"), .init(title: "B", text: "### deep\ny")])
        XCTAssertEqual(Documents.parseMarkdown("just text", fallbackTitle: "f").chapters, [.init(title: "f", text: "just text")])
        let plain = Documents.parsePlain("Chapter 1\nHello.\n\nChapter Two: Home\nChapter one was over.\nBye.", fallbackTitle: "f")
        XCTAssertEqual(plain.map(\.title), ["Chapter 1", "Chapter Two: Home"])
        XCTAssertEqual(Documents.parsePlain("Part of me left.\nChapter closed.", fallbackTitle: "f").count, 1)
    }
}
