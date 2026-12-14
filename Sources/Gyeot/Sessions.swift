import AppKit
import GyeotCore
import SwiftUI

struct SessionsView: View {
    @ObservedObject var state: Workspace
    @StateObject private var nav = SessionNavigation()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var sidebar = true
    @State private var width: CGFloat = 350
    @State private var startWidth: CGFloat?
    @State private var back = [UUID]()
    @State private var forward = [UUID]()
    @State private var navigating = false

    private func travel(_ previous: Bool) {
        var stack = previous ? back : forward
        while let id = stack.popLast() {
            guard state.sessions.contains(where: { $0.id == id }), state.selected != id else { continue }
            if previous {
                back = stack
                forward.append(state.selected)
            } else {
                forward = stack
                back.append(state.selected)
            }
            navigating = true
            state.select(id)
            return
        }
        if previous { back.removeAll() } else { forward.removeAll() }
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                SessionSidebar(state: state, nav: nav)
                    .padding(.top, 40)
                    .frame(width: width)
                    .background(Color(white: 0.116))
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(.white.opacity(0.045)).frame(width: 1)
                            .frame(width: 7).contentShape(.rect).pointerStyle(.columnResize)
                            .gesture(
                                DragGesture(coordinateSpace: .global).onChanged { event in
                                    if startWidth == nil { startWidth = width }
                                    width = max(262, min(382, (startWidth ?? width) + event.translation.width))
                                }.onEnded { _ in startWidth = nil })
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            detail
        }
        .overlay(alignment: .topLeading) { titleBar }
        .frame(minWidth: 960, minHeight: 600)
        .background(Color(white: 0.096))
        .foregroundStyle(.white.opacity(0.9))
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .onChange(of: state.selected) { old, next in
            if !navigating {
                if state.sessions.contains(where: { $0.id == old }) { back.append(old) }
                forward.removeAll()
            }
            navigating = false
            if state.current.blank { nav.reset() }
            nav.reveal(next, state: state)
        }
        .onChange(of: nav.searching) { _, show in if show { sidebar = true } }
        .background {
            Button("") {
                nav.searching = true
                sidebar = true
            }.keyboardShortcut("k").opacity(0).accessibilityHidden(true)
        }
        .sheet(item: $nav.dialog) { action in SessionForm(state: state, nav: nav, action: action) }
    }

    private var titleBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 1) {
                Spacer().frame(width: 89)
                IconButton(symbol: "sidebar.left", label: sidebar ? "사이드바 숨기기" : "사이드바 보기") {
                    withAnimation(reduced ? nil : .smooth(duration: 0.23)) { sidebar.toggle() }
                }.keyboardShortcut("s", modifiers: [.command, .control])
                Spacer(minLength: 3)
                IconButton(symbol: "chevron.left", label: "뒤로") { travel(true) }
                    .disabled(back.isEmpty).opacity(back.isEmpty ? 0.32 : 0.75).keyboardShortcut("[")
                IconButton(symbol: "chevron.right", label: "앞으로") { travel(false) }
                    .disabled(forward.isEmpty).opacity(forward.isEmpty ? 0.32 : 0.75).keyboardShortcut("]")
            }.padding(.trailing, 9).frame(width: sidebar ? width : 209)
            if let parent = state.current.parentID.flatMap({ state.index.all[$0] }) {
                Button {
                    state.select(parent.id)
                } label: {
                    Label(parent.title, systemImage: "arrow.turn.up.left")
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 135, alignment: .leading)
                }.buttonStyle(.plain).controlHover().foregroundStyle(.secondary).help("상위 세션으로 돌아가기")
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            GlassMenuButton(
                title: "대화 메뉴",
                entries: {
                    threadEntries(state.current, state: state, nav: nav)
                }
            ) {
                MenuLabel(title: state.current.title)
            }.padding(.leading, 10)
                .frame(maxWidth: 320, alignment: .leading).help("대화 메뉴")
            Spacer(minLength: 8)
            if !state.index.archived(state.selected) {
                IconButton(symbol: "arrow.triangle.branch", label: "하위 세션 만들기") { nav.dialog = .child(state.selected) }
            }
            IconButton(symbol: "rectangle.on.rectangle", label: "작은 입력창") { state.onPanel?() }
                .disabled(state.index.archived(state.selected))
        }.font(.system(size: 13)).padding(.trailing, 12).frame(height: 40)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
    }

    private var detail: some View {
        let s = state.current
        let tree = state.index
        let archived = tree.archived(s.id)
        let children = (tree.children[s.id] ?? []).filter { archived || $0.archived != true }
        return VStack(spacing: 0) {
            if s.turns.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    GyeotLogo().fill(.primary).frame(width: 36, height: 36)
                    Text(s.parentID != nil ? s.title : s.mode.placeholder)
                        .font(.system(size: 25, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2)
                    if s.parentID != nil {
                        Text("하위 세션 · 입력한 요청만 전송합니다").font(.callout).foregroundStyle(.secondary)
                    } else if let name = s.project {
                        Label(name, systemImage: "folder").foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 28).frame(maxWidth: .infinity)
                Spacer()
            } else {
                History(state: state).id(s.id).transition(.opacity)
                    .background(alignment: .bottom) {
                        if state.season != .clear {
                            // 대화 글자 뒤로 지나가는 입자만 부드럽게 낮춥니다.
                            let surface = Color(white: 0.096)
                            LinearGradient(
                                colors: [surface.opacity(0.72), surface.opacity(0.55), .clear],
                                startPoint: .top, endPoint: .bottom
                            ).frame(height: 112).allowsHitTesting(false)
                        }
                    }
                    .zIndex(1)
            }
            VStack(spacing: 9) {
                if !children.isEmpty { ChildSessions(state: state, rows: children) }
                if let error = state.status {
                    HStack {
                        Text(error).font(.callout).foregroundStyle(.orange)
                        Spacer()
                        Button("닫기") { state.status = nil }.controlHover(.capsule)
                    }
                }
                if archived {
                    HStack {
                        Label("보관된 대화", systemImage: "archivebox").foregroundStyle(.secondary)
                        Spacer()
                        Button("복원") { if state.archive([s.id], false) { nav.reset() } }.controlHover(.capsule)
                    }.padding(16).background(.white.opacity(0.045), in: .rect(cornerRadius: 18))
                } else if s.active && !state.canStop(s.id), let parent = s.parentID {
                    let activeTurn = s.turns.last
                    let parentTurn = tree.all[parent]?.turns.last
                    let rawModel = activeTurn?.model.isEmpty == false ? (activeTurn?.model ?? "") : (parentTurn?.model ?? "")
                    let modelLabel = rawModel.isEmpty ? s.provider.rawValue : state.displayModel(rawModel, provider: s.provider)
                    let effortRaw = (activeTurn?.effort?.isEmpty == false ? activeTurn?.effort : parentTurn?.effort) ?? ""
                    let effortText = effortRaw.isEmpty ? "" : effortRaw.effortName
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("상위 세션에서 실행 중인 하위 작업자입니다").foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        HStack(spacing: 5) {
                            ProviderLogo(provider: s.provider, size: 14)
                            Text(modelLabel).lineLimit(1).truncationMode(.middle)
                            if !effortText.isEmpty {
                                Text(effortText).foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(.white.opacity(0.06), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
                        .help("하위 작업자가 사용 중인 모델과 추론 수준")
                        Button("상위 세션으로") { state.select(parent) }.controlHover(.capsule)
                    }.padding(.horizontal, 16).padding(.vertical, 12).background(.white.opacity(0.045), in: .rect(cornerRadius: 18))
                } else {
                    SessionComposer(state: state).zIndex(-1)
                }
            }.frame(maxWidth: 830).padding(.horizontal, 26).padding(.bottom, 24).padding(.top, 9)
        }.padding(.top, 44).frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: s.id)
    }
}

