import AppKit
import GyeotCore
import SwiftUI

private struct ToolSelector: View {
    let labels: [String]
    let current: String
    let select: (Int) -> Void
    @Namespace private var track
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                Button {
                    select(index)
                } label: {
                    Text(label).font(.system(size: 12, weight: current == label ? .semibold : .medium))
                        .foregroundStyle(current == label ? .primary : .secondary)
                        .lineLimit(1).minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background {
                            if label == current {
                                Capsule().fill(.primary.opacity(0.08)).glassEffect(.regular, in: .capsule)
                                    .matchedGeometryEffect(id: "selection", in: track)
                            }
                        }.contentShape(.capsule)
                }.buttonStyle(.plain).controlHover(.capsule).accessibilityAddTraits(label == current ? .isSelected : [])
            }
        }.padding(3).background(.primary.opacity(0.055), in: .capsule)
            .animation(reduce ? nil : .smooth(duration: 0.23), value: current)
    }
}

struct ToolButton: View {
    @ObservedObject var state: Workspace
    @State private var expanded = false
    var body: some View {
        let p = state.current.provider
        let access = state.toolSettings[p].access
        IconButton(symbol: access == .text ? "puzzlepiece" : "puzzlepiece.extension", label: "연결과 도구") {
            expanded.toggle()
        }.overlay(alignment: .bottomTrailing) {
            if access != .text {
                Circle().fill(.primary.opacity(0.65)).frame(width: 4, height: 4).padding(4).allowsHitTesting(false)
            }
        }.popover(isPresented: $expanded) {
            ToolQuickView(state: state, p: p, shown: $expanded)
        }
    }
}

private struct ToolQuickView: View {
    @ObservedObject var state: Workspace
    let p: Provider
    @Binding var shown: Bool
    private func action(_ block: @escaping () -> Void) {
        shown = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: block)
    }
    var body: some View {
        let profile = state.toolSettings[p]
        let folder = state.workingFolder(state.current)
        let rows: [Integration] = state.integrationLists[p]?.items ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ProviderLogo(provider: p)
                Text(p.rawValue).font(.headline)
                Spacer()
                if state.checkingTools.contains(p) { ProgressView().controlSize(.mini) }
                Button {
                    action { state.openTools(p) }
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 25, height: 25)
                }
                .buttonStyle(.plain).controlHover().help("연결과 도구 설정")
            }
            AccessSettings(state: state, provider: p)
            Text(profile.access.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            if profile.access != .text {
                Divider()
                Button {
                    action { state.attachFolder() }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "folder")
                        Text(folder?.lastPathComponent ?? "작업 폴더 연결").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.contentShape(.rect)
                }.buttonStyle(.plain).controlHover().help(folder?.path ?? "현재 대화의 프로젝트 폴더 선택")
                if let issue = state.toolIssues[p] { Text(issue).font(.caption).foregroundStyle(.orange).lineLimit(2) }
                ForEach(
                    IntegrationKind.allCases.filter { kind in kind == .mcp || rows.contains(where: { $0.kind == kind })
                    }, id: \.self
                ) { kind in
                    let matches = rows.filter { $0.kind == kind }
                    Button {
                        action {
                            state.toolGroup = kind
                            state.openTools(p)
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: kind.symbol).frame(width: 15)
                            Text(kind.rawValue)
                            Spacer()
                            if !matches.isEmpty {
                                Text(
                                    "\(matches.filter{$0.enabled && !profile.muted.contains($0.id)}.count) / \(matches.count)"
                                ).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.contentShape(.rect)
                    }.buttonStyle(.plain).controlHover()
                }
                Button {
                    action { state.openTools(p, shared: true) }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "person.2.crop.square.stack").frame(width: 15)
                        Text("공용 연결")
                        Spacer()
                        Text(String(state.runTools(state.current).shared.count)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.contentShape(.rect)
                }.buttonStyle(.plain).controlHover()
            }
            Divider()
            HStack {
                if p != .grok {
                    Button("원래 앱 열기", systemImage: "arrow.up.right.square") { action { state.openApplication(p) } }
                        .controlHover(.capsule)
                }
                Spacer()
                Button("CLI 열기", systemImage: "terminal") { action { state.openTerminal(p) } }.controlHover(.capsule)
            }.controlSize(.small).buttonStyle(.glass)
        }.padding(17).frame(width: 327)
            .onAppear { if profile.access != .text { state.loadTools(p) } }
            .onChange(of: profile.access) { _, new in if new != .text { state.loadTools(p) } }
    }
}

