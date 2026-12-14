import AppKit
import SwiftUI

/// 열 때 한 번만 위치를 정합니다. 단계 이름의 길이가 달라져도 마우스 아래 좌표를 유지합니다.
struct PickerPanel<Content: View>: NSViewRepresentable {
    @Binding var presented: Bool
    let size: CGSize
    var isTip = false
    var menuOffset: CGFloat?
    var preferBelow = false
    var rowTrigger = false
    var keepsEditorFocus = false
    var onKey: ((UInt16) -> Bool)?
    var onEscape: (() -> Void)?
    @ViewBuilder let content: () -> Content

    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator {
        var panel: Floating?
        var host: NSHostingView<Content>?
        var monitors = [Any]()
        var observers = [NSObjectProtocol]()
        var keyHandler: ((UInt16) -> Bool)?
        var anchor = CGRect.zero

        func close() {
            monitors.forEach { NSEvent.removeMonitor($0) }
            monitors.removeAll()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            keyHandler = nil
            guard let panel else { return }
            let parent = panel.parent
            let restore = panel.isKeyWindow
            parent?.removeChildWindow(panel)
            panel.ignoresMouseEvents = true
            if panel.isVisible && parent?.isVisible == true
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.10
                    panel.animator().alphaValue = 0
                } completionHandler: {
                    panel.orderOut(nil)
                    panel.contentView = nil
                }
            } else {
                panel.orderOut(nil)
                panel.contentView = nil
            }
            self.panel = nil
            host = nil
            if restore, let parent, parent.isVisible { parent.makeKey() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) { coordinator.close() }

