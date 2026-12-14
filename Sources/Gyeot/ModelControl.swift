import GyeotCore
import SwiftUI

extension Model {
    var pickerName: String {
        name.replacingOccurrences(of: #"^(GPT-[0-9.]+)-"#, with: "$1 ", options: .regularExpression)
    }
}

private struct EffortLabel: View {
    let value: String
    @Environment(\.accessibilityReduceMotion) private var reduced

    @State private var visible: String

    init(value: String) {
        self.value = value
        _visible = State(initialValue: value)
    }

    var body: some View {
        ZStack {
            Text(visible).fixedSize().id(visible)
                .transition(.push(from: .bottom))
        }
        .mask { Rectangle().padding(.horizontal, -45) }
        .onChange(of: value) { _, next in
            withAnimation(reduced ? nil : .smooth(duration: 0.15)) {
                visible = next
            }
        }
    }
}

struct ModelControl: View {
    @ObservedObject var state: Workspace
    var fixedProvider: Provider? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var open = false
    @State private var expanded = false
    @State private var browsing: Provider = .codex
    @State private var transfer: Transfer?

    private struct Transfer: Identifiable {
        let provider: Provider
        let model: Model
        let session: UUID
        var id: String { provider.id + model.id }
    }
    private var provider: Provider { fixedProvider ?? state.current.provider }
    private var choice: Choice { state.choice(for: provider) }
    private var model: Model? { state.catalogs[provider]?.models.first { $0.id == choice.model } }
    private var hint: String? { fixedProvider == nil ? state.connectionHint : nil }
    private var locked: Bool { fixedProvider == nil && state.current.active }

    private var fast: Bool {
        provider == .codex && model?.fastEnabled(for: choice) == true
    }

    private var effortLabel: String { (model?.displayedEffort(for: choice) ?? choice.effort).effortName }

    private func present() {
        browsing = provider
        expanded = model == nil
        open.toggle()
    }

    private func select(_ model: Model) {
        guard !locked else { return }
        if let fixedProvider {
            if choice.model != model.id || (try? model.resolved(choice)) == nil {
                state.configure(fixedProvider, model.initialChoice)
            }
        } else if browsing != provider && (!state.current.draft.isEmpty || state.current.draftPhoto != nil) {
            open = false
            transfer = Transfer(provider: browsing, model: model, session: state.selected)
            return
        } else {
            state.changeModel(provider: browsing, model: model)
        }
        expanded = false
    }