extension ToolAccess {
    var explanation: String {
        switch self {
        case .confirm: "작업 시작과 추가 권한이 필요할 때 확인합니다."
        case .automatic: "도구가 권한을 검토하고 판단이 필요한 요청만 묻습니다."
        case .full: "모든 파일·인터넷·연결 도구를 묻지 않고 사용합니다."
        case .text: "도구와 프로젝트 파일을 사용하지 않고 대화 내용만 전달합니다."
        }
    }
}

struct ToolLibrary: View {
    @ObservedObject var state: Workspace
    @State private var query = ""
    private var p: Provider { state.toolProvider }
    private var rows: [Integration] { state.integrationLists[p]?.items ?? [] }
    private var group: IntegrationKind { state.toolGroup }
    private var kinds: [IntegrationKind] {
        IntegrationKind.allCases.filter { kind in
            switch kind {
            case .app: return p == .codex || p == .claude
            case .agent: return p == .claude
            case .plugin: return p != .cursor
            default: return true
            }
        }
    }
    private func check() {
        if !kinds.contains(group) { state.toolGroup = .mcp }
        if !state.showShared && state.toolSettings[p].access != .text { state.loadTools(p) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("연결과 도구").font(.system(size: 22, weight: .bold))
                Spacer()
                if state.checkingTools.contains(p) { ProgressView().controlSize(.small) }
                if !state.showShared {
                    Button("새로고침", systemImage: "arrow.clockwise") { state.loadTools(p, force: true) }.controlHover(
                        .capsule
                    )
                    .disabled(
                        state.checkingTools.contains(p) || state.disabled.contains(p)
                            || state.toolSettings[p].access == .text
                    )
                    .buttonStyle(.glass).controlSize(.small)
                }
            }
            ToolSelector(
                labels: Provider.allCases.map(\.rawValue) + ["공용 연결"], current: state.showShared ? "공용 연결" : p.rawValue
            ) { i in
                query = ""
                state.showShared = i == Provider.allCases.count
                if !state.showShared { state.toolProvider = Provider.allCases[i] }
                check()
            }
            if state.showShared {
                SharedLibrary(state: state)
            } else if state.disabled.contains(p) {
                ContentUnavailableView(
                    "제공자 연결이 꺼져 있습니다", systemImage: "power", description: Text("제공자 탭에서 다시 연결해 주세요."))
            } else {
                profile
            }
        }.padding(21).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear { check() }
            .onChange(of: state.toolProvider) { _, _ in check() }
            .onChange(of: state.showShared) { _, _ in check() }
            .onChange(of: state.current.project) { _, _ in check() }
    }
    @ViewBuilder var profile: some View {
        let access = state.toolSettings[p].access
        HStack {
            Text("작업 권한").font(.headline)
            Spacer()
            AccessSettings(state: state, provider: p)
                .onChange(of: access) { _, _ in check() }
        }
        Text(access.explanation).font(.callout).foregroundStyle(.secondary)
        if access == .text {
            ContentUnavailableView(
                "텍스트만 사용 중", systemImage: "text.bubble", description: Text("연결을 사용하려면 위에서 작업 권한을 변경하세요."))
        } else {
            HStack {
                Image(systemName: "folder")
                Text(state.workingFolder(state.current)?.path ?? "프로젝트 미선택 · 임시 폴더").lineLimit(1).truncationMode(
                    .middle)
                Spacer()
                Button("폴더 선택…") { state.attachFolder() }.controlHover(.capsule).controlSize(.small).disabled(
                    state.current.active)
            }.font(.callout)
            ToolSelector(labels: kinds.map(\.rawValue), current: group.rawValue) { index in
                state.toolGroup = kinds[index]
                query = ""
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(group.rawValue + " 검색", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).controlHover()
                }
                Text("\(filtered.count)").foregroundStyle(.secondary).monospacedDigit()
            }.padding(.horizontal, 11).frame(height: 31).background(
                .quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            if let issue = state.toolIssues[p] { Text(issue).foregroundStyle(.orange).font(.caption).lineLimit(2) }
            if filtered.isEmpty {
                ContentUnavailableView(
                    state.checkingTools.contains(p) ? "연결 확인 중" : (query.isEmpty ? "표시할 항목이 없습니다" : "검색 결과 없음"),
                    systemImage: group.symbol)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { item in IntegrationRow(state: state, p: p, item: item) }
                    }
                }.id(p.rawValue + group.rawValue)
            }
        }
        Divider()
        HStack(spacing: 8) {
            Text("원래 앱과 CLI는 별도 세션으로 열립니다.").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if p == .agy { Button("IDE") { state.openApplication(p, ide: true) }.controlHover(.capsule) }
            if p != .grok {
                Button("원래 앱", systemImage: "arrow.up.right.square") { state.openApplication(p) }.controlHover(.capsule)
            }
            Button("CLI", systemImage: "terminal") { state.openTerminal(p) }.controlHover(.capsule)
        }.controlSize(.small).buttonStyle(.glass)
    }

    private var filtered: [Integration] {
        rows.filter { $0.kind == group && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }
}

