import GyeotCore
import SwiftUI

struct EffortTrack: View {
    let stops: [String]
    let selected: String
    let fast: Bool
    let choose: (String) -> Void
    @State private var hoverX: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @State private var drag: CGFloat?
    @FocusState private var focused: Bool
    @State private var keyboard = false
    private var current: Int { stops.firstIndex(of: selected) ?? 0 }

    private func step(_ delta: Int) {
        let index = current + delta
        if enabled && stops.indices.contains(index) {
            keyboard = true
            choose(stops[index])
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let axis = EffortAxis(stops: stops, width: proxy.size.width)
            let center = axis.points.indices.contains(current) ? axis.points[current] : 13
            let x = drag ?? center
            let near = enabled ? hoverX.flatMap { axis.index(at: $0) } : nil
            let touching = drag != nil || near == current && hoverX != nil
            let travel: Animation? = reduced ? nil : .spring(duration: 0.25, bounce: 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 58 / 255.0))
                    .overlay { Capsule().strokeBorder(.white.opacity(0.045), lineWidth: 1) }
                    .frame(height: 24)
                // 같은 좌표에서 채움과 손잡이를 움직여 이동 중에도 경계가 벌어지지 않습니다.
                Capsule()
                    .fill(Color(.sRGB, red: 49 / 255, green: 131 / 255, blue: 216 / 255))
                    .frame(width: x + 12, height: 24)
                if fast && !reduced {
                    Sparks().frame(height: 24)
                        .mask(alignment: .leading) { Capsule().frame(width: x + 12, height: 24) }
                        .allowsHitTesting(false).transition(.opacity)
                }
                ForEach(axis.points.indices, id: \.self) { index in
                    let point = axis.points[index]
                    let over = near == index && drag == nil
                    Circle().fill(.white.opacity(point < x ? 0.29 : 0.19))
                        .frame(width: 4, height: 4)
                        .scaleEffect(over ? 2 : 1)
                        .opacity(!fast || index == axis.points.count - 1 || over ? 1 : 0)
                        .animation(reduced ? nil : .easeOut(duration: 0.12), value: over)
                        .offset(x: point - 2)
                }
                Circle().fill(.white)
                    .frame(width: 28, height: 28)
                    .overlay {
                        if focused && keyboard {
                            Circle().inset(by: 2).strokeBorder(.blue, lineWidth: 1.5)
                        }
                    }
                    .scaleEffect(touching ? 32.0 / 28 : 1)
                    .animation(reduced ? nil : .smooth(duration: 0.16), value: touching)
                    .offset(x: x - 14)
            }
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: fast)
            .animation(drag == nil ? travel : nil, value: x)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(.rect)
            .overlay {
                TrackPointer { x, phase in
                    guard enabled else { return }
                    keyboard = false
                    focused = true
                    // 클릭은 눈금으로 부드럽게 이동하고 직접 끌 때만 포인터에 고정합니다.
                    drag = phase == .leftMouseDragged ? min(proxy.size.width - 13, max(13, x)) : nil
                    if let index = axis.index(at: x), phase == .leftMouseUp || selected != stops[index] {
                        choose(stops[index])
                    }
                }
            }.actionPointer()
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverX = point.x
                case .ended: hoverX = nil
                }
            }
        }
        .frame(height: 32)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            step(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            step(1)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("추론 수준")
        .accessibilityValue(selected.effortName)
        .accessibilityAdjustableAction { action in
            switch action {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }
}

/// 마우스를 누른 순간부터 놓을 때까지 같은 뷰의 좌표로 처리합니다.
private struct TrackPointer: NSViewRepresentable {
    let update: (CGFloat, NSEvent.EventType) -> Void

    final class Input: NSView {
        var update: ((CGFloat, NSEvent.EventType) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { sample(event) }
        override func mouseDragged(with event: NSEvent) { sample(event) }
        override func mouseUp(with event: NSEvent) { sample(event) }
        private func sample(_ event: NSEvent) {
            update?(convert(event.locationInWindow, from: nil).x, event.type)
        }
    }

    func makeNSView(context: Context) -> Input { Input() }
    func updateNSView(_ view: Input, context: Context) { view.update = update }
}

private struct Sparks: View {
    var body: some View {
        TimelineView(.animation) { clock in
            Canvas { ctx, size in
                let t = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120)
                for i in 0..<12 {
                    let n = Double(i)
                    let x = (n * 0.618 + t * 0.05 + 0.03 * sin(t + 3 * n) + 1).truncatingRemainder(dividingBy: 1)
                    let y = 0.5 + 0.35 * sin(n * 6.81 + t * 1.14)
                    let alpha = 0.38 + 0.28 * sin(4.21 * n + 2.4 * t)
                    let radius = 0.65 + alpha
                    let p = CGPoint(x: x * size.width, y: y * size.height)
                    let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                    ctx.fill(
                        Path(ellipseIn: rect.insetBy(dx: -1.6, dy: -1.6)), with: .color(.white.opacity(alpha * 0.11)))
                    ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
                }
            }
        }
    }
}
