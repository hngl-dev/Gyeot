import AppKit
import GyeotCore
import SwiftUI

struct MenuEntry {
    let title: String
    let symbol: String
    let provider: Provider?
    let detail: String?
    let checked: Bool
    let separated: Bool
    let disabled: Bool
    let destructive: Bool
    let children: [MenuEntry]
    let run: () -> Void

    init(
        _ title: String, _ symbol: String, provider: Provider? = nil, detail: String? = nil, checked: Bool = false,
        separated: Bool = false, disabled: Bool = false, destructive: Bool = false,
        children: [MenuEntry] = [], run: @escaping () -> Void = {}
    ) {
        self.title = title
        self.symbol = symbol
        self.provider = provider
        self.detail = detail
        self.checked = checked
        self.separated = separated
        self.disabled = disabled
        self.destructive = destructive
        self.children = children
        self.run = run
    }
    var height: CGFloat { detail == nil ? 35 : 52 }
}

struct GlassMenuButton<Label: View>: View {
    let title: String
    var width: CGFloat = 222
    var above = false
    let entries: () -> [MenuEntry]
    @ViewBuilder let label: () -> Label
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Button {
            shown.toggle()
        } label: {
            label().contentShape(.rect)
        }.buttonStyle(.plain)
            .background(.primary.opacity(shown ? 0.085 : 0), in: .rect(cornerRadius: 9))
            .controlHover()
            .accessibilityLabel(title).help(title)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: shown)
            .modifier(MenuSurface(shown: $shown, width: width, above: above, entries: entries))
    }
}

struct MenuLabel: View {
    let title: String
    var symbol: String?
    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13)) }
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 8).frame(height: 29)
    }
}

// 창 전체에 이벤트 감시기를 추가하지 않고 우클릭한 행만 처리합니다.
private struct SecondaryClick: NSViewRepresentable {
    let click: (CGFloat) -> Void
    final class Capture: NSView {
        var action: ((CGFloat) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                event.type == .rightMouseDown
                    || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) {
            action?(convert(event.locationInWindow, from: nil).x)
        }
        override func mouseDown(with event: NSEvent) { rightMouseDown(with: event) }
    }
    func makeNSView(context: Context) -> Capture { Capture() }
    func updateNSView(_ view: Capture, context: Context) { view.action = click }
}

struct MenuSurface: ViewModifier {
    @Binding var shown: Bool
    var width: CGFloat = 222
    var above = false
    var contextRow = false
    let entries: () -> [MenuEntry]
    @State private var branch: Int?
    @State private var hover: Int?
    @State private var offset: CGFloat?
    @State private var anchorWidth: CGFloat = 0
    func body(content: Content) -> some View {
        let root = shown ? entries() : []
        let parent = branch.flatMap { root.indices.contains($0) ? root[$0] : nil }
        let rows = parent?.children ?? root
        let rowHeight = rows.reduce(CGFloat.zero) { $0 + $1.height + ($1.separated ? 9 : 0) }
        let height = min(366, rowHeight) + 14 + (parent == nil ? 0 : 38)
        let x = offset ?? (contextRow ? max(0, anchorWidth - 38) : 0)
        content
            .overlay {
                if contextRow {
                    SecondaryClick { x in
                        offset = x
                        shown = true
                    }.onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        anchorWidth = $0
                    }
                }
            }
            .background {
                PickerPanel(
                    presented: $shown, size: CGSize(width: width, height: height),
                    menuOffset: x, preferBelow: !above, rowTrigger: contextRow,
                    onKey: { handle($0, rows: rows) }
                ) {
                    GlassMenuCard(
                        rows: rows, parent: parent?.title, hover: $hover, select: { select($0, rows: rows) }, back: back
                    )
                }
            }
            .onChange(of: shown) { _, open in
                if !open {
                    branch = nil
                    hover = nil
                    offset = nil
                }
            }
            .onDisappear { shown = false }
    }
    private func back() {
        hover = nil
        branch = nil
    }
    private func select(_ index: Int, rows: [MenuEntry]) {
        guard rows.indices.contains(index), !rows[index].disabled else { return }
        let entry = rows[index]
        if !entry.children.isEmpty {
            hover = nil
            branch = index
        } else {
            shown = false
            entry.run()
        }
    }
    private func handle(_ key: UInt16, rows: [MenuEntry]) -> Bool {
        let allowed = rows.indices.filter { !rows[$0].disabled }
        guard !allowed.isEmpty else { return false }
        switch key {
        case 53, 123:
            if branch != nil { back() } else { shown = false }
        case 125, 126:
            let direction = key == 125 ? 1 : -1
            let index = hover.flatMap { allowed.firstIndex(of: $0) } ?? (direction == 1 ? -1 : 0)
            hover = allowed[(index + direction + allowed.count) % allowed.count]
        case 36, 76, 49, 124:
            if let i = hover, rows.indices.contains(i), key != 124 || !rows[i].children.isEmpty {
                select(i, rows: rows)
            }
        default: return false
        }
        return true
    }
}