private struct IntegrationRow: View {
    @ObservedObject var state: Workspace
    let p: Provider
    let item: Integration
    @State private var hovered = false
    private var shared: Bool { state.toolSettings.shared.contains { $0.fromCodex && $0.sourceID == item.id } }
    private var muted: Bool { state.toolSettings[p].muted.contains(item.id) }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbol).foregroundStyle(.secondary).frame(width: 21)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(muted ? "패널에서 끔" : item.status)
                    if let count = item.count, count > 0 { Text("·  도구 \(count)개") }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.help(item.name)
            Spacer()
            if p == .codex && item.shareable {
                Button(shared ? "공용 설정" : "공용에 추가") {
                    if !shared, let link = SharedConnection(source: item) { state.toolSettings.shared.append(link) }
                    state.showShared = true
                }.controlHover(.capsule).controlSize(.small).disabled(muted)
            }
            if item.kind == .skill || item.kind == .agent {
                Button("입력창에 넣기") { state.chooseSkill(item, provider: p) }.controlHover(.capsule).controlSize(.small)
                    .disabled(state.current.active || !item.enabled)
            } else if item.canMute(p) {
                Toggle(
                    item.name,
                    isOn: Binding(
                        get: { !muted && item.enabled },
                        set: { on in
                            if on {
                                state.toolSettings[p].muted.remove(item.id)
                            } else {
                                state.toolSettings[p].muted.insert(item.id)
                            }
                        })
                ).labelsHidden().toggleStyle(.switch).controlSize(.small).controlHover()
                    .disabled(!item.enabled).help("패널에서 다음 요청부터 적용")
            } else if ((p == .agy || p == .grok) && (item.kind == .mcp || item.kind == .plugin))
                || (p == .claude && item.kind == .plugin) || (p == .cursor && item.kind == .mcp)
            {
                Button(item.enabled ? "원본에서 끄기" : "원본에서 켜기") { state.originalSwitch(item, p) }.controlHover(.capsule)
                    .controlSize(.small).disabled(state.checkingTools.contains(p))
            }
        }.padding(.horizontal, 11).frame(height: 45).background(
            .primary.opacity(hovered ? 0.07 : 0.025), in: .rect(cornerRadius: 11)
        )
        .onHover { hovered = $0 }.animation(.easeOut(duration: 0.15), value: hovered)
    }
}

