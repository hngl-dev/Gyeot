import AppKit
import GyeotCore
import SwiftUI

struct IconButton: View {
    var symbol: String, label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 30, height: 30)
                .scaleEffect(enabled && hovered && !reduced ? 1.06 : 1)
                .background(.white.opacity(enabled && hovered ? 0.09 : 0), in: .circle)
                .contentShape(.circle)
        }
        .onHover { hovered = $0 }
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
        .buttonStyle(.plain).actionPointer().help(label).accessibilityLabel(label)
    }
}

final class PromptTextView: NSTextView {
    var change: ((String) -> Void)?
    var send: (() -> Void)?
    var escape: (() -> Void)?
    var pastePhoto: ((Data) -> Void)?
    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        if board.string(forType: .string) == nil,
            let data = board.data(forType: .png) ?? board.data(forType: .tiff),
            let jpeg = PastedPhoto.jpeg(data, limit: 1600), let pastePhoto
        {
            pastePhoto(jpeg)
            return
        }
        super.paste(sender)
    }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), pastePhoto != nil,
            NSPasteboard.general.availableType(from: [.png, .tiff]) != nil
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }
    var focusVersion = -1
    weak var references: ReferenceMenu?
    override func didChangeText() {
        super.didChangeText()
        if !hasMarkedText() {
            change?(string)
            references?.update()
        }
    }
    override func mouseDown(with event: NSEvent) {
        if let panel = window as? ComposerWindow, string.isEmpty, !hasMarkedText() {
            panel.makeFirstResponder(self)
            panel.beginMove(event)
            return
        }
        super.mouseDown(with: event)
        if references?.visible == true { references?.update() }
    }
    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            && references?.key(event.keyCode) == true
        {
            return
        }
        switch Int(event.keyCode) {
        case 36, 76:
            if event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else if !event.isARepeat {
                change?(string)
                send?()
            }
        case 53: escape?()
        case 48:
            if event.modifierFlags.contains(.shift) {
                window?.selectPreviousKeyView(self)
            } else {
                window?.selectNextKeyView(self)
            }
        default:
            super.keyDown(with: event)
            if references?.visible == true && [123, 124, 115, 119].contains(event.keyCode) { references?.update() }
        }
    }
}
struct Prompt: NSViewRepresentable {
    let references: ReferenceMenu
    let state: Workspace
    let value: String
    let focus: Int
    let panel: Bool
    let change: (String) -> Void
    let send: () -> Void
    let escape: () -> Void
    func makeNSView(context: Context) -> NSScrollView {
        let v = NSScrollView()
        v.drawsBackground = false
        v.hasVerticalScroller = true
        v.autohidesScrollers = true
        v.scrollerStyle = .overlay
        let input = PromptTextView(frame: .zero)
        input.drawsBackground = false
        input.isRichText = false
        input.isEditable = true
        input.isSelectable = true
        input.allowsUndo = true
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.textContainerInset = NSSize(width: 0, height: 3)
        input.textContainer?.lineFragmentPadding = 0
        input.minSize = .zero
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.autoresizingMask = .width
        input.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        input.textContainer?.widthTracksTextView = true
        input.font = .systemFont(ofSize: panel ? 18 : 15, weight: .regular)
        input.insertionPointColor = panel ? .white : .controlAccentColor
        input.textColor = panel ? .white : .labelColor
        input.setAccessibilityLabel("메시지 입력")
        v.documentView = input
        return v
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let v = scroll.documentView as? PromptTextView else { return }
        v.references = references
        references.setup(v, state: state)
        v.pastePhoto = { [weak state] photo in state?.updatePhoto(photo) }
        v.change = change
        v.send = send
        v.escape = escape
        if !v.hasMarkedText() && v.string != value {
            v.string = value
            v.setSelectedRange(NSRange(location: (value as NSString).length, length: 0))
        }
        if v.focusVersion != focus {
            v.focusVersion = focus
            DispatchQueue.main.async { [weak v] in
                if let v, let window = v.window, window.isKeyWindow {
                    window.makeFirstResponder(v)
                    v.scrollRangeToVisible(v.selectedRange())
                }
            }
        }
    }
}
struct Editor: View {
    @StateObject private var references = ReferenceMenu()
    @ObservedObject var state: Workspace
    var panel = true
    var body: some View {
        let session = state.current
        HStack(alignment: .top, spacing: 10) {
            if let photo = session.draftPhoto {
                PhotoPreview(data: photo, size: 49)
                    .overlay(alignment: .topTrailing) {
                        Button {
                            state.updatePhoto(nil)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                                .frame(width: 19, height: 19).background(.black.opacity(0.72), in: .circle)
                        }.buttonStyle(.plain).controlHover(.circle).help("첨부 이미지 제거")
                            .accessibilityLabel("첨부 이미지 제거").offset(x: 4, y: -3)
                    }
            }
            ZStack(alignment: .topLeading) {
                if session.draft.isEmpty {
                    Text(
                        session.active
                            ? "다음 메시지를 작성하세요. 작업이 끝나면 보낼 수 있어요."
                            : (panel && !session.turns.isEmpty ? "이어서 물어보세요" : session.mode.placeholder)
                    ).font(
                        .system(size: panel ? 18 : 15)
                    ).foregroundStyle(
                        panel ? Color.white.opacity(0.75) : Color.secondary
                    ).padding(.top, 4).allowsHitTesting(false).accessibilityHidden(true)
                }
                Prompt(
                    references: references, state: state, value: session.draft, focus: state.focusID, panel: panel,
                    change: { state.updateDraft($0, in: session.id, mode: session.mode) },
                    send: { if state.selected == session.id && state.current.mode == session.mode { state.send() } },
                    escape: { if panel { state.onHide?() } else { NSApp.keyWindow?.performClose(nil) } }
                )
                .background { ReferenceSurface(menu: references, state: state, panel: panel) }
                .id(session.id.uuidString + session.mode.rawValue)
                .onChange(of: session.id) { _, _ in references.dismiss() }
                .onChange(of: session.mode) { _, _ in references.dismiss() }
            }
        }
    }
}