struct SessionComposer: View {
    @ObservedObject var state: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 10) {
            Editor(state: state, panel: false).frame(height: 56)
            HStack(spacing: 5) {
                GlassMenuButton(
                    title: "대화 모드", width: 230, above: true,
                    entries: {
                        Mode.allCases.map { mode in
                            let detail =
                                switch mode {
                                case .chat: "자유롭게 묻고 답하기"
                                case .tasks: "할 일과 작업 순서 정리"
                                case .plan: "기획서와 실행 계획 작성"
                                }
                            return MenuEntry(
                                mode.rawValue, mode.icon, detail: detail, checked: state.current.mode == mode
                            ) {
                                state.changeMode(mode)
                            }
                        }
                    }
                ) { MenuLabel(title: state.current.mode.rawValue, symbol: state.current.mode.icon) }
                .fixedSize().disabled(state.current.active)
                AccessButton(state: state, provider: state.current.provider).disabled(state.current.active)
                WeatherButton(state: state)
                Spacer(minLength: 4)
                if !state.current.active { ToolButton(state: state) }
                ModelControl(state: state).padding(.trailing, 4)
                Button {
                    if state.current.active { state.stop() } else { state.send() }
                } label: {
                    Image(systemName: state.current.active ? "stop.fill" : "arrow.up")
                        .font(.system(size: 16, weight: .semibold)).frame(width: 32, height: 32)
                        .foregroundStyle(Color(white: 0.16)).background(.white, in: .circle)
                }.buttonStyle(.plain).controlHover(.circle).accessibilityLabel(state.current.active ? "중지" : "보내기")
                    .opacity(disabled ? 0.35 : 1).disabled(disabled)
            }
        }.padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 12)
            .background {
                if state.season != .clear {
                    let layout = WeatherLayout.session
                    Atmosphere(kind: state.season, power: state.power, visible: true, layout: layout)
                        .padding(.horizontal, -layout.side).padding(.top, -112).padding(.bottom, -layout.bottom)
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .transition(reduced ? .identity : .opacity.animation(.easeOut(duration: 0.13)))
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 23).fill(Color(white: 0.15))
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
            }
            .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.075)).allowsHitTesting(false) }
    }
    private var disabled: Bool {
        !state.current.active && state.current.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct ChildSessions: View {
    @ObservedObject var state: Workspace
    let rows: [Conversation]
    @State private var headerHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduced ? nil : .smooth(duration: 0.22)) { state.showChildren.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.branch")
                    Text("하위 세션").fontWeight(.medium)
                    Text("\(rows.filter { $0.turns.last?.stage == .done }.count)/\(rows.count) 완료").foregroundStyle(
                        .secondary)
                    Spacer()
                    let active = rows.filter(\.active).count
                    if active > 0 { Text("\(active)개 진행 중").foregroundStyle(.blue) }
                    Image(systemName: "chevron.right").font(.caption).rotationEffect(
                        .degrees(state.showChildren ? 90 : 0))
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(
                    .white.opacity(headerHovered ? 0.065 : 0),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain).actionPointer()
            .onHover { headerHovered = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: headerHovered)
            .padding(.horizontal, 5).padding(.top, 5).padding(.bottom, state.showChildren ? 4 : 5)
            if state.showChildren {
                Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 12)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(rows) { child in
                            ChildSessionRow(state: state, child: child)
                        }
                    }.padding(.horizontal, 5).padding(.vertical, 5)
                }.frame(height: min(CGFloat(rows.count) * 54 + 10, 172))
            }
        }.font(.system(size: 13)).background(.white.opacity(0.038), in: .rect(cornerRadius: 16))
            .background(Color(white: 0.096).opacity(0.86), in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.06)).allowsHitTesting(false) }
    }
}

