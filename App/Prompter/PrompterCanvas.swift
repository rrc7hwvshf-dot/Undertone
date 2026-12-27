import SwiftUI
import UIKit
import UndertoneCore

/// Colours and type for the reading screen.
struct PrompterLook: Equatable {
    var font: UIFont
    var bold: UIFont
    var title: UIFont
    var lineSpacing: CGFloat
    var text: UIColor
    var accent: UIColor

    init(_ s: PrompterSettings, _ p: Palette) {
        font = s.font.uiFont(size: s.size)
        bold = s.font.uiFont(size: s.size, bold: true)
        title = s.font.uiFont(size: s.size * 0.62, bold: true)
        lineSpacing = s.lineSpacing
        text = s.background == .black ? UIColor(hex: 0xF4F4EF) : p.text
        accent = s.background == .black ? Palette.ink.accent : p.accent
    }
}

/// One paragraph, laid out once and redrawn only when a word's visibility changes.
private final class ParagraphView: UIView {
    let paragraph: ScriptParagraph
    let storage: NSTextStorage
    let manager = NSLayoutManager()
    let container: NSTextContainer
    /// Glyphs belonging to each word, including any marker that follows it.
    private var glyphs: [NSRange] = []
    /// Line number of each word, and each line's vertical extent.
    private(set) var lineOfWord: [Int] = []
    private(set) var lines: [ClosedRange<CGFloat>] = []
    private(set) var firstWordOfLine: [Int] = []
    private(set) var height: CGFloat = 0
    private var alphas: [UInt8] = []
    private var active = -1
    private let accent: UIColor

    init(_ p: ScriptParagraph, width: CGFloat, look: PrompterLook) {
        paragraph = p
        accent = look.accent
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = look.lineSpacing / 1.2
        style.lineBreakStrategy = .standard
        storage = NSTextStorage(string: p.text, attributes: [.font: p.isTitle ? look.title : look.font, .foregroundColor: p.isTitle ? look.accent : look.text, .paragraphStyle: style])
        for w in p.words where w.emphasized { storage.addAttributes([.font: look.bold, .foregroundColor: look.accent], range: NSRange(w.range)) }
        for s in p.symbols { storage.addAttributes([.foregroundColor: look.accent, .font: look.title], range: NSRange(s)) }
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        super.init(frame: .zero)
        manager.ensureLayout(for: container)
        height = ceil(manager.usedRect(for: container).height)

        let length = storage.length
        for (i, w) in p.words.enumerated() {
            let from = i == 0 ? 0 : w.range.lowerBound, to = i + 1 < p.words.count ? p.words[i + 1].range.lowerBound : length
            glyphs.append(manager.glyphRange(forCharacterRange: NSRange(location: from, length: max(0, to - from)), actualCharacterRange: nil))
        }
        var starts: [Int] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, range, _ in
            self.lines.append(rect.minY...max(rect.minY, rect.maxY))
            starts.append(range.location)
        }
        var line = 0
        for (i, w) in p.words.enumerated() {
            // A word belongs to the line where it starts, not where its leading space sits.
            let g = manager.glyphIndexForCharacter(at: min(w.range.lowerBound, max(0, length - 1)))
            while line + 1 < starts.count, starts[line + 1] <= g { line += 1 }
            lineOfWord.append(line)
            while firstWordOfLine.count <= line { firstWordOfLine.append(i) }
        }
        frame.size = CGSize(width: width, height: height + 8)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = p.text
        accessibilityTraits = p.isTitle ? .header : .staticText
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Visibility from 0 to 1 per word. Rounded, so a settled paragraph costs nothing.
    func show(_ values: [CGFloat], highlight: Int) {
        let new = values.map { UInt8(max(0, min(1, $0)) * 40) }
        guard new != alphas || highlight != active else { return }
        alphas = new
        active = highlight
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext(), alphas.count == glyphs.count else { return }
        var i = 0
        while i < glyphs.count {
            var j = i + 1, run = glyphs[i]
            while j < glyphs.count, alphas[j] == alphas[i] { run = NSUnionRange(run, glyphs[j]); j += 1 }
            if alphas[i] > 0 {
                g.saveGState()
                g.setAlpha(CGFloat(alphas[i]) / 40)
                manager.drawGlyphs(forGlyphRange: run, at: .zero)
                g.restoreGState()
            }
            i = j
        }
        if active >= 0, active < glyphs.count {
            let r = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: NSRange(paragraph.words[active].range), actualCharacterRange: nil), in: container)
            g.setFillColor(accent.cgColor)
            g.fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 3))
        }
    }
}

