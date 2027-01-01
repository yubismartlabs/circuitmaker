import SwiftUI
import AppKit
#if USE_CODEEDIT
import CodeEditSourceEditor
import CodeEditLanguages

struct CodeEditor: View {
    var text: String
    var file: String
    var onChange: (String) -> Void
    @State private var state = SourceEditorState()
    var body: some View {
        SourceEditor(
            Binding(get: { text }, set: onChange),
            language: file.hasSuffix(".c") ? .c : .cpp,
            configuration: SourceEditorConfiguration(),
            state: $state
        )
    }
}
#else

final class ArduinoTextView: NSTextView {
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\t", event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            insertText("  ", replacementRange: selectedRange()); return
        }
        if event.charactersIgnoringModifiers == "\r", event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            let text = string as NSString
            let pos = selectedRange().location
            if pos <= text.length {
                let range = text.lineRange(for: NSRange(location: pos, length: 0))
                let line = text.substring(with: NSRange(location: range.location, length: pos - range.location))
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                let extra = line.trimmingCharacters(in: .whitespaces).hasSuffix("{") ? "  " : ""
                insertText("\n" + String(indent) + extra, replacementRange: selectedRange()); return
            }
        }
        super.keyDown(with: event)
    }
}

/// Line-number gutter drawn as a sibling above the scroll view. Painting inside the
/// NSTextView itself (or via an NSRulerView) was unreliable: the text view's text
/// rendering layer covered the custom drawing, and the ruler's backing layer grew to
/// cover the rest of the window.
final class LineNumberGutterView: NSView {
    static let width: CGFloat = 44
    weak var editor: NSTextView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        psClipBackingLayerToBounds()
        PSColor.well.setFill()
        bounds.fill()
        PSColor.hairline.setFill()
        NSRect(x: bounds.width - 0.5, y: 0, width: 1, height: bounds.height).fill()

        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer else { return }
        let ns = editor.string as NSString
        guard ns.length > 0 else { return }
        let visible = editor.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let origin = editor.textContainerOrigin
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        var line = 1
        var offset = 0
        while offset < chars.location && offset < ns.length {
            offset = NSMaxRange(ns.lineRange(for: NSRange(location: offset, length: 0)))
            line += 1
        }
        while offset <= NSMaxRange(chars) && offset < ns.length {
            let r = ns.lineRange(for: NSRange(location: offset, length: 0))
            let g = layout.glyphIndexForCharacter(at: offset)
            let box = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let label = "\(line)" as NSString
            let size = label.size(withAttributes: attrs)
            let y = origin.y + box.minY - visible.minY + max(0, (box.height - size.height) / 2)
            if y + size.height >= dirtyRect.minY && y <= dirtyRect.maxY {
                label.draw(at: NSPoint(x: bounds.width - 8 - size.width, y: y), withAttributes: attrs)
            }
            offset = NSMaxRange(r)
            line += 1
        }
    }
}

final class CodeEditorContainerView: NSView {
    static let gutterWidth: CGFloat = LineNumberGutterView.width
    let scroll = NSScrollView()
    let gutter = LineNumberGutterView()
    var editor: ArduinoTextView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        psClipBackingLayerToBounds()
        scroll.drawsBackground = true
        scroll.backgroundColor = PSColor.panel
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)

        gutter.autoresizingMask = [.height]
        addSubview(gutter)

        let editor = ArduinoTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 400))
        editor.isRichText = false; editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.drawsBackground = true
        editor.backgroundColor = PSColor.panel
        editor.textContainerInset = NSSize(width: Self.gutterWidth + 10, height: 12)
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.autoresizingMask = [.width]
        editor.isIncrementalSearchingEnabled = true; editor.usesFindBar = true
        scroll.documentView = editor
        self.editor = editor
        gutter.editor = editor
        gutter.frame = NSRect(x: 0, y: 0, width: Self.gutterWidth, height: bounds.height)

        NotificationCenter.default.addObserver(self, selector: #selector(contentBoundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(contentBoundsChanged),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let size = bounds.size
        scroll.frame = NSRect(origin: .zero, size: size)
        gutter.frame = NSRect(x: 0, y: 0, width: Self.gutterWidth, height: size.height)
        let viewport = scroll.contentSize
        if let editor {
            if editor.minSize.height != viewport.height {
                editor.minSize = NSSize(width: 0, height: viewport.height)
            }
            if viewport.width > 0, abs(editor.frame.width - viewport.width) > 0.5 {
                editor.frame.size.width = viewport.width
            }
        }
        gutter.needsDisplay = true
    }

    @objc private func contentBoundsChanged() {
        gutter.needsDisplay = true
    }
}

struct CodeEditor: NSViewRepresentable {
    var text: String
    var file: String
    var onChange: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> CodeEditorContainerView {
        let container = CodeEditorContainerView(frame: NSRect(x: 0, y: 0, width: 360, height: 400))
        guard let editor = container.editor else { return container }
        editor.delegate = context.coordinator
        editor.string = text
        context.coordinator.container = container
        context.coordinator.highlight(editor)
        return container
    }
    func updateNSView(_ container: CodeEditorContainerView, context: Context) {
        context.coordinator.parent = self
        guard let editor = container.editor else { return }
        if editor.string != text {
            editor.string = text
            editor.undoManager?.removeAllActions()
            context.coordinator.highlight(editor)
        }
        container.gutter.needsDisplay = true
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        var highlighting = false
        weak var container: CodeEditorContainerView?
        init(_ parent: CodeEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard !highlighting, let editor = notification.object as? NSTextView else { return }
            highlight(editor)
            container?.gutter.needsDisplay = true
            parent.onChange(editor.string)
        }
        func highlight(_ editor: NSTextView) {
            guard let storage = editor.textStorage else { return }
            highlighting = true
            defer { highlighting = false }
            let full = NSRange(location: 0, length: storage.length)
            let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            storage.beginEditing()
            storage.addAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: full)
            let patterns: [(String, NSColor)] = [
                (#"\b(void|int|float|double|bool|char|const|unsigned|long|byte|String|if|else|for|while|return|true|false|auto|class|struct|static|include|define)\b"#, .systemPurple),
                (#"\b(setup|loop|pinMode|digitalWrite|digitalRead|analogWrite|analogRead|delay|millis|tone|noTone|HIGH|LOW|INPUT|OUTPUT|INPUT_PULLUP|Serial)\b"#, .systemBlue),
                (#"\b[0-9]+(?:\.[0-9]+)?\b"#, .systemOrange),
                (#""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'"#, .systemRed),
                (#"//[^\n]*|/\*[\s\S]*?\*/"#, .secondaryLabelColor)
            ]
            for (pattern, color) in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: storage.string, range: full) {
                    storage.addAttribute(.foregroundColor, value: color, range: match.range)
                }
            }
            storage.endEditing()
            editor.needsDisplay = true
            container?.gutter.needsDisplay = true
        }
    }
}
#endif