private struct ChildSessionRow: View {
    @ObservedObject var state: Workspace
    let child: Conversation
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var showsActionButton: Bool {
        (child.active && state.canStop(child.id))
            || (!child.active && child.turns.last?.stage == .done && !state.index.archived(state.selected))
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                state.select(child.id)
            } label: {
                HStack(spacing: 10) {
                    SessionStatus(session: child)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(child.title).fontWeight(.medium).lineLimit(1)
                        Text(
                            child.active
                                ? (child.turns.last?.currentActivity ?? child.statusText)
                                : (child.turns.last?.summary ?? child.draft)
                        ).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(child.statusText).foregroundStyle(.secondary).font(.caption)
                    if !showsActionButton {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
                .contentShape(.rect)
            }.buttonStyle(.plain).actionPointer()
            if child.active && state.canStop(child.id) {
                IconButton(symbol: "stop.circle", label: "작업 중지") { state.stop(child.id) }
            } else if !child.active && child.turns.last?.stage == .done && !state.index.archived(state.selected) {
                IconButton(symbol: "arrow.up.left", label: "결과를 상위 세션 입력창에 넣기") {
                    state.insertResult(child)
                }
                .disabled(state.current.active)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 52)
        .background(
            .white.opacity(hovered ? 0.075 : 0),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .contentShape(.rect)
        .onHover { hovered = $0 }
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

struct History: View {
    @ObservedObject var state: Workspace
    var measure: ((CGFloat) -> Void)? = nil
    private var mini: Bool { measure != nil }
    @State private var follow = true
    @State private var scrolling = false
    @State private var inspecting: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var rows: some View {
        ForEach(state.current.turns) { turn in
            Answer(
                state: state, turn: turn, mini: mini,
                expanded: Binding(
                    get: { inspecting.contains(turn.id) },
                    set: { open in
                        if open { inspecting.insert(turn.id) } else { inspecting.remove(turn.id) }
                    }
                )
            ).id(turn.id)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if mini {
                    // 짧은 대화는 실제 높이를 측정합니다. 긴 대화는 화면에 보이는 행만 그립니다.
                    VStack(spacing: 0) {
                        if state.current.turns.count <= 3 {
                            VStack(alignment: .leading, spacing: 22) { rows }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 22) { rows }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 26).padding(.vertical, 15)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        min(QuickPanelLayout.maxTranscript, ceil(geometry.size.height))
                    } action: { height in
                        measure?(height)
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 32) { rows }
                        .padding(.horizontal, 30).padding(.vertical, 24).frame(maxWidth: 850)
                    Color.clear.frame(height: 1).id("end")
                }
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .idle && scrolling {
                    let geometry = context.geometry
                    follow = geometry.contentSize.height - geometry.visibleRect.maxY < 48
                }
                scrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentSize.height
            } action: { before, after in
                guard follow, !scrolling, state.current.active else { return }
                withAnimation(reduced || abs(after - before) < 10 ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
            .onChange(of: state.last?.id, initial: true) { _, _ in
                follow = true
                if let last = state.last {
                    DispatchQueue.main.async {
                        if last.stage.active {
                            proxy.scrollTo("end", anchor: .bottom)
                        } else {
                            proxy.scrollTo(last.id, anchor: .top)
                        }
                    }
                }
            }
            .onChange(of: state.current.active) { _, active in
                guard !active, follow, !scrolling else { return }
                DispatchQueue.main.async {
                    withAnimation(reduced ? nil : .easeOut(duration: 0.22)) {
                        if mini, let id = state.last?.id {
                            proxy.scrollTo(id, anchor: .top)
                        } else {
                            proxy.scrollTo("end", anchor: .bottom)
                        }
                    }
                }
            }
        }
    }
}
struct Answer: View {
    @ObservedObject var state: Workspace
    let turn: Exchange
    var mini = false
    @Binding var expanded: Bool
    private var archived: Bool { state.index.archived(state.selected) }
    @State private var editing = false
    @State private var revise = false
    @State private var request = ""
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let showResult =
            turn.steps == nil && !turn.live && !turn.reply.isEmpty && !(turn.stage.active && turn.mode == .tasks)
        let report = showResult ? ReportContent(turn.reply) : nil
        VStack(alignment: .leading, spacing: mini ? 8 : 13) {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 8) {
                    if let photo = turn.photoPreview { PhotoPreview(data: photo, size: 106) }
                    Text(turn.question).font(.system(size: 15)).textSelection(.enabled).lineSpacing(4).padding(
                        .horizontal, 16
                    ).padding(.vertical, 11)
                        .background(Color.primary.opacity(mini ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 19))
                }
            }
            if turn.live {
                LiveProgress(turn: turn).transition(.opacity)
            } else {
                TurnProgress(turn: turn, expanded: $expanded).transition(.opacity)
            }
            if let items = turn.steps {
                HStack {
                    Text(turn.confirmed ? "확정한 목록" : "태스크 초안").font(.title3.bold())
                    Spacer()
                    Text("\(items.filter{$0.done==true}.count) / \(items.count)").monospacedDigit()
                    if !archived, turn.confirmed,
                        !state.current.taskChildren(for: turn, existing: state.sessions).isEmpty
                    {
                        Button("하위 세션 만들기") { state.split(turn) }.controlHover(.capsule)
                            .help("미완료 항목을 각각 하위 세션 초안으로 만듭니다. 자동으로 전송하지 않습니다.")
                    }
                    if !archived { Button("편집") { editing = true }.controlHover(.capsule) }
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { n, item in
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(
                            isOn: Binding(
                                get: { item.done == true },
                                set: { done in
                                    var updated = items
                                    updated[n].done = done
                                    state.saveSteps(updated, turnID: turn.id, confirm: turn.confirmed)
                                })
                        ) { Text(item.key + "  " + item.title).font(.headline).strikethrough(item.done == true) }
                        .controlHover()
                        .disabled(archived)
                        if turn.confirmed {
                            if let child = state.sessions.first(where: {
                                $0.parentID == state.selected && $0.sourceID == turn.id && $0.stepKey == item.key
                            }) {
                                Button {
                                    state.select(child.id)
                                } label: {
                                    HStack {
                                        SessionStatus(session: child)
                                        Text("하위 세션 열기 · " + child.statusText)
                                    }
                                }.buttonStyle(.plain).controlHover().foregroundStyle(.secondary)
                            } else if !archived && item.done != true {
                                Button("하위 세션에서 열기") { state.split(turn, step: item.key) }.controlHover(.capsule)
                                    .controlSize(.small)
                            }
                        }
                        Text(item.output).textSelection(.enabled)
                        Label(item.criteria, systemImage: "checkmark.seal").foregroundStyle(.secondary).font(.callout)
                            .textSelection(.enabled)
                        if !item.requires.isEmpty {
                            Label(
                                "선행 작업  " + item.requires.joined(separator: ", "), systemImage: "arrow.turn.down.right"
                            ).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(
                        .quaternary.opacity(0.44), in: RoundedRectangle(cornerRadius: 13))
                }
                if !archived && !turn.confirmed {
                    Button("목록 확정") { state.saveSteps(items, turnID: turn.id, confirm: true) }.buttonStyle(
                        .glassProminent
                    ).controlHover(.capsule)
                }
            } else if let report {
                if turn.mode == .tasks && turn.stage == .done {
                    Text("목록으로 변환할 수 없어 원문을 표시합니다.").font(.caption).foregroundStyle(.secondary)
                }
                if !report.lines.isEmpty { ReportBody(report: report).transition(.opacity) }
            }
            if let err = turn.error { Label(err, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) }
            if !turn.stage.active, let changes = turn.changes, !changes.files.isEmpty {
                ChangesCard(state: state, turn: turn, changes: changes)
            }
            if let report, !report.links.isEmpty {
                ReportFooter(links: report.links)
            }
            if turn.stage == .done {
                HStack(spacing: 2) {
                    IconButton(symbol: copied ? "checkmark" : "doc.on.doc", label: copied ? "복사됨" : "답변 복사") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(turn.markdown, forType: .string)
                    }
                    .task(id: copied) {
                        if copied {
                            try? await Task.sleep(for: .seconds(1.8))
                            copied = false
                        }
                    }
                    if mini {
                        GlassMenuButton(
                            title: "답변 더 보기", above: true,
                            entries: {
                                var items = [MenuEntry("Markdown 저장", "square.and.arrow.down") { state.export(turn) }]
                                if !archived && turn.mode != .tasks {
                                    items.append(
                                        MenuEntry("태스크로 나누기", "checklist", disabled: state.current.active) {
                                            state.send("선택한 원본을 태스크로 나눠 주세요.", mode: .tasks, parent: turn.id)
                                        })
                                }
                                return items
                            }
                        ) {
                            Image(systemName: "ellipsis").font(.system(size: 15)).frame(width: 30, height: 30)
                        }
                    } else {
                        ContinueButton(state: state, turn: turn)
                        IconButton(symbol: "square.and.arrow.down", label: "Markdown 저장") { state.export(turn) }
                        if !archived && turn.mode != .tasks {
                            Button {
                                state.send("선택한 원본을 태스크로 나눠 주세요.", mode: .tasks, parent: turn.id)
                            } label: {
                                Label("태스크로 나누기", systemImage: "checklist").padding(.horizontal, 7).frame(height: 29)
                            }.buttonStyle(.plain).controlHover().disabled(state.current.active)
                        }
                        if !archived && turn.mode == .plan {
                            Button("이 부분 다시 쓰기") { revise.toggle() }.buttonStyle(.plain).controlHover().disabled(
                                state.current.active)
                        }
                    }
                }.font(.system(size: 12)).foregroundStyle(.secondary)
                if !archived && revise {
                    HStack {
                        TextField("바꿀 부분과 수정 방향", text: $request)
                        Button("수정본 만들기") {
                            state.send("원본의 다음 부분을 고쳐 보고서 전체를 다시 작성해 주세요. " + request, mode: .plan, parent: turn.id)
                            revise = false
                            request = ""
                        }.controlHover(.capsule).disabled(state.current.active || request.isEmpty)
                    }
                }
            }
        }
        .animation(reduced || mini ? nil : .smooth(duration: 0.24), value: turn.live)
        .sheet(isPresented: $editing) { ChecklistEditor(state: state, turn: turn, items: turn.steps ?? []) }
    }
}
struct ReportBody: View {
    let report: ReportContent

    init(report: ReportContent) { self.report = report }
    init(source: String) { report = ReportContent(source, collectLinks: false) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(report.lines.indices, id: \.self) { index in
                let line = report.lines[index]
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if line.bullet { Text("•").font(.system(size: 13)).padding(.leading, 5) }
                    ReportLine(text: line.text, heading: line.heading)
                }.padding(.top, line.paragraph ? 9 : 0)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct ChecklistEditor: View {
    @ObservedObject var state: Workspace
    let turn: Exchange
    @State var items: [Step]
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("태스크 편집").font(.title2.bold())
                Spacer()
                Button("작업 추가", systemImage: "plus") {
                    let n = Set(items.map(\.key) + items.flatMap(\.requires))
                    let k = (1...).first { !n.contains("T" + String($0)) }!
                    items.append(Step(key: "T\(k)"))
                }.controlHover(.capsule)
            }
            ScrollView {
                ForEach($items) { $item in
                    VStack(alignment: .leading, spacing: 7) {
                        let i = items.firstIndex { $0.key == item.key } ?? 0
                        HStack {
                            Text(item.key).bold()
                            TextField("작업명", text: $item.title)
                            Button {
                                items.swapAt(i, i - 1)
                            } label: {
                                Image(systemName: "arrow.up")
                            }.controlHover(.capsule).disabled(i == 0).help("위로")
                            Button {
                                items.swapAt(i, i + 1)
                            } label: {
                                Image(systemName: "arrow.down")
                            }.controlHover(.capsule).disabled(i >= items.count - 1).help("아래로")
                            Button {
                                items.remove(at: i)
                            } label: {
                                Image(systemName: "minus.circle")
                            }.controlHover(.capsule).help("목록에서 제외")
                        }
                        TextField("방법과 산출물", text: $item.output, axis: .vertical)
                        TextField("검증 가능한 완료 기준", text: $item.criteria, axis: .vertical)
                        TextField(
                            "선행 작업 번호 (T1, T2)",
                            text: Binding(
                                get: { item.requires.joined(separator: ",") },
                                set: { v in
                                    item.requires =
                                        v.isEmpty
                                        ? []
                                        : v.uppercased().components(separatedBy: ",").map {
                                            $0.trimmingCharacters(in: .whitespaces)
                                        }
                                }))
                    }.padding(12).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 13))
                }
            }.textFieldStyle(.roundedBorder)
            HStack {
                let problem = Step.validate(items)
                if let problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("취소") { dismiss() }.controlHover(.capsule).keyboardShortcut(.cancelAction)
                Button("초안 저장") {
                    state.saveSteps(items, turnID: turn.id, confirm: false)
                    dismiss()
                }.controlHover(.capsule).keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }.padding(22).frame(width: 590, height: 555)
    }
}