    var body: some View {
        Button(action: present) {
            HStack(spacing: 3) {
                if fixedProvider == nil { ProviderLogo(provider: provider, size: 14).padding(.trailing, 2) }
                if fast {
                    Lightning(active: true).frame(width: 16, height: 16).transition(
                        .scale(scale: 0.85).combined(with: .opacity))
                }
                Text(hint ?? model?.pickerName ?? "모델 선택")
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 165)
                if let model, !model.levels.isEmpty, hint == nil {
                    EffortLabel(value: effortLabel).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(.primary.opacity(open ? 0.085 : 0.045), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain).font(.system(size: 13, weight: .regular))
        .animation(reduced ? nil : .smooth(duration: 0.16), value: effortLabel)
        .animation(reduced ? nil : .smooth(duration: 0.18), value: fast)
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: open)
        .fixedSize(horizontal: true, vertical: true)
        .controlHover(.capsule).help("모델과 추론 수준 선택")
        .accessibilityLabel(
            [model?.pickerName ?? provider.rawValue, effortLabel, fast ? "Fast" : ""].joined(separator: " ")
        )
        .disabled(locked)
        .background {
            PickerPanel(
                presented: $open, size: CGSize(width: 256, height: expanded ? 324 : 98),
                onEscape: {
                    if expanded && model != nil { expanded = false } else { open = false }
                }
            ) {
                if expanded {
                    ModelChooser(
                        state: state, fixed: fixedProvider != nil, browsing: $browsing,
                        select: select,
                        accounts: {
                            open = false
                            state.accounts()
                        })
                } else {
                    ModelPopover(state: state, provider: provider, model: model, fast: fast) {
                        browsing = provider
                        expanded = true
                    }
                }
            }
        }
        .onChange(of: locked) { _, active in if active { open = false } }
        .onChange(of: state.visible) { _, _ in open = false }
        .onChange(of: open) { _, visible in
            if !visible {
                expanded = false
                if fixedProvider == nil { state.focusID += 1 }
            }
        }
        .alert(
            "새 대화에 작성 중인 내용도 복사할까요?",
            isPresented: Binding(get: { transfer != nil }, set: { if !$0 { transfer = nil } }),
            presenting: transfer
        ) { target in
            Button("초안 복사") {
                if target.session == state.selected {
                    state.changeModel(provider: target.provider, model: target.model, copyDraft: true)
                }
            }
            Button("빈 대화 열기") {
                if target.session == state.selected {
                    state.changeModel(provider: target.provider, model: target.model)
                }
            }
            Button("취소", role: .cancel) {}
        } message: { target in
            let contents = state.current.draftPhoto == nil ? "작성 중인 글을" : "작성 중인 글과 첨부 사진을"
            Text(
                "\(target.provider.rawValue) 새 대화에 \(contents) 복사합니다. 이전 대화는 옮기지 않으며 보내기 전에는 전송하지 않습니다.\n\n"
                    + String(state.current.draft.prefix(220)) + (state.current.draft.count > 220 ? "…" : ""))
        }
    }
}

private struct ModelPopover: View {
    @ObservedObject var state: Workspace
    let provider: Provider
    let model: Model?
    let fast: Bool
    let showModels: () -> Void
    private var choice: Choice { state.choice(for: provider) }
    private var effort: String { model?.displayedEffort(for: choice) ?? choice.effort }
    private var levels: [String] { model?.effortStops ?? [] }
    private var enabled: Bool { model != nil && !levels.isEmpty && !state.loading.contains(provider) }
    private var title: String {
        guard model != nil else { return provider.rawValue }
        guard !levels.isEmpty else { return "별도 단계 없음" }
        return effort.isEmpty || levels.contains(effort) ? effort.effortName : "단계 선택"
    }

    private func set(_ next: String) {
        guard enabled, next != choice.effort else { return }
        var changed = choice
        changed.effort = next
        state.configure(provider, changed)
    }

    var body: some View {
        ZStack {
            if provider == .codex, let model, let tier = model.fastTier {
                FastButton(active: fast, speed: model.speedLabel) {
                    var changed = choice
                    changed.serviceTier = fast ? "default" : tier
                    state.configure(provider, changed)
                }
                .disabled(state.loading.contains(provider))
                .position(x: 18, y: 21)
            }
            Button(action: showModels) {
                VStack(spacing: 1) {
                    EffortLabel(value: title).frame(width: 112).font(.system(size: 13.5, weight: .regular)).tracking(
                        0.2
                    ).offset(y: -1)
                        .foregroundStyle(Color(.sRGB, red: 203 / 255, green: 224 / 255, blue: 245 / 255))
                    HStack(spacing: 2) {
                        Text(model?.pickerName ?? "모델 선택").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 7, weight: .medium)).opacity(0.6)
                    }
                    .font(.system(size: 12, weight: .regular)).tracking(0.06).foregroundStyle(Color(white: 0.6))
                    .offset(x: 4)
                }.frame(minWidth: 122, maxWidth: 174).fixedSize(horizontal: true, vertical: false).frame(height: 40)
                    .contentShape(.rect)
            }
            .help("모델 선택").controlHover()
            .position(x: 128, y: 30)