private struct MenuBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct GlassMenuCard: View {
    let rows: [MenuEntry]
    let parent: String?
    @Binding var hover: Int?
    let select: (Int) -> Void
    let back: () -> Void
    @Namespace private var focus
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
    var body: some View {
        VStack(spacing: 0) {
            if let parent {
                Button(action: back) {
                    HStack(spacing: 9) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text(parent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer()
                    }.padding(.horizontal, 11).frame(height: 34).contentShape(.rect)
                }.buttonStyle(.plain).controlHover().padding(.bottom, 4).help("이전 메뉴")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { i in
                            if rows[i].separated {
                                Rectangle().fill(.white.opacity(0.11)).frame(height: 1).padding(.horizontal, 9).padding(
                                    .vertical, 4)
                            }
                            row(i).id(i)
                        }
                    }.padding(.horizontal, 1)
                        .animation(reduced ? nil : .smooth(duration: 0.17), value: hover)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: hover) { _, i in if let i { proxy.scrollTo(i) } }
            }.id(parent)
        }
        .padding(7)
        .foregroundStyle(.white.opacity(0.94))
        .background {
            if !opaque { MenuBlur() }
            Color(white: 0.093).opacity(opaque ? 1 : 0.76)
            LinearGradient(
                colors: [.white.opacity(0.055), .clear, .black.opacity(0.045)], startPoint: .topLeading,
                endPoint: .bottomTrailing)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.28), .white.opacity(0.09), .white.opacity(0.16)], startPoint: .topLeading,
                    endPoint: .bottomTrailing), lineWidth: 0.85
            ).allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
    }
    private func row(_ index: Int) -> some View {
        let entry = rows[index]
        let highlighted = hover == index
        let tint = entry.destructive ? Color(red: 1, green: 0.53, blue: 0.51) : Color.white
        return Button {
            select(index)
        } label: {
            HStack(spacing: 10) {
                if let provider = entry.provider, provider.logo != nil {
                    ProviderLogo(provider: provider, size: 17).frame(width: 18)
                } else {
                    Image(systemName: entry.symbol).font(.system(size: 14, weight: .regular))
                        .frame(width: 18).foregroundStyle(tint.opacity(highlighted || entry.checked ? 1 : 0.77))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.system(size: 14, weight: entry.checked ? .medium : .light))
                        .lineLimit(1).truncationMode(.middle)
                    if let detail = entry.detail {
                        Text(detail).lineLimit(1).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.59))
                    }
                }
                Spacer(minLength: 1)
                if !entry.children.isEmpty {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(
                        .secondary)
                } else if entry.checked {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(tint.opacity(0.94)).padding(.horizontal, 10).frame(height: entry.height)
            .background {
                if entry.checked {
                    let lens = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    lens.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.15), .white.opacity(0.054), .white.opacity(0.09)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .overlay {
                        lens.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.32), .white.opacity(0.075), .white.opacity(0.16)],
                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                }
                if highlighted {
                    RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.105))
                        .matchedGeometryEffect(id: "hover", in: focus)
                }
            }.contentShape(.rect)
        }
        .buttonStyle(.plain).actionPointer()
        .accessibilityAddTraits(entry.checked ? .isSelected : [])
        .disabled(entry.disabled).opacity(entry.disabled ? 0.4 : 1)
        .onHover { inside in
            if inside && !entry.disabled { hover = index } else if hover == index { hover = nil }
        }
    }
}
