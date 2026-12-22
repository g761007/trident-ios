import AppKit
import Combine
import SwiftUI
import Testing
@testable import Trident

/// The log drawer with a long log: cheap to add to, and still where the user left it.
@MainActor @Suite(.serialized)
struct LogTextViewTests {
    /// Long enough to wrap, like the output of a real install; every fifth line is short.
    private func lines(_ range: Range<Int>, device: String? = nil) -> [LogLine] {
        range.map { LogLine(deviceID: device, text: $0 % 5 == 0 ? "=== line \($0) ===" :
            "[Test A] [ \($0 % 100)%] Copying /Users/x/Build/Products/Debug-iphoneos/Lumen.app/Assets/Some/Long/Folder/Name/line \($0) .png to device") }
    }

    /// The real scroll view and text view in a window that is never shown.
    @MainActor private final class Log {
        let store = LogStore()
        let view = LogScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 120))
        let window: NSWindow
        var deviceID: String?
        var text: NSTextView { view.documentView as! NSTextView }
        var y: CGFloat { view.contentView.bounds.minY }
        var endY: CGFloat { text.frame.height - view.contentSize.height }
        var selectedText: String { (text.string as NSString).substring(with: text.selectedRange()) }

        init(_ lines: [LogLine]) {
            window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            store.append(lines)
            show()
        }

        func show() {
            view.show(store.lines, firstNumber: store.firstNumber, deviceID: deviceID)
            view.layoutSubtreeIfNeeded()
        }
        func append(_ lines: [LogLine]) { store.append(lines); show() }
        func scroll(toY y: CGFloat) {
            view.contentView.scroll(to: NSPoint(x: 0, y: y))
            view.reflectScrolledClipView(view.contentView)
        }
        func range(_ line: Int) -> NSRange { (text.string as NSString).range(of: "line \(line) ") }
        /// Where a line is on screen; nil when it is not in view.
        func screenY(_ line: Int) -> CGFloat? {
            let rect = text.firstRect(forCharacterRange: range(line), actualRange: nil)     // zero when out of view
            return rect.height > 0 && window.frame.intersects(rect) ? rect.minY : nil
        }
        /// Scrolls until `line` is a little below the top of the drawer.
        func reveal(_ line: Int) throws {
            let layout = try #require(text.layoutManager)
            let glyph = layout.glyphIndexForCharacter(at: range(line).location)
            scroll(toY: layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - 30)
            view.layoutSubtreeIfNeeded()
        }
    }

    // MARK: - Cost

    @Test func aLogLineDoesNotRedrawTheWholePage() async throws {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let state = AppState(settings: store, loadSettings: false)
        var changes = 0
        let watching = state.objectWillChange.sink { changes += 1 }
        defer { watching.cancel() }
        state.appendLog("one line")
        for _ in 0..<100 where state.logStore.lines.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(state.logStore.lines.map(\.text) == ["one line"])
        #expect(changes == 0)
    }

    /// Milliseconds for the drawer to take and show one more line: the best of a few, because
    /// other work on the Mac only ever adds time.
    private func appendCost(lineCount: Int) throws -> Double {
        let settings = SettingsStore.temporary()
        defer { settings.removeAll() }
        let state = AppState(settings: settings, loadSettings: false)
        state.setLogLines(lines(0..<lineCount))
        let host = NSHostingView(rootView: LogDrawer(log: state.logStore).environmentObject(state).frame(width: 732))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 732, height: 128), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> LogScrollView? { (view as? LogScrollView) ?? view.subviews.lazy.compactMap(find).first }
        let text = try #require(find(host)?.documentView as? NSTextView)
        let costs = (0..<12).map { i in
            let last = "last line \(i)"
            let start = CACurrentMediaTime()
            state.logStore.append([LogLine(deviceID: nil, text: last)])
            while !(text.string as NSString).hasSuffix(last), CACurrentMediaTime() - start < 5 {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
            }
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            return (CACurrentMediaTime() - start) * 1000
        }
        return try #require(costs.min())
    }

    @Test func aLongLogTakesOneMoreLineAboutAsFastAsAShortOne() throws {
        _ = try appendCost(lineCount: 100)      // warm up
        let short = try appendCost(lineCount: 100)
        let long = try appendCost(lineCount: 1_900)
        let full = try appendCost(lineCount: 2_000)     // the oldest line goes each time
        print("Log append, ms: 100 lines \(short), 1,900 lines \(long), 2,000 lines \(full)")
        #expect(long <= short * 4)
        #expect(full <= short * 4)
    }

    // MARK: - Position

    @Test func theLogFollowsNewLinesAtTheEnd() {
        let log = Log(lines(0..<300))
        #expect(log.endY > 1_000)
        #expect(abs(log.y - log.endY) < 1)
        log.append(lines(300..<310))
        #expect(abs(log.y - log.endY) < 1)
        log.append(lines(310..<2_400))      // over the limit
        #expect(abs(log.y - log.endY) < 1)
        #expect(log.range(2_399).location != NSNotFound)
    }

    @Test func newLinesDoNotMoveALogTheUserScrolledUp() throws {
        let log = Log(lines(0..<500))
        try log.reveal(203)
        let y = log.y, screenY = try #require(log.screenY(203))
        for i in 0..<20 { log.append(lines(500 + i * 3..<503 + i * 3)) }
        #expect(abs(log.y - y) < 1)
        #expect(abs(try #require(log.screenY(203)) - screenY) < 1)
        // Back at the end, it follows again.
        log.scroll(toY: log.endY)
        log.append(lines(560..<563))
        #expect(abs(log.y - log.endY) < 1)
    }

    @Test func removingTheOldestLinesKeepsTheTextOnScreenInPlace() throws {
        let log = Log(lines(0..<2_000))
        try log.reveal(1_003)
        let y = log.y, screenY = try #require(log.screenY(1_003))
        for i in 0..<100 { log.append(lines(2_000 + i * 6..<2_006 + i * 6)) }
        #expect(log.store.lines.count == 2_000)
        #expect(log.range(599).location == NSNotFound)      // 600 lines are gone
        #expect(log.y < y - 1_000)
        #expect(abs(try #require(log.screenY(1_003)) - screenY) < 1)
    }

    @Test func theEndStaysInViewWhenTheDrawerChangesSize() {
        let log = Log(lines(0..<300))
        for size in [NSSize(width: 600, height: 60), NSSize(width: 600, height: 200), NSSize(width: 450, height: 200), NSSize(width: 700, height: 90)] {
            log.window.setContentSize(size)
            #expect(abs(log.y - log.endY) < 1, "\(size)")
        }
        log.append(lines(300..<303))
        #expect(abs(log.y - log.endY) < 1)
    }

    // MARK: - Selection

    @Test func theSelectionStaysOnItsTextAndInPlace() throws {
        let log = Log(lines(0..<2_000))
        try log.reveal(1_003)
        let start = log.range(1_003).location
        log.text.setSelectedRange(NSRange(location: start, length: log.range(1_006).location - start))
        let selected = log.selectedText, screenY = try #require(log.screenY(1_003))
        #expect(selected.contains("\n"))
        for i in 0..<30 { log.append(lines(2_000 + i * 6..<2_006 + i * 6)) }
        #expect(log.selectedText == selected)
        #expect(abs(try #require(log.screenY(1_003)) - screenY) < 1)
    }

    @Test func aSelectionThatLosesItsOldestLinesKeepsTheRest() {
        let log = Log(lines(0..<2_000))
        log.text.setSelectedRange(NSRange(location: 0, length: log.range(13).upperBound))
        log.append(lines(2_000..<2_005))
        #expect(log.selectedText.hasPrefix("=== line 5 ==="))
        #expect(log.selectedText.hasSuffix("line 13 "))
        log.append(lines(2_005..<2_050))
        #expect(log.selectedText.isEmpty)
    }

    /// Following would scroll the selected text away while the user reaches for ⌘C.
    @Test func newLinesDoNotScrollAwayTheTextSelectedAtTheEnd() {
        let log = Log(lines(0..<300))
        log.text.setSelectedRange(log.range(298))
        let y = log.y
        log.append(lines(300..<340))
        #expect(abs(log.y - y) < 1)
        #expect(log.selectedText == "line 298 ")
        // Selected text that is out of view holds nothing.
        log.scroll(toY: log.endY)
        log.append(lines(340..<343))
        #expect(abs(log.y - log.endY) < 1)
    }

    // MARK: - Content

    @Test func theTextIsTheLogThroughTrimmingFilterAndClear() {
        let log = Log([])
        func matches() -> Bool { log.text.string == LogLine.render(log.store.lines, deviceID: log.deviceID) }
        #expect(log.text.string.isEmpty)
        log.append([LogLine(deviceID: nil, text: ""), LogLine(deviceID: "A", text: "é 裝置 👩‍💻")])
        #expect(matches())
        for i in 0..<30 {
            log.append(lines(i * 100..<i * 100 + 50, device: "A") + lines(i * 100 + 50..<i * 100 + 100, device: "B") + lines(i..<i + 1))
            #expect(matches())
        }
        #expect(log.store.lines.count == 2_000)
        log.deviceID = "A"
        log.show()
        #expect(matches())
        #expect(!log.text.string.isEmpty)
        log.append(lines(0..<700, device: "A") + lines(0..<700, device: "B"))
        #expect(matches())
        log.append(lines(0..<2_100, device: "B"))       // nothing of A is left
        #expect(log.text.string.isEmpty)
        log.deviceID = nil
        log.show()
        #expect(matches())
        log.store.replace(with: [])
        log.append(lines(0..<3))        // cleared and written to before the view was updated
        #expect(matches())
        log.store.replace(with: [])
        log.show()
        #expect(log.text.string.isEmpty)
    }

    @Test func theTextIsReadOnlySelectableAndLeavesDroppedAppsToTheWindow() {
        let text = Log(lines(0..<10)).text
        #expect(text.isSelectable)
        #expect(!text.isEditable)
        #expect(text.registeredDraggedTypes.isEmpty)
        #expect(text.acceptsFirstResponder)
        #expect(!text.canBecomeKeyView)     // no focus when the window opens
        #expect(text.accessibilityRole() == .textArea)
        #expect(text.accessibilityLabel() == "Log")
        #expect(text.accessibilityValue() == text.string)
    }
}