    // 메뉴는 가능하면 원래 창 안에 두고, 모델 조절기는 기존의 오른쪽 정렬을 유지합니다.
    private func frame(for anchor: CGRect, on screen: NSScreen, parent: NSWindow) -> CGRect {
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let gap: CGFloat = isTip ? 5 : 7
        var x = isTip ? anchor.midX - size.width / 2 : anchor.maxX - size.width
        if let menuOffset { x = anchor.minX + menuOffset }
        let above = anchor.maxY + gap
        let below = anchor.minY - size.height - gap
        let inside = parent.frame.insetBy(dx: 8, dy: 8).intersection(area)
        let avoidOverflow = menuOffset != nil && below < inside.minY && above + size.height <= inside.maxY
        var y = (preferBelow && !avoidOverflow && below >= area.minY) || above + size.height > area.maxY ? below : above
        if menuOffset != nil && inside.width > size.width { x = max(inside.minX, min(x, inside.maxX - size.width)) }
        x = round(max(area.minX, min(x, area.maxX - size.width)))
        y = round(max(area.minY, min(y, area.maxY - size.height)))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    // 클릭 좌표는 최종 위치에 고정하고 보이는 영역만 버튼 쪽에서 펼칩니다.
    private func reveal(_ host: NSView, from old: CGRect, to target: CGRect) {
        guard let layer = host.layer else { return }
        let growing = target.height > old.height
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.42
        fade.toValue = 1
        fade.duration = 0.14
        layer.add(fade, forKey: "appear")
        layer.mask = nil
        guard growing else { return }
        let mask = CAShapeLayer()
        mask.frame = layer.bounds
        let bottom = target.minY >= old.minY
        let y = bottom == host.isFlipped ? target.height - old.height : 0
        let start = CGRect(x: 0, y: y, width: target.width, height: old.height)
        let reveal = CABasicAnimation(keyPath: "path")
        reveal.fromValue = CGPath(roundedRect: start, cornerWidth: 17, cornerHeight: 17, transform: nil)
        mask.path = CGPath(roundedRect: layer.bounds, cornerWidth: 17, cornerHeight: 17, transform: nil)
        reveal.toValue = mask.path
        reveal.duration = 0.21
        reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        layer.mask = mask
        mask.add(reveal, forKey: "expand")
    }

    func updateNSView(_ view: Anchor, context: Context) {
        let c = context.coordinator
        guard presented else {
            c.close()
            return
        }
        guard let parent = view.window, let screen = parent.screen else { return }
        c.keyHandler = onKey
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let host = c.host, let panel = c.panel {
            let previous = panel.frame
            host.rootView = content()
            if previous.size != size {
                let target = frame(for: parent.convertToScreen(c.anchor), on: screen, parent: parent)
                panel.setFrame(target, display: false)
                if !reduce {
                    reveal(host, from: previous, to: target)
                }
            }
            return
        }
        c.anchor = view.convert(view.bounds, to: nil)
        let panel = Floating(size)
        panel.takesKeys = !isTip && !keepsEditorFocus
        panel.ignoresMouseEvents = isTip
        panel.acceptsMouseMovedEvents = !isTip
        panel.hasShadow = true
        let host = NSHostingView(rootView: content())
        host.sizingOptions = []
        host.wantsLayer = true
        panel.contentView = host
        panel.setFrame(frame(for: parent.convertToScreen(c.anchor), on: screen, parent: parent), display: false)
        c.host = host
        c.panel = panel
        if !reduce {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.14
            host.layer?.add(fade, forKey: "appear")
            if menuOffset != nil, let layer = host.layer {
                let opensDown = panel.frame.maxY <= parent.convertToScreen(c.anchor).midY
                let edge = (opensDown == host.isFlipped) ? CGFloat.zero : size.height * 0.36
                let mask = CAShapeLayer()
                mask.frame = layer.bounds
                mask.path = CGPath(roundedRect: layer.bounds, cornerWidth: 19, cornerHeight: 19, transform: nil)
                let unfold = CABasicAnimation(keyPath: "path")
                let start = CGRect(x: 3, y: edge, width: size.width - 6, height: size.height * 0.64)
                unfold.fromValue = CGPath(roundedRect: start, cornerWidth: 18, cornerHeight: 18, transform: nil)
                unfold.toValue = mask.path
                unfold.duration = 0.19
                unfold.timingFunction = CAMediaTimingFunction(controlPoints: 0.17, 0.72, 0.18, 1)
                layer.mask = mask
                mask.add(unfold, forKey: "unfold")
            }
        }
        parent.addChildWindow(panel, ordered: .above)
        if isTip {
            panel.orderFront(nil)
            return
        }
        if keepsEditorFocus { panel.orderFront(nil) } else { panel.makeKeyAndOrderFront(nil) }

        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let binding = $presented
        let escape = onEscape
        let inRow = rowTrigger
        if menuOffset != nil {
            for notification in [
                NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification,
                NSWindow.willStartLiveResizeNotification, NSApplication.didResignActiveNotification,
            ] {
                let object: AnyObject = notification == NSApplication.didResignActiveNotification ? NSApp : parent
                let token = NotificationCenter.default.addObserver(forName: notification, object: object, queue: .main)
                { _ in
                    binding.wrappedValue = false
                }
                c.observers.append(token)
            }
        }
        var events = presses.union(.keyDown)
        if menuOffset != nil { events.insert(.scrollWheel) }
        if let monitor = NSEvent.addLocalMonitorForEvents(
            matching: events,
            handler: {
                [weak panel, weak view, weak c] event in
                guard let panel else { return event }
                if event.type == .keyDown {
                    if event.window === panel, c?.keyHandler?(event.keyCode) == true { return nil }
                    if event.keyCode == 53 && event.window === panel {
                        if let escape { escape() } else { binding.wrappedValue = false }
                        return nil
                    }
                    return event
                }
                if event.window === panel || event.window?.parent === panel { return event }
                if let view, event.window === view.window {
                    let at = view.convert(event.locationInWindow, from: nil)
                    if view.bounds.contains(at)
                        && (!inRow || (event.type == .leftMouseDown && at.x >= view.bounds.maxX - 70))
                    {
                        return event
                    }
                }
                binding.wrappedValue = false
                return event
            })
        {
            c.monitors.append(monitor)
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(
            matching: presses,
            handler: { _ in
                binding.wrappedValue = false
            })
        {
            c.monitors.append(monitor)
        }
    }
}
