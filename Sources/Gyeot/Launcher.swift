import GyeotCore
import SwiftUI

class Floating: NSPanel {
    var takesKeys = false
    private var fading = false
    var presented: Bool { isVisible && !fading }

    func prepareToShow() {
        if fading {
            fading = false
            ignoresMouseEvents = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                animator().alphaValue = 1
            }
        }
    }

    func dismissSoftly() {
        guard presented else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            orderOut(nil)
            return
        }
        fading = true
        ignoresMouseEvents = true
        if isKeyWindow { resignKey() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.11
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.fading else { return }
            self.orderOut(nil)
            self.fading = false
            self.ignoresMouseEvents = false
            self.alphaValue = 1
        }
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    init(_ size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        animationBehavior = .none
    }
}
struct Orb: View {
    let action: () -> Void, drag: (CGSize, Bool) -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(
                    AngularGradient(
                        colors: [.black.opacity(0.54), .gray.opacity(0.38), .black.opacity(0.54)], center: .center
                    )
                )
                .overlay {
                    Circle().fill(
                        RadialGradient(
                            colors: [.white.opacity(0.44), .clear], center: .init(x: 0.26, y: 0.03), startRadius: 0,
                            endRadius: 33))
                }
                .glassEffect(.clear.interactive(), in: .circle)
                .overlay {
                    Circle().strokeBorder(
                        .linearGradient(
                            colors: [.white, .white.opacity(0.1), .white.opacity(0.85)], startPoint: .topLeading,
                            endPoint: .bottom), lineWidth: 1)
                }
                GyeotLogo().fill(.white).frame(width: 32, height: 32).shadow(
                    color: .black.opacity(0.39), radius: 3, y: 2)
            }.frame(width: 48, height: 48).shadow(color: .black.opacity(0.27), radius: 6, y: 3)
        }.buttonStyle(.plain).actionPointer().help("빠른 실행 · 드래그로 이동").accessibilityLabel("빠른 실행")
            .scaleEffect(hovered && !reduced ? 1.055 : 1).animation(
                reduced ? nil : .easeOut(duration: 0.14), value: hovered
            )
            .onHover { hovered = $0 }
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global).onChanged { v in drag(v.translation, false) }
                    .onEnded { v in drag(v.translation, true) }
            )
            .frame(width: 70, height: 70)
    }
}
struct QuickMenu: View {
    let right: Bool, up: Bool, action: (Int) -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        VStack(alignment: right ? .trailing : .leading, spacing: 9) {
            ForEach(up ? [3, 2, 1, 0] : [0, 1, 2, 3], id: \.self) { i in
                let mode = i == 3 ? nil : Mode.allCases[i]
                Button {
                    action(i)
                } label: {
                    Label(mode?.rawValue ?? "세션", systemImage: mode?.icon ?? "sidebar.left").font(
                        .system(size: 14, weight: .medium)
                    )
                    .padding(.horizontal, 15).frame(height: 38).contentShape(.capsule)
                }.buttonStyle(.plain).controlHover(.capsule).glassEffect(.regular.interactive(), in: .capsule).shadow(
                    color: .black.opacity(0.18), radius: 5, y: 2
                )
                .offset(y: shown || reduce ? 0 : (up ? 14 : -14)).opacity(shown ? 1 : 0)
                .animation(
                    reduce ? .linear(duration: 0.09) : .spring(duration: 0.2, bounce: 0).delay(Double(i) * 0.03),
                    value: shown)
            }
        }.padding(.horizontal, 10).frame(width: 157, height: 205, alignment: right ? .trailing : .leading).onAppear {
            shown = true
        }
    }
}
final class EdgeTrigger: NSView {
    var callback: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { callback?(true) }
    override func mouseExited(with event: NSEvent) { callback?(false) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.withAlphaComponent(0.58).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 46), xRadius: 2, yRadius: 2).fill()
    }
}
@MainActor final class Launcher {
    let state: Workspace
    let anchor = Floating(NSSize(width: 70, height: 70))
    let flyout = Floating(NSSize(width: 157, height: 205))
    var screen: NSScreen {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
    var base: NSPoint?
    var point: NSPoint?
    var dragMouse: NSPoint?
    var hoverJob: DispatchWorkItem?
    var monitor: Timer?
    var outsideAt: Date?
    init(state: Workspace) { self.state = state }
    func dismiss() {
        flyout.dismissSoftly()
        monitor?.invalidate()
        monitor = nil
        outsideAt = nil
    }
    func refresh() {
        dismiss()
        hoverJob?.cancel()
        anchor.orderOut(nil)
        guard state.trigger != .off else { return }
        let area = screen.visibleFrame
        if state.trigger == .orb {
            let origin = point ?? NSPoint(x: area.maxX - 94, y: area.minY + 106)
            anchor.setFrame(NSRect(origin: clamp(origin, area), size: NSSize(width: 70, height: 70)), display: false)
            anchor.contentView = NSHostingView(
                rootView: Orb(
                    action: { [weak self] in self?.toggle() },
                    drag: { [weak self] _, end in
                        guard let self else { return }
                        let mouse = NSEvent.mouseLocation
                        let origin = self.base ?? self.anchor.frame.origin
                        let start = self.dragMouse ?? mouse
                        self.dismiss()
                        self.dragMouse = start
                        self.base = origin
                        let dest = self.clamp(
                            NSPoint(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y),
                            self.screen.visibleFrame)
                        self.anchor.setFrameOrigin(dest)
                        if end {
                            self.point = dest
                            self.base = nil
                            self.dragMouse = nil
                        }
                    }))
        } else {
            let view = EdgeTrigger()
            view.callback = { [weak self] inside in
                guard let self else { return }
                self.hoverJob?.cancel()
                if inside {
                    let job = DispatchWorkItem { [weak self] in
                        guard let self, NSEvent.pressedMouseButtons == 0,
                            self.anchor.frame.contains(NSEvent.mouseLocation)
                        else { return }
                        self.open()
                    }
                    self.hoverJob = job
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: job)
                }
            }
            anchor.setFrame(
                NSRect(x: state.trigger == .left ? area.minX : area.maxX - 4, y: area.midY - 74, width: 4, height: 148),
                display: false)
            anchor.contentView = view
        }
        anchor.orderFrontRegardless()
    }
    private func clamp(_ p: NSPoint, _ a: NSRect) -> NSPoint {
        NSPoint(x: min(a.maxX - 70, max(a.minX, p.x)), y: min(a.maxY - 70, max(a.minY, p.y)))
    }
    func toggle() { if flyout.presented { dismiss() } else { open() } }
    func open() {
        guard !flyout.presented else { return }
        let r = anchor.frame
        let a = anchor.screen?.visibleFrame ?? screen.visibleFrame
        let right = r.midX > a.midX
        // AppKit의 화면 좌표는 위쪽으로 갈수록 커집니다.
        let up = a.maxY - r.maxY >= flyout.frame.height
        let x = max(a.minX, min(right ? r.maxX - 157 : r.minX, a.maxX - 157))
        let y = state.trigger == .orb ? (up ? r.maxY - 10 : r.minY - flyout.frame.height + 10) : r.midY - 102
        flyout.setFrameOrigin(NSPoint(x: x, y: max(a.minY, min(y, a.maxY - 205))))
        flyout.contentView = NSHostingView(
            rootView: QuickMenu(
                right: right, up: up,
                action: { [weak self] i in
                    guard let self else { return }
                    self.dismiss()
                    if i == 3 {
                        self.state.onSession?()
                        return
                    }
                    let mode = Mode.allCases[i]
                    if self.state.current.active && self.state.current.mode != mode {
                        self.state.new(nil, mode)
                    } else if self.state.current.mode != mode {
                        self.state.changeMode(mode)
                    }
                    self.state.onPanel?()
                }))
        flyout.prepareToShow()
        flyout.orderFrontRegardless()
        if state.trigger != .orb {
            monitor = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let pt = NSEvent.mouseLocation
                    if self.anchor.frame.contains(pt) || self.flyout.frame.contains(pt) {
                        self.outsideAt = nil
                    } else if let date = self.outsideAt {
                        if Date().timeIntervalSince(date) > 0.25 { self.dismiss() }
                    } else {
                        self.outsideAt = Date()
                    }
                }
            }
        }
    }
}
