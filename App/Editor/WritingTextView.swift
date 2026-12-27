import SwiftUI
import UIKit
import UndertoneCore

/// The bridge between SwiftUI and the text view: selection, undo, and edits made by the app.
@Observable @MainActor
final class EditorController {
    @ObservationIgnored weak var textView: UITextView?
    private(set) var selection: TextRange = 0..<0
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var isEditing = false
    @ObservationIgnored var onMenu: ((MenuAction) -> Void)?
    enum MenuAction { case assistant, bookmark, note }

    var hasSelection: Bool { !selection.isEmpty }
    var text: String { textView?.text ?? "" }

    func refresh() {
        guard let v = textView else { return }
        let r = v.selectedRange.textRange
        if r != selection { selection = r }
        let undo = v.undoManager?.canUndo ?? false, redo = v.undoManager?.canRedo ?? false
        if undo != canUndo { canUndo = undo }
        if redo != canRedo { canRedo = redo }
        if v.isFirstResponder != isEditing { isEditing = v.isFirstResponder }
    }

    func undo() { textView?.undoManager?.undo(); refresh() }
    func redo() { textView?.undoManager?.redo(); refresh() }
    func focus() { textView?.becomeFirstResponder(); refresh() }
    func dismissKeyboard() { textView?.resignFirstResponder(); refresh() }
    func find() { textView?.findInteraction?.presentFindNavigator(showingReplace: true) }

    /// Replaces text as a single step that Undo can take back.
    func replace(_ range: TextRange, with new: String) {
        guard let v = textView,
              let a = v.position(from: v.beginningOfDocument, offset: range.lowerBound),
              let b = v.position(from: a, offset: range.count),
              let r = v.textRange(from: a, to: b) else { return }
        v.undoManager?.beginUndoGrouping()
        v.replace(r, withText: new)
        v.undoManager?.endUndoGrouping()
        refresh()
    }

    /// Turns the current text into `new`, touching only the part that differs.
    func become(_ new: String) {
        let old = text
        guard old != new else { return }
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        // Don't cut an emoji in half.
        if p > 0, UTF16.isLeadSurrogate(a[p - 1]) { p -= 1 }
        if s > 0, UTF16.isTrailSurrogate(a[a.count - s]) { s -= 1 }
        replace(p..<(a.count - s), with: String(decoding: b[p..<(b.count - s)], as: UTF16.self))
    }

    func select(_ range: TextRange, focus: Bool = true) {
        guard let v = textView else { return }
        let n = (v.text as NSString).length
        let lower = min(range.lowerBound, n)
        v.selectedRange = NSRange(location: lower, length: min(range.count, n - lower))
        if focus { v.becomeFirstResponder() }
        // A long chapter needs a moment to lay out before its far end can be scrolled to.
        DispatchQueue.main.async { v.scrollRangeToVisible(v.selectedRange) }
        refresh()
    }
}

struct EditorStyle: Equatable {
    var settings: EditorSettings
    var palette: Palette

    var attributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = settings.lineSpacing / 1.2
        p.paragraphSpacing = settings.size * settings.paragraphSpacing
        return [.font: settings.font.uiFont(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: settings.size)), .foregroundColor: palette.text, .paragraphStyle: p]
    }
}

