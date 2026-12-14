import AppKit
import GyeotCore
import SwiftUI

final class ComposerWindow: Floating {
    private var drag: (mouse: NSPoint, origin: NSPoint)?

    private var anchor = CGPoint.zero
    private var transcript: CGFloat?
    private var motion: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private var startFrame = CGRect.zero
    private var destination = CGRect.zero

    func resizeConversation(_ height: CGFloat?) {
        transcript = height
        guard let screen, drag == nil else { return }
        let target = QuickPanelLayout.frame(anchor: anchor, transcript: height, screen: screen.visibleFrame)
        guard target != destination else { return }
        destination = target
        guard presented, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            settle()
            return
        }
        startTime = CACurrentMediaTime()
        startFrame = frame
        if motion == nil {
            motion = displayLink(target: self, selector: #selector(advance))
            motion?.add(to: .main, forMode: .common)
        }
    }

    @objc private func advance() {
        let t = min(1, (CACurrentMediaTime() - startTime) / 0.32)
        guard t < 1 else {
            settle()
            return
        }
        let progress = 1 - pow(1 - t, 3)
        var next = startFrame
        next.size.height += round((destination.height - startFrame.height) * progress)
        next.origin.y += round((destination.minY - startFrame.minY) * progress)
        if frame != next { setFrame(next, display: true) }
    }

    private func settle() {
        motion?.invalidate()
        motion = nil
        if destination != .zero && frame != destination { setFrame(destination, display: true) }
    }

    private func positionKey(_ screen: NSScreen) -> String {
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "composer.position." + (id?.stringValue ?? screen.localizedName)
    }

    func place(on screen: NSScreen, reset: Bool = false) {
        let area = screen.visibleFrame
        let key = positionKey(screen)
        if reset { UserDefaults.standard.removeObject(forKey: key) }
        let size = QuickPanelLayout.compact
        let position =
            UserDefaults.standard.data(forKey: key).flatMap {
                try? JSONDecoder().decode(PanelPosition.self, from: $0)
            }
            ?? PanelPosition(
                origin: NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + 40),
                size: size, screen: area)
        anchor = position.origin(size: size, screen: area)
        destination = QuickPanelLayout.frame(anchor: anchor, transcript: transcript, screen: area)
        settle()
    }

    func beginMove(_ event: NSEvent) {
        if motion != nil { settle() }
        drag = (convertPoint(toScreen: event.locationInWindow), frame.origin)
    }

    override func sendEvent(_ event: NSEvent) {
        guard let drag, event.type == .leftMouseDragged || event.type == .leftMouseUp else {
            super.sendEvent(event)
            return
        }
        let mouse = convertPoint(toScreen: event.locationInWindow)
        let delta = NSPoint(x: mouse.x - drag.mouse.x, y: mouse.y - drag.mouse.y)
        let origin = NSPoint(x: drag.origin.x + delta.x, y: drag.origin.y + delta.y)
        if event.type == .leftMouseDragged {
            if abs(delta.x) + abs(delta.y) > 2 || frame.origin != drag.origin { setFrameOrigin(origin) }
            return
        }
        self.drag = nil
        defer { resizeConversation(transcript) }
        guard frame.origin != drag.origin,
            let target = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? screen
        else { return }
        let area = target.visibleFrame
        let clamped = PanelPosition(origin: origin, size: frame.size, screen: area)
        anchor = clamped.origin(size: frame.size, screen: area)
        let pos = PanelPosition(origin: anchor, size: QuickPanelLayout.compact, screen: area)
        destination = QuickPanelLayout.frame(anchor: anchor, transcript: transcript, screen: area)
        settle()
        UserDefaults.standard.set(try? JSONEncoder().encode(pos), forKey: positionKey(target))
    }

    override func orderOut(_ sender: Any?) {
        drag = nil
        if motion != nil { settle() }
        super.orderOut(sender)
    }
}

struct PanelDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? ComposerWindow else { return }
            if event.clickCount == 2, let screen = panel.screen {
                panel.place(on: screen, reset: true)
            } else {
                panel.beginMove(event)
            }
        }
    }
    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.toolTip = "드래그하여 이동 · 두 번 클릭하여 가운데로"
        return view
    }
    func updateNSView(_ nsView: DragView, context: Context) {}
}
