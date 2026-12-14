import AppKit
import SwiftUI

enum ControlHighlight {
    case rounded, capsule, circle
}

extension View {
    func controlHover(_ shape: ControlHighlight = .rounded) -> some View {
        modifier(ControlHover(shape: shape))
    }
    // 이미 별도의 강조 효과가 있는 버튼은 포인터만 맞춥니다.
    func actionPointer() -> some View { modifier(ControlHover(shape: nil)) }
}

private struct ControlHover: ViewModifier {
    let shape: ControlHighlight?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var inside = false
    @State private var ownsCursor = false

    // 비활성 창과 떠 있는 입력 패널에서는 SwiftUI의 포인터가 적용되지 않을 수 있습니다.
    private func updatePointer(_ over: Bool) {
        if over && enabled {
            if NSCursor.current != .pointingHand {
                NSCursor.pointingHand.set()
                ownsCursor = true
            }
        } else if ownsCursor {
            if NSCursor.current == .pointingHand { NSCursor.arrow.set() }
            ownsCursor = false
        }
    }

    func body(content: Content) -> some View {
        let active = enabled && inside
        content.overlay {
            Group {
                switch shape {
                case nil: EmptyView()
                case .rounded:
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.095))
                case .capsule:
                    Capsule().fill(.primary.opacity(0.10))
                case .circle:
                    Circle().stroke(.primary.opacity(0.36), lineWidth: 1.5).padding(-3)
                }
            }.allowsHitTesting(false)
                .opacity(active ? 1 : 0)
                .animation(reduced ? nil : .easeOut(duration: 0.12), value: active)
        }
        .pointerStyle(enabled ? .link : nil)
        .onHover { over in
            inside = over
            updatePointer(over)
        }
        .onChange(of: enabled) { _, _ in updatePointer(inside) }
        .onDisappear { updatePointer(false) }
    }
}