/// The reading surface. It keeps only the paragraphs near the reader, so a novel scrolls as smoothly as a page.
final class PrompterCanvas: UIView {
    weak var engine: PrompterEngine? { didSet { if engine !== oldValue { rebuild(); at = (0, 0) } } }
    var look: PrompterLook? { didSet { if look != oldValue { rebuild() } } }
    var onKey: ((Key) -> Void)?
    var onTap: (() -> Void)?
    var onPinch: ((CGFloat, Bool) -> Void)?
    enum Key { case toggle, next, previous, faster, slower, bookmark, restart, close, controls }

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var views: [Int: ParagraphView] = [:]
    private var built: CGFloat = 0
    /// What sits on the reading line: a paragraph and a distance into it.
    private var at: (p: Int, y: CGFloat) = (0, 0)
    private var settled = false
    private var dragging = false
    private var gap: CGFloat { (look?.font.pointSize ?? 30) * 0.7 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned)))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Life

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        takeKeys()
        last = 0
        // The proxy avoids the display link keeping the screen alive for ever.
        let l = CADisplayLink(target: LinkProxy(self), selector: #selector(LinkProxy.tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != built { rebuild() }
    }

    private func rebuild() {
        views.values.forEach { $0.removeFromSuperview() }
        views = [:]
        built = bounds.width
        settled = false
    }

    private func view(_ i: Int) -> ParagraphView? {
        if let v = views[i] { return v }
        guard let engine, let look, engine.script.paragraphs.indices.contains(i), bounds.width > 80 else { return nil }
        let side: CGFloat = max(24, safeAreaInsets.left + 16)
        let v = ParagraphView(engine.script.paragraphs[i], width: min(bounds.width - side * 2, 1000), look: look)
        views[i] = v
        addSubview(v)
        return v
    }

    // MARK: Frame

    fileprivate func step(_ l: CADisplayLink) {
        let dt = last == 0 ? 0 : min(0.1, l.targetTimestamp - last)
        last = l.targetTimestamp
        guard let engine, engine.script.wordCount > 0 else { return }
        if !dragging { engine.tick(dt) }
        guard let goal = target(engine) else { return }
        if !settled { at = goal; settled = true }
        else if !dragging { ease(to: goal, dt: dt, scrolling: engine.settings.mode == .scroll) }
        place(engine)
    }

    /// Where the reading line should be now.
    private func target(_ e: PrompterEngine) -> (p: Int, y: CGFloat)? {
        let clock = e.clock, w = clock.word, p = e.script.paragraph(ofWord: w)
        guard let v = view(p), !v.lines.isEmpty else { return nil }
        let local = w - v.paragraph.firstWord, line = v.lineOfWord[local], box = v.lines[line]
        let middle = (box.lowerBound + box.upperBound) / 2
        guard e.settings.mode == .scroll else { return (p, middle) }
        // Glide from this line to the next at the pace the words are spoken.
        let first = v.paragraph.firstWord + v.firstWordOfLine[line]
        let isLast = line + 1 >= v.firstWordOfLine.count
        let end = isLast ? v.paragraph.firstWord + v.paragraph.words.count : v.paragraph.firstWord + v.firstWordOfLine[line + 1]
        let a = e.script.startTimes[first], b = e.script.startTimes[end]
        let share = b > a ? CGFloat(min(1, max(0, (clock.time - a) / (b - a)))) : 0
        let nextTop = isLast ? v.height + gap : v.lines[line + 1].lowerBound
        return (p, box.lowerBound + share * (nextTop - box.lowerBound))
    }

    private func distance(from a: (p: Int, y: CGFloat), to b: (p: Int, y: CGFloat)) -> CGFloat? {
        guard abs(a.p - b.p) <= 3 else { return nil }
        var d = b.y - a.y
        if a.p < b.p { for i in a.p..<b.p { d += (view(i)?.height ?? 0) + gap } }
        if b.p < a.p { for i in b.p..<a.p { d -= (view(i)?.height ?? 0) + gap } }
        return d
    }

    private func ease(to goal: (p: Int, y: CGFloat), dt: Double, scrolling: Bool) {
        guard let d = distance(from: at, to: goal), abs(d) < bounds.height * 1.5 else {
            at = goal
            return
        }
        move(by: d * (1 - exp(-dt * (scrolling ? 6 : 5))))
    }

    private func move(by d: CGFloat) {
        at.y += d
        let count = engine?.script.paragraphs.count ?? 0
        while let v = view(at.p), at.y > v.height + gap, at.p + 1 < count { at.y -= v.height + gap; at.p += 1 }
        while at.y < 0, at.p > 0, let v = view(at.p - 1) { at.p -= 1; at.y += v.height + gap }
        if at.p == 0 { at.y = max(0, at.y) }
        if at.p == count - 1, let v = view(at.p) { at.y = min(at.y, v.height) }
    }

    private func place(_ e: PrompterEngine) {
        let anchor = bounds.height * e.settings.anchor
        guard let here = view(at.p) else { return }
        // Everything before this word counts as read.
        let word = e.clock.word
        var readTo = word
        if let v = view(e.script.paragraph(ofWord: word)) {
            readTo = v.paragraph.firstWord + v.firstWordOfLine[v.lineOfWord[word - v.paragraph.firstWord]]
        }
        var visible: Set<Int> = []
        func put(_ i: Int, _ v: ParagraphView, top: CGFloat) {
            visible.insert(i)
            v.frame.origin = CGPoint(x: (bounds.width - v.frame.width) / 2, y: top)
            style(v, top: top, anchor: anchor, readTo: readTo, e)
        }
        put(at.p, here, top: anchor - at.y)
        var y = anchor - at.y + here.height + gap, i = at.p + 1
        while y < bounds.height, let v = view(i) { put(i, v, top: y); y += v.height + gap; i += 1 }
        y = anchor - at.y
        i = at.p - 1
        while y > 0, i >= 0, let v = view(i) { y -= v.height + gap; put(i, v, top: y); i -= 1 }
        for (k, v) in views where !visible.contains(k) {
            if abs(k - at.p) > 6 { v.removeFromSuperview(); views[k] = nil } else { v.isHidden = true }
        }
        for k in visible { views[k]?.isHidden = false }
    }

    /// Decides how visible each word is, from time (what's coming) and position (what's behind).
    private func style(_ v: ParagraphView, top: CGFloat, anchor: CGFloat, readTo: Int, _ e: PrompterEngine) {
        let s = e.settings, script = e.script, now = e.clock.time, first = v.paragraph.firstWord
        let speed = e.clock.speed, lead = s.lead * speed
        let lineHeight = max(1, (v.lines.first.map { $0.upperBound - $0.lowerBound }) ?? 40)
        let current = e.clock.word
        let end = script.startTimes[first + v.paragraph.words.count]

        func arrived(_ time: Double, over fade: Double) -> CGFloat { CGFloat(min(1, max(0, (now + lead - time) / (fade * speed) + (time == 0 ? 1 : 0)))) }
        let whole = arrived(script.startTimes[first], over: 0.6)

        let behind: [CGFloat] = v.lines.map { box in
            if s.linesKept == 0 { return now > end ? CGFloat(max(0, 1 - (now - end) / (0.7 * speed))) : 1 }
            let lines = (anchor - (top + (box.lowerBound + box.upperBound) / 2)) / lineHeight
            return max(0, min(1, CGFloat(max(0, s.linesKept)) + 1 - lines))
        }
        let ahead: [CGFloat] = s.mode == .line ? v.firstWordOfLine.map { arrived(script.startTimes[first + $0], over: 0.4) } : []

        let values: [CGFloat] = v.paragraph.words.indices.map { i in
            let line = v.lineOfWord[i], past = behind[line]
            switch s.mode {
            case .scroll:
                // Behind the reader text dims but stays; ahead it's fully lit.
                return first + i < readTo ? max(0.12, 0.42 * past) : 1
            case .word: return arrived(script.startTimes[first + i], over: 0.25) * past
            case .line: return ahead[line] * past
            case .paragraph: return whole * past
            }
        }
        v.show(values, highlight: s.highlightWord && current >= first && current < first + v.paragraph.words.count ? current - first : -1)
    }

    // MARK: Touch

    /// A screen that is still appearing can’t take the keyboard yet, so ask again just after.
    func takeKeys() { DispatchQueue.main.async { [weak self] in if let self, self.window != nil, !self.isFirstResponder { self.becomeFirstResponder() } } }

    @objc private func tapped() { takeKeys(); onTap?() }
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .changed || g.state == .ended { onPinch?(g.scale, g.state == .ended) }
    }

    /// Dragging moves the script by hand, whatever mode it's in.
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard let engine else { return }
        switch g.state {
        case .began: dragging = true
        case .changed:
            move(by: -g.translation(in: self).y)
            g.setTranslation(.zero, in: self)
            if let v = view(at.p), let line = v.lines.firstIndex(where: { $0.upperBound > at.y }) ?? v.lines.indices.last {
                let l = min(line, v.firstWordOfLine.count - 1)
                engine.seek(v.paragraph.firstWord + v.firstWordOfLine[l])
            }
        default: dragging = false
        }
    }

    // MARK: Keys

    override var canBecomeFirstResponder: Bool { true }
    /// Most Bluetooth page turners and presentation remotes act as a keyboard and send one of these.
    override var keyCommands: [UIKeyCommand]? {
        let map: [(String, UIKeyModifierFlags, String)] = [
            (" ", [], "Pause or resume"), ("\r", [], "Pause or resume"),
            (UIKeyCommand.inputDownArrow, [], "Next paragraph"), (UIKeyCommand.inputPageDown, [], "Next paragraph"),
            (UIKeyCommand.inputUpArrow, [], "Previous paragraph"), (UIKeyCommand.inputPageUp, [], "Previous paragraph"),
            (UIKeyCommand.inputRightArrow, [], "Faster"), (UIKeyCommand.inputLeftArrow, [], "Slower"),
            ("b", [], "Bookmark"), ("h", [], "Show or hide controls"), ("r", .command, "Restart"), (UIKeyCommand.inputEscape, [], "Close"),
        ]
        return map.map { input, flags, title in
            let c = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(pressed(_:)))
            c.discoverabilityTitle = title
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }

    @objc private func pressed(_ c: UIKeyCommand) {
        switch c.input {
        case " ", "\r": onKey?(.toggle)
        case UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageDown: onKey?(.next)
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp: onKey?(.previous)
        case UIKeyCommand.inputRightArrow: onKey?(.faster)
        case UIKeyCommand.inputLeftArrow: onKey?(.slower)
        case "b": onKey?(.bookmark)
        case "h": onKey?(.controls)
        case "r": onKey?(.restart)
        case UIKeyCommand.inputEscape: onKey?(.close)
        default: break
        }
    }
}

@MainActor
private final class LinkProxy: NSObject {
    weak var canvas: PrompterCanvas?
    init(_ c: PrompterCanvas) { canvas = c }
    @objc func tick(_ l: CADisplayLink) {
        if let canvas { canvas.step(l) } else { l.invalidate() }
    }
}

struct PrompterSurface: UIViewRepresentable {
    let engine: PrompterEngine
    let look: PrompterLook
    let mirrored: Bool
    let onKey: (PrompterCanvas.Key) -> Void
    let onTap: () -> Void
    let onPinch: (CGFloat, Bool) -> Void

    func makeUIView(context: Context) -> PrompterCanvas {
        let v = PrompterCanvas(frame: .zero)
        v.engine = engine
        return v
    }
    func updateUIView(_ v: PrompterCanvas, context: Context) {
        v.engine = engine
        v.look = look
        v.onKey = onKey
        v.onTap = onTap
        v.onPinch = onPinch
        v.takeKeys()
        v.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }
}