private struct SharedLibrary: View {
    @ObservedObject var state: Workspace
    @State private var editing = false
    @State private var title = ""
    @State private var address = ""
    private var link: SharedConnection? { SharedConnection(title: title, address: address) }
    var body: some View {
        HStack {
            Text("제공자 간 연결").font(.headline)
            Spacer()
            Button("MCP 주소 추가", systemImage: "plus") { editing.toggle() }.controlSize(.small).buttonStyle(.glass)
                .controlHover(.capsule)
        }
        Text("Codex의 연결 앱이나 MCP에서 ‘공용에 추가’를 누른 뒤 사용할 AI를 선택하세요. Codex 토큰은 복사하지 않습니다. 전체 액세스에서는 연결한 AI로 결과가 바로 전달됩니다.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if editing {
            VStack(alignment: .leading, spacing: 8) {
                TextField("연결 이름", text: $title)
                TextField("https://example.com/mcp", text: $address)
                Text("인증 정보가 없는 Streamable HTTP 주소만 입력하세요. OAuth는 원래 제공자에서 연결하세요.").font(.caption).foregroundStyle(
                    .secondary)
                HStack {
                    Spacer()
                    Button("취소") { clear() }.controlHover(.capsule)
                    Button("추가") {
                        if let link {
                            state.toolSettings.shared.append(link)
                            clear()
                        }
                    }.controlHover(.capsule)
                        .disabled(link == nil || state.toolSettings.shared.contains(where: { $0.url == address }))
                }
            }.padding(13).background(.quaternary.opacity(0.38), in: .rect(cornerRadius: 13))
        }
        if state.toolSettings.shared.isEmpty {
            ContentUnavailableView(
                "공용 연결 없음", systemImage: "square.stack.3d.up", description: Text("개별 제공자에 연결된 도구는 그대로 사용할 수 있습니다."))
        } else {
            ScrollView {
                VStack(spacing: 9) {
                    ForEach(state.toolSettings.shared) { entry in
                        VStack(alignment: .leading, spacing: 11) {
                            HStack(spacing: 9) {
                                Image(systemName: entry.fromCodex ? "arrow.triangle.branch" : "network")
                                Text(entry.title).font(.headline).lineLimit(1)
                                Text(
                                    entry.fromCodex
                                        ? "Codex 계정" : (entry.url.flatMap { URL(string: $0)?.host } ?? "HTTP")
                                )
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Button("공용에서 제거") { state.toolSettings.shared.removeAll { $0.id == entry.id } }
                                    .controlHover(.capsule)
                                    .controlSize(.small)
                            }
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)], spacing: 10
                            ) {
                                ForEach(Provider.allCases.filter { !entry.fromCodex || $0 != .codex }) { p in
                                    Toggle(
                                        p.rawValue,
                                        isOn: Binding(
                                            get: { entry.targets.contains(p) },
                                            set: { on in
                                                guard
                                                    let i = state.toolSettings.shared.firstIndex(where: {
                                                        $0.id == entry.id
                                                    })
                                                else { return }
                                                if on {
                                                    state.toolSettings.shared[i].targets.insert(p)
                                                } else {
                                                    state.toolSettings.shared[i].targets.remove(p)
                                                }
                                            })
                                    ).toggleStyle(.switch).controlSize(.small).controlHover()
                                }
                            }
                            if entry.targets.isEmpty {
                                Text("사용할 AI를 켜면 다음 요청부터 연결합니다.").font(.caption).foregroundStyle(.secondary)
                            } else if entry.targets.contains(where: { p in
                                state.disabled.contains(p)
                                    || !state.toolSettings.active(p, codexAvailable: !state.disabled.contains(.codex))
                                        .contains(entry)
                            }) {
                                Text("연결 해제, 도구 끄기 또는 텍스트 전용 설정으로 일부 연결이 일시 중지됐습니다.").font(.caption).foregroundStyle(
                                    .orange)
                            }
                        }.padding(15).background(.quaternary.opacity(0.38), in: .rect(cornerRadius: 15))
                    }
                }
            }
        }
        Text("공용에서 제거해도 원래 연결은 유지됩니다. 주소로 추가한 서버는 각 CLI가 직접 연결합니다.").font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func clear() {
        editing = false
        title = ""
        address = ""
    }
}

struct AccessButton: View {
    @ObservedObject var state: Workspace
    let provider: Provider
    var compact = false

    var body: some View {
        let selected = state.toolSettings[provider].access
        GlassMenuButton(
            title: "작업 권한 · " + selected.title, width: 372, above: true,
            entries: {
                ToolAccess.levels.map { level in
                    var detail = level.explanation
                    if level == .automatic, provider.usesACP { detail = "조회와 검색은 허용하고 그 밖의 요청은 직접 확인합니다." }
                    return MenuEntry(level.title, level.symbol, detail: detail, checked: level == selected) {
                        state.changeToolAccess(level, provider: provider)
                    }
                }
            }
        ) {
            if compact {
                Image(systemName: selected.symbol).frame(width: 27, height: 29)
            } else {
                ViewThatFits(in: .horizontal) {
                    MenuLabel(title: selected.title, symbol: selected.symbol).fixedSize()
                    Image(systemName: selected.symbol).frame(width: 27, height: 29)
                }
            }
        }.foregroundStyle(selected == .full ? Color(red: 0.92, green: 0.75, blue: 0.67) : .secondary)
    }
}

private struct AccessSettings: View {
    @ObservedObject var state: Workspace
    let provider: Provider
    var body: some View {
        HStack {
            AccessButton(state: state, provider: provider).fixedSize()
            Spacer()
            Toggle(
                "텍스트만",
                isOn: Binding(
                    get: { state.toolSettings[provider].access == .text },
                    set: { state.changeToolAccess($0 ? .text : .confirm, provider: provider) }
                )
            ).toggleStyle(.switch).controlSize(.small).controlHover()
        }.fixedSize(horizontal: false, vertical: true)
    }
}