/// A plain-text editor on UITextView, which handles chapters of tens of thousands of words.
struct WritingTextView: UIViewRepresentable {
    let sectionID: UUID
    let revision: Int
    let style: EditorStyle
    let annotations: [Annotation]
    let bottomSpace: CGFloat
    let controller: EditorController
    let load: () -> String
    let onChange: (String, UUID, [(range: TextRange, newLength: Int)]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView(usingTextLayoutManager: true)
        v.backgroundColor = .clear
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.isFindInteractionEnabled = true
        v.smartDashesType = .yes
        v.smartQuotesType = .yes
        v.autocapitalizationType = .sentences
        // Apple's Writing Tools show their result in a panel first instead of rewriting in place.
        v.writingToolsBehavior = .limited
        v.delegate = context.coordinator
        v.textStorage.delegate = context.coordinator
        v.accessibilityLabel = "Story text"
        controller.textView = v
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        controller.textView = v
        v.spellCheckingType = style.settings.spellCheck ? .yes : .no
        v.autocorrectionType = style.settings.autocorrect ? .default : .no
        v.tintColor = style.palette.accent
        v.keyboardAppearance = style.palette.isDark ? .dark : .light

        if c.section != sectionID {
            c.section = sectionID
            c.revision = revision
            c.style = style
            c.quietly {
                v.attributedText = NSAttributedString(string: load(), attributes: style.attributes)
                v.typingAttributes = style.attributes
                v.undoManager?.removeAllActions()
            }
            c.decorated = nil
            v.setContentOffset(.zero, animated: false)
            Task { @MainActor in controller.refresh() }
        } else if c.revision != revision {
            c.revision = revision
            let new = load()
            if v.text != new { c.quietly { controller.become(new) } }
        }
        if c.style != style {
            c.style = style
            let all = NSRange(location: 0, length: v.textStorage.length)
            v.textStorage.beginEditing()
            v.textStorage.setAttributes(style.attributes, range: all)
            v.textStorage.endEditing()
            v.typingAttributes = style.attributes
            c.decorated = nil
        }
        let side = max(style.settings.margin, (v.bounds.width - style.settings.maxWidth) / 2)
        let inset = UIEdgeInsets(top: 20, left: side, bottom: bottomSpace, right: side)
        if v.textContainerInset != inset { v.textContainerInset = inset }
        c.decorate(v, annotations, style.palette)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, @preconcurrency NSTextStorageDelegate {
        var parent: WritingTextView
        var section: UUID?
        var revision = 0
        var style: EditorStyle?
        var decorated: [Annotation]?
        private var edits: [(range: TextRange, newLength: Int)] = []
        private var quiet = false

        init(_ p: WritingTextView) { parent = p }

        /// Runs a change that didn't come from the person, so it isn't reported as typing.
        func quietly(_ body: () -> Void) {
            quiet = true
            body()
            quiet = false
            edits = []
        }

        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int) {
            guard !quiet, mask.contains(.editedCharacters) else { return }
            edits.append((range.location..<(range.location + max(0, range.length - delta)), range.length))
        }

        func textViewDidChange(_ v: UITextView) {
            guard !quiet, let section else { return }
            let e = edits
            edits = []
            parent.onChange(v.text, section, e)
            parent.controller.refresh()
        }
        func textViewDidChangeSelection(_ v: UITextView) { if !quiet { parent.controller.refresh() } }
        func textViewDidBeginEditing(_ v: UITextView) { parent.controller.refresh() }
        func textViewDidEndEditing(_ v: UITextView) { parent.controller.refresh() }

        func textView(_ v: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let send = parent.controller.onMenu
            var mine = [UIAction(title: "Bookmark", image: UIImage(systemName: "bookmark")) { _ in send?(.bookmark) }]
            if range.length > 0 {
                mine.insert(UIAction(title: "Edit with AI", image: UIImage(systemName: "wand.and.sparkles")) { _ in send?(.assistant) }, at: 0)
                mine.append(UIAction(title: "Add Note", image: UIImage(systemName: "note.text")) { _ in send?(.note) })
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: mine)] + suggestedActions)
        }

        /// Tints passages that carry a note.
        func decorate(_ v: UITextView, _ annotations: [Annotation], _ palette: Palette) {
            let notes = annotations.filter { $0.kind == .note }
            guard notes != decorated else { return }
            // While typing only positions move, and the tint moves with the text by itself.
            if let d = decorated, d.map(\.id) == notes.map(\.id) { decorated = notes; return }
            decorated = notes
            let n = v.textStorage.length
            v.textStorage.beginEditing()
            v.textStorage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: n))
            for a in notes where a.range.upperBound <= n {
                v.textStorage.addAttribute(.backgroundColor, value: palette.accent.withAlphaComponent(0.18), range: NSRange(a.range))
            }
            v.textStorage.endEditing()
            v.typingAttributes = parent.style.attributes
        }
    }
}