struct GlassModes: View {
    @ObservedObject var state: Workspace
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.accessibilityReduceTransparency) var solid
    @Namespace private var lens
    @State private var highlight: CGFloat = 0.32
    private var specular: some View {
        Capsule().strokeBorder(
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.87), location: 0), .init(color: .white.opacity(0.08), location: 0.32),
                    .init(color: .white.opacity(0.22), location: 0.63), .init(color: .white.opacity(0.76), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
    }
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Mode.allCases) { mode in
                    let selected = mode == state.current.mode
                    Button {
                        state.changeMode(mode)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.icon).font(.system(size: 13.5, weight: .medium))
                            Text(mode.rawValue).font(.system(size: 14, weight: selected ? .semibold : .medium))
                        }
                        .foregroundStyle(Color.white.opacity(selected ? 1 : 0.84))
                        .shadow(color: .black.opacity(0.28), radius: 1, y: 0.5)
                        .frame(width: mode == .plan ? 119 : 95, height: 38)
                        .contentShape(.capsule)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            stops: [
                                                .init(color: .white.opacity(0.38), location: 0),
                                                .init(color: .white.opacity(0.20), location: 0.12),
                                                .init(color: .white.opacity(solid ? 0.27 : 0.11), location: 0.54),
                                                .init(color: .white.opacity(0.16), location: 0.9),
                                                .init(color: .white.opacity(0.35), location: 1),
                                            ], startPoint: .top, endPoint: .bottom)
                                    )
                                    .glassEffect(.clear.interactive(), in: .capsule)
                                    .overlay {
                                        Capsule().fill(
                                            RadialGradient(
                                                colors: [.white.opacity(0.32), .clear],
                                                center: UnitPoint(x: highlight, y: 0.01), startRadius: 1, endRadius: 33)
                                        )
                                        Capsule().inset(by: 1.4).strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.35), .clear, .white.opacity(0.28)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7)
                                        Capsule().inset(by: 2.5).strokeBorder(
                                            .black.opacity(0.12), lineWidth: 1.0
                                        ).blur(radius: 1.1)
                                        specular
                                    }.allowsHitTesting(false)
                                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                                    .matchedGeometryEffect(id: "lens", in: lens)
                            }
                        }
                        .onContinuousHover { phase in
                            if !reduce && selected, case .active(let point) = phase {
                                highlight = min(1, max(0, point.x / (mode == .plan ? 119 : 95)))
                            }
                        }
                    }.buttonStyle(.plain).controlHover(.capsule).disabled(state.current.active)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .animation(reduce ? nil : .spring(duration: 0.34, bounce: 0), value: state.current.mode)
            .padding(5)
            .background {
                Capsule().fill(Color(white: 0.065).opacity(solid ? 1 : 0.40))
                    .overlay {
                        Capsule().fill(
                            LinearGradient(
                                colors: [.white.opacity(0.06), .clear, .white.opacity(0.035)],
                                startPoint: .top, endPoint: .bottom))
                        Capsule().inset(by: 1.5).strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.28), .clear, .white.opacity(0.15)], startPoint: .top,
                                endPoint: .bottom), lineWidth: 1
                        ).blur(radius: 0.6)
                    }
            }
            .glassEffect(.clear.tint(.black.opacity(0.16)), in: .capsule)
            .overlay { specular.allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.24), radius: 13, y: 6)
        }
        .environment(\.colorScheme, .dark)
    }
}

