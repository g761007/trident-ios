//
//  LogTextView.swift
//  Trident
//

import SwiftUI
import AppKit

/// The log lines as one selectable text. A SwiftUI `Text` lays out the whole log again for each
/// new line; this only adds the new lines at the end and removes the oldest ones at the start.
struct LogTextView: NSViewRepresentable {
    @ObservedObject var log: LogStore
    /// Show only this device's lines; nil shows everything.
    var deviceID: String?

    func makeNSView(context: Context) -> LogScrollView { LogScrollView() }

    func updateNSView(_ view: LogScrollView, context: Context) {
        view.show(log.lines, firstNumber: log.firstNumber, deviceID: deviceID)
    }
}

/// Follows new lines only while the end of the log is showing. Otherwise the text on screen and
/// the selection stay where they are, also when the oldest lines are removed.
final class LogScrollView: NSScrollView {
    // TextKit 1: TextKit 2 can hang in an endless loop when old lines are removed while it only
    // has estimated heights, and is ten times slower at it with exact ones (macOS 27.0).
    private let textView = LogNSTextView(usingTextLayoutManager: false)
    private var lines: [LogLine] = []
    private var firstNumber = 0
    private var deviceID: String?

    /// Number and UTF-16 length of each line in the text view.
    private var shown: [(number: Int, length: Int)] = []
    /// The number of the next line to add.
    private var nextNumber = 0
    private var shownDeviceID: String?

    /// Looks like `.font(.system(.footnote, design: .monospaced))` in SwiftUI, line height included.
    private let attributes: [NSAttributedString.Key: Any] = {
        let footnote = NSFont.preferredFont(forTextStyle: .footnote)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = NSLayoutManager().defaultLineHeight(for: footnote)
        return [.font: NSFont.monospacedSystemFont(ofSize: footnote.pointSize, weight: .regular),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        textView.isEditable = false
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 10, height: 0)
        // Keeps the layout of the lines that stay when others are removed; see `layOutText`.
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.setAccessibilityLabel(String(localized: "Log"))
        textView.onMouseUp = { [weak self] in self?.update() }
        documentView = textView
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// - Parameter firstNumber: the number of the first line, see `LogStore.firstNumber`.
    func show(_ lines: [LogLine], firstNumber: Int, deviceID: String?) {
        self.lines = lines
        self.firstNumber = firstNumber
        self.deviceID = deviceID
        update()
    }

    /// Brings the text view up to date with `lines`.
    private func update() {
        // Without a width there is nothing to lay out yet; while the user selects with the
        // mouse, a change would move the selection. Both call this again when they are over.
        guard contentSize.width > 0, !textView.isTrackingMouse, let storage = textView.textStorage else { return }
        let didReset = deviceID != shownDeviceID
        if didReset {
            storage.setAttributedString(NSAttributedString())
            shown = []
            nextNumber = firstNumber
            shownDeviceID = deviceID
        }
        let oldLines = shown.prefix { $0.number < firstNumber }
        let start = max(nextNumber, firstNumber)
        let newLines = zip(start..., lines.dropFirst(start - firstNumber))
            .filter { deviceID == nil || $0.1.deviceID == deviceID }
        nextNumber = firstNumber + lines.count
        guard didReset || !oldLines.isEmpty || !newLines.isEmpty else { return }

        let follows = oldLines.count == shown.count || (isAtEnd && !isSelectionVisible)
        var y = contentView.bounds.minY
        if !oldLines.isEmpty {
            // Each line goes with its line break; the last one has none.
            let length = min(storage.length, oldLines.reduce(0) { $0 + $1.length + 1 })
            y -= height(ofFirst: length)
            removeFirst(length, from: storage)
            shown.removeFirst(oldLines.count)
        }
        if !newLines.isEmpty {
            let text = (shown.isEmpty ? "" : "\n") + newLines.map(\.1.text).joined(separator: "\n")
            storage.append(NSAttributedString(string: text, attributes: attributes))
            shown += newLines.map { ($0.0, $0.1.text.utf16.count) }
        }
        layOutText()
        if follows { scrollToEnd() } else { scroll(toY: max(0, y)) }
    }

    private func removeFirst(_ length: Int, from storage: NSTextStorage) {
        let selection = textView.selectedRanges.map(\.rangeValue)
        let kept = NSRange(location: length, length: storage.length - length)
        storage.deleteCharacters(in: NSRange(location: 0, length: length))
        // AppKit moves a selection along with its text, but drops one that lost its beginning.
        guard selection.contains(where: { $0.location < length }) else { return }
        let rest = selection.compactMap { $0.intersection(kept) }.filter { $0.length > 0 }
            .map { NSValue(range: NSRange(location: $0.location - length, length: $0.length)) }
        textView.selectedRanges = rest.isEmpty ? [NSValue(range: NSRange(location: 0, length: 0))] : rest
    }

    // MARK: - Position

    /// The end of the log is showing (or there is less text than fits).
    private var isAtEnd: Bool { contentView.bounds.maxY >= textView.frame.height - 4 }

    private var isSelectionVisible: Bool {
        let visible = contentView.bounds
        let start = textView.characterIndexForInsertion(at: NSPoint(x: visible.minX, y: visible.minY))
        let end = textView.characterIndexForInsertion(at: NSPoint(x: visible.maxX, y: visible.maxY - 1))
        let range = NSRange(location: start, length: max(0, end - start))
        return textView.selectedRanges.contains { ($0.rangeValue.intersection(range)?.length ?? 0) > 0 }
    }

    /// The height of the lines in the first `length` characters.
    private func height(ofFirst length: Int) -> CGFloat {
        guard let layout = textView.layoutManager, length < (textView.string as NSString).length else { return 0 }
        let glyph = layout.glyphIndexForCharacter(at: length)
        guard glyph < layout.numberOfGlyphs else { return 0 }
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    /// Lays out all lines, also those out of view: their heights would be estimates otherwise and
    /// the text would jump while scrolling. Only new lines take time, unless the width changed.
    private func layOutText() {
        if let container = textView.textContainer { textView.layoutManager?.ensureLayout(for: container) }
        textView.sizeToFit()
    }

    private func scrollToEnd() { scroll(toY: max(0, textView.frame.height - contentSize.height)) }

    private func scroll(toY y: CGFloat) {
        contentView.scroll(to: NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
    }

    /// Keeps the end showing when the drawer or the window changes size.
    override func setFrameSize(_ newSize: NSSize) {
        let wasAtEnd = isAtEnd
        super.setFrameSize(newSize)
        update()
        layOutText()
        if wasAtEnd { scrollToEnd() }
    }
}

/// A text view that tells when the user is selecting with the mouse.
private final class LogNSTextView: NSTextView {
    var onMouseUp: () -> Void = {}
    private(set) var isTrackingMouse = false

    /// A click focuses the log, but opening the window or pressing Tab does not.
    override var canBecomeKeyView: Bool { false }

    override func mouseDown(with event: NSEvent) {
        isTrackingMouse = true
        super.mouseDown(with: event)    // returns when the button is up
        isTrackingMouse = false
        onMouseUp()
    }
}