            Button {
                if let model { set(model.initialChoice.effort) }
            } label: {
                Path { p in
                    p.addArc(
                        center: CGPoint(x: 7, y: 7), radius: 5.9, startAngle: .degrees(213),
                        endAngle: .degrees(161), clockwise: false)
                    p.move(to: CGPoint(x: 1.1, y: 1.6))
                    p.addLine(to: CGPoint(x: 1.2, y: 5.0))
                    p.addLine(to: CGPoint(x: 4.5, y: 4.7))
                }.stroke(style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 14)
                    .foregroundStyle(Color(white: 0.49)).frame(width: 32, height: 32).contentShape(.rect)
            }
            .controlHover().disabled(!enabled || model?.initialChoice.effort == choice.effort)
            .help("기본 추론 수준으로 돌아가기").accessibilityLabel("추론 수준 초기화")
            .position(x: 235, y: 21)

            if !levels.isEmpty {
                EffortTrack(stops: levels, selected: effort, fast: fast, choose: set)
                    .frame(width: 230, height: 32).disabled(!enabled)
                    .position(x: 128, y: 73)
            } else {
                Button(action: showModels) {
                    Text(model == nil ? "모델 선택" : "모델 변경")
                        .font(.system(size: 12)).frame(width: 230, height: 26)
                        .background(.white.opacity(0.08), in: .capsule).contentShape(.capsule)
                }.controlHover(.capsule).position(x: 128, y: 73)
            }
        }
        .frame(width: 256, height: 98)
        .pickerSurface()
    }
}

extension View {
    func pickerSurface(shade: Double = 41) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .circular)
        return self.buttonStyle(.plain).environment(\.colorScheme, .dark)
            .background(shape.fill(Color(white: shade / 255)))
            .overlay { shape.strokeBorder(Color(white: (shade + 17) / 255), lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct Lightning: View {
    let active: Bool
    var body: some View {
        let bolt = Path { p in
            p.move(to: CGPoint(x: 7.1, y: 0.8))
            p.addLine(to: CGPoint(x: 1.6, y: 8.1))
            p.addLine(to: CGPoint(x: 6.3, y: 8.1))
            p.addLine(to: CGPoint(x: 5.6, y: 13.2))
            p.addLine(to: CGPoint(x: 11.5, y: 5.2))
            p.addLine(to: CGPoint(x: 6.6, y: 5.2))
            p.closeSubpath()
        }
        bolt.fill(.foreground.opacity(active ? 1 : 0))
            .overlay { bolt.stroke(style: StrokeStyle(lineWidth: active ? 1.6 : 1.2, lineJoin: .round)) }
            .frame(width: 13, height: 14)
    }
}

private struct FastButton: View {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    let active: Bool
    let speed: String?
    let toggle: () -> Void
    @State private var hovered = false
    @State private var tip = false

    var body: some View {
        Button {
            tip = false
            toggle()
        } label: {
            Lightning(active: active)
                .foregroundStyle(
                    active ? Color(.sRGB, red: 152 / 255, green: 193 / 255, blue: 236 / 255) : Color(white: 0.47)
                )
                .frame(width: 26, height: 26).contentShape(.rect)
        }
        .background(.white.opacity(hovered ? 0.055 : 0), in: .rect(cornerRadius: 7))
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: active)
        .animation(reduced ? nil : .easeOut(duration: 0.11), value: hovered)
        .actionPointer()
        .onHover { inside in
            hovered = enabled && inside
            if !hovered { tip = false }
        }
        .task(id: hovered) {
            guard hovered else { return }
            try? await Task.sleep(for: .milliseconds(320))
            if !Task.isCancelled { tip = true }
        }
        .accessibilityLabel("Fast 모드")
        .accessibilityValue(active ? "켬" : "끔")
        .accessibilityHint("사용량이 증가합니다")
        .background {
            PickerPanel(presented: $tip, size: CGSize(width: 86, height: 48), isTip: true) {
                VStack(spacing: 2) {
                    Text(speed ?? "Fast 모드")
                    Text("사용량 증가").foregroundStyle(.secondary)
                }
                .font(.system(size: 12)).frame(width: 86, height: 48).pickerSurface()
            }
        }
    }
}
