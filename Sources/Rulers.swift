import AppKit

@MainActor
final class Rulers: NSObject, NSWindowDelegate {
    private var panels: [NSPanel] = []

    func add(vertical: Bool) {
        let size = vertical ? NSSize(width: 36, height: 480) : NSSize(width: 480, height: 36)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = vertical ? "竖尺" : "横尺"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let face = RulerFace(frame: NSRect(origin: .zero, size: size), vertical: vertical)
        panel.contentView = face
        panel.center()
        panels.append(panel)
        face.onClose = { [weak panel] in panel?.close() }
        panel.orderFrontRegardless()
    }

    func hideAll() { panels.forEach { $0.orderOut(nil) } }

    func showAll() {
        panels.forEach { $0.orderFrontRegardless() }
    }

    func closeAll() {
        let openPanels = panels
        panels.removeAll()
        openPanels.forEach { $0.close() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        panels.removeAll { $0 === window }
    }
}

@MainActor
private final class RulerFace: NSView {
    private(set) var vertical: Bool
    private var reversed = false
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    init(frame: NSRect, vertical: Bool) {
        self.vertical = vertical
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        let length = Int(vertical ? bounds.height : bounds.width) - 12
        guard length > 0 else { return }
        NSColor.labelColor.setStroke()
        let ticks = NSBezierPath()
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]
        for unit in stride(from: 0, through: length, by: 5) {
            let point = CGFloat((reversed ? length - unit : unit) + 5)
            let size: CGFloat = unit % 50 == 0 ? 13 : unit % 10 == 0 ? 9 : 5
            ticks.move(to: vertical ? NSPoint(x: 1, y: point) : NSPoint(x: point, y: 1))
            ticks.line(to: vertical ? NSPoint(x: size, y: point) : NSPoint(x: point, y: size))
            if unit % 50 == 0 {
                let label = vertical ? NSPoint(x: 14, y: point - 5) : NSPoint(x: point, y: 15)
                String(unit).draw(at: label, withAttributes: style)
            }
        }
        ticks.stroke()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let toggle = menu.addItem(withTitle: vertical ? "转为横尺" : "转为竖尺", action: #selector(toggleOrientation), keyEquivalent: "")
        toggle.target = self
        let reverse = menu.addItem(withTitle: "反转刻度方向", action: #selector(reverseScale), keyEquivalent: "")
        reverse.target = self
        let close = menu.addItem(withTitle: "关闭标尺", action: #selector(closeRuler), keyEquivalent: "")
        close.target = self
        return menu
    }

    @objc private func toggleOrientation() {
        guard let window else { return }
        vertical.toggle()
        window.title = vertical ? "竖尺" : "横尺"
        let newSize = vertical ? NSSize(width: 36, height: 480) : NSSize(width: 480, height: 36)
        let oldFrame = window.frame
        window.setContentSize(newSize)
        var newFrame = window.frame
        newFrame.origin.x = oldFrame.origin.x
        newFrame.origin.y = oldFrame.origin.y + oldFrame.height - newFrame.height
        window.setFrame(newFrame, display: true, animate: true)
        needsDisplay = true
    }

    @objc private func reverseScale() {
        reversed.toggle()
        needsDisplay = true
    }
    @objc private func closeRuler() { onClose?() }
}