extension String {
    var effortName: String {
        switch self {
        case "": "기본"
        case "none": "None"
        case "xhigh": "Extra High"
        default: capitalized
        }
    }
}
// 색을 입히지 않고, 같은 유리를 입력창과 설정 미리보기에 사용합니다.
struct ComposerGlass: View {
    var height: CGFloat = 130
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 31, style: .continuous)
        shape.fill(
            LinearGradient(
                colors: [
                    Color(white: 0.17).opacity(opaque ? 1 : 0.37),
                    Color(white: 0.045).opacity(opaque ? 1 : 0.43),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .glassEffect(.clear.tint(.black.opacity(0.14)), in: shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.56), .white.opacity(0.10), .white.opacity(0.28)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85)
        }
        .shadow(color: .black.opacity(0.15), radius: 16, y: 7)
        .frame(width: 516, height: height)
    }
}

struct QuickPanel: View {
    @ObservedObject var state: Workspace
    let resize: (CGFloat?) -> Void
    @State private var overGrip = false
    @State private var transcriptHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var expanded: Bool { state.last != nil }

    var body: some View {
        GeometryReader { geometry in
            let extra = max(0, geometry.size.height - QuickPanelLayout.compact.height)
            VStack(spacing: 11) {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        if expanded {
                            VStack(spacing: 0) {
                                HStack(spacing: 8) {
                                    IconButton(symbol: "xmark", label: "미니 대화창 닫기") { state.onHide?() }
                                        .background(.white.opacity(0.075), in: .circle)
                                    PanelDragArea()
                                    IconButton(symbol: "square.and.pencil", label: "새 대화") { state.new() }
                                    sessions
                                }.padding(.horizontal, 18).frame(height: QuickPanelLayout.header)
                                History(state: state, measure: { transcriptHeight = $0 })
                                    .id(state.selected)
                                    .frame(height: max(1, extra - QuickPanelLayout.header))
                            }.frame(width: 516)
                        }
                    }
                    .frame(height: extra, alignment: .top).clipped()
                    .opacity(min(1, extra / 105))
                    composer
                }
                .frame(width: 516)
                .background {
                    ComposerGlass(height: 130 + extra)
                        .overlay {
                            RoundedRectangle(cornerRadius: 31, style: .continuous)
                                .fill(.black.opacity(0.24 * min(1, extra / 150)))
                        }
                }
                .overlay(alignment: .top) {
                    PanelDragArea().frame(width: expanded ? 280 : 474, height: 17)
                        .overlay {
                            Capsule().fill(.white.opacity(overGrip ? 0.66 : 0.26))
                                .frame(width: overGrip && !reduced ? 42 : 32, height: 3)
                                .animation(reduced ? nil : .smooth(duration: 0.19), value: overGrip)
                                .allowsHitTesting(false)
                        }
                        .onHover { overGrip = $0 }
                }
                .overlay(alignment: .top) {
                    if state.season != .clear && state.visible {
                        Atmosphere(kind: state.season, power: state.power, visible: state.visible)
                            .frame(width: 590, height: geometry.size.height)
                            .offset(y: -112)
                            .allowsHitTesting(false).accessibilityHidden(true)
                            .transition(reduced ? .identity : .opacity.animation(.easeOut(duration: 0.13)))
                    }
                }
                GlassModes(state: state)
            }
            .padding(.top, 112).frame(width: 590, alignment: .top)
        }
        .environment(\.colorScheme, .dark).foregroundStyle(.white)
        .onChange(of: expanded ? transcriptHeight : nil, initial: true) { _, height in
            if height == nil { transcriptHeight = 0 }
            resize(height)
        }
        .onExitCommand { state.onHide?() }
    }

    private var sessions: some View {
        IconButton(symbol: "sidebar.left", label: "세션 열기") { state.onSession?() }
    }

    private var composer: some View {
        VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                if let msg = state.status {
                    Text(msg).font(.system(size: 14)).lineLimit(2)
                    Button("다시 저장") { state.save(state.selected) }.controlSize(.small).controlHover(.capsule)
                } else {
                    Editor(state: state)
                }
                if !expanded { sessions }
            }.frame(maxWidth: .infinity, minHeight: 54, maxHeight: 54, alignment: .topLeading)
            HStack(spacing: 9) {
                WeatherButton(state: state)
                if !expanded {
                    IconButton(symbol: "square.and.pencil", label: "새 대화") { state.new() }
                }
                IconButton(symbol: "gearshape", label: "설정") { state.onPreferences?() }
                PanelDragArea().frame(minWidth: 1, maxWidth: .infinity, maxHeight: .infinity)
                if !state.current.active {
                    AccessButton(state: state, provider: state.current.provider, compact: true)
                    ToolButton(state: state)
                }
                ModelControl(state: state)
                sendButton(stop: state.current.active).disabled(
                    state.current.active
                        ? state.last?.stage == .cancelling
                        : state.current.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.frame(height: 39)
        }.padding(.leading, expanded ? 26 : 22).padding(.trailing, expanded ? 24 : 18).padding(.top, 4)
            .frame(width: 516, height: 130)
            .background {
                let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.11), .white.opacity(0.035)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.8) }
                .padding(9).opacity(expanded ? 1 : 0)
                .animation(reduced ? nil : .smooth(duration: 0.23), value: expanded)
            }
    }

    private func sendButton(stop: Bool) -> some View {
        Button {
            if stop { state.stop() } else { state.send() }
        } label: {
            Image(systemName: stop ? "stop.fill" : "arrow.up").font(.system(size: stop ? 14 : 18, weight: .semibold))
                .foregroundStyle(Color(white: 0.105)).frame(width: 36, height: 36)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [Color.white, Color.white.opacity(0.72)], startPoint: .topLeading,
                            endPoint: .bottomTrailing))
                )
                .overlay(Circle().stroke(.white.opacity(0.65), lineWidth: 1))
        }.buttonStyle(.plain).controlHover(.circle).help(stop ? "중지" : "보내기 (Enter)").accessibilityLabel(
            stop ? "중지" : "보내기")
    }
}
struct WeatherButton: View {
    @ObservedObject var state: Workspace
    @State private var presented = false
    var body: some View {
        IconButton(symbol: state.season == .clear ? "cloud.sun" : state.season.symbol, label: "날씨와 강도") {
            presented.toggle()
        }
        .popover(isPresented: $presented) {
            WeatherSettings(state: state).padding(18).frame(width: 292)
        }
    }
}

struct WeatherSettings: View {
    @ObservedObject var state: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("입력창 효과").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(Season.allCases) { s in
                    Button {
                        state.season = s
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: s.symbol).font(.system(size: 19)).foregroundStyle(.primary)
                            Text(s.title).font(.system(size: 12, weight: .medium))
                        }.frame(maxWidth: .infinity, minHeight: 57).background(
                            RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(s == state.season ? 0.17 : 0.07))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12).strokeBorder(
                                s == state.season ? Color.primary.opacity(0.57) : .clear, lineWidth: 1))
                    }.buttonStyle(.plain).controlHover().foregroundStyle(.primary)
                }
            }
            HStack {
                Text("강도")
                Slider(value: $state.power, in: 0.2...1.0).accessibilityLabel("날씨 효과 강도").controlHover(.capsule)
                Text(state.power, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 42)
            }
            .disabled(state.season == .clear)
        }
    }
}
