import GyeotCore
import SwiftUI

enum LibraryPage: String {
    case chats = "대화"
    case activity = "활동 보기"
    case archive = "보관함"
}
enum LibrarySort: String, CaseIterable {
    case updated = "최근 업데이트순"
    case created = "생성순"
    case name = "이름순"
}
enum LibraryFilter: String, CaseIterable {
    case all = "전체"
    case running = "진행 중"
    case unread = "읽지 않음"
    case drafts = "초안"
    case attention = "확인 필요"
}

@MainActor final class SessionNavigation: ObservableObject {
    @Published var dialog: SessionDialog?
    @Published var page = LibraryPage.chats
    @Published var query = ""
    @Published var searching = false
    @Published var organizing = false
    @Published var checked = Set<UUID>()
    @Published var sort = LibrarySort.updated
    @Published var filter = LibraryFilter.all
    @Published var showAll = Set<String>()

    func reset(_ next: LibraryPage = .chats) {
        page = next
        filter = .all
        query = ""
        searching = false
        endSelection()
    }
    func endSelection() {
        organizing = false
        checked.removeAll()
    }

    func reveal(_ id: UUID, state: Workspace) {
        let tree = state.index
        let lineage = tree.lineage(id)
        for item in lineage.dropFirst() { state.folded.remove(item.id.uuidString) }
        if let root = lineage.last {
            if lineage.contains(where: { $0.pinnedAt != nil }) { state.folded.remove("pins") }
            if let group = root.project {
                state.revealGroup(group)
            } else {
                state.folded.remove("recent")
            }
        }
        if page == .archive && !tree.archived(id) { reset() }
    }
}

struct SessionSidebar: View {
    @ObservedObject var state: Workspace
    @ObservedObject var nav: SessionNavigation
    @FocusState private var focus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var tree: SessionIndex { state.index }
    private var searchText: String { nav.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func ordered(_ list: [Conversation]) -> [Conversation] {
        list.sorted { a, b in
            switch nav.sort {
            case .updated: a.changed > b.changed
            case .created: (a.turns.first?.started ?? a.changed) > (b.turns.first?.started ?? b.changed)
            case .name: a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
    }
    private func filtered(_ list: [Conversation]) -> [Conversation] {
        list.filter { s in
            switch nav.filter {
            case .running: s.active
            case .unread: s.unread == true
            case .drafts: !s.draft.isEmpty
            case .attention: [.failed, .uncertain, .stopped].contains(s.turns.last?.stage)
            case .all: true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                GlassMenuButton(
                    title: "대화 목록 선택", width: 184,
                    entries: {
                        [
                            MenuEntry("모든 대화", "bubble.left.and.bubble.right", checked: nav.page == .chats) {
                                nav.reset()
                            },
                            MenuEntry("활동 보기", "waveform.path.ecg", checked: nav.page == .activity) {
                                nav.reset(.activity)
                            },
                            MenuEntry("보관함", "archivebox", checked: nav.page == .archive) { nav.reset(.archive) },
                        ]
                    }
                ) {
                    HStack(spacing: 6) {
                        Text(nav.page == .chats ? "세션" : nav.page.rawValue).font(.system(size: 20, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                    }.padding(.horizontal, 5).frame(height: 31)
                }.padding(.leading, -5)
                Spacer()
                IconButton(symbol: "line.3.horizontal.decrease", label: "활동 보기") {
                    nav.reset(nav.page == .activity ? .chats : .activity)
                }.background(.white.opacity(nav.page == .activity ? 0.1 : 0), in: .circle)
                IconButton(symbol: "magnifyingglass", label: "검색  ⌘K") {
                    nav.searching.toggle()
                    if !nav.searching { nav.query = "" }
                }.keyboardShortcut("f")
            }.padding(.leading, 20).padding(.trailing, 12).frame(height: 49)
            if nav.searching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("제목, 본문, 프로젝트 검색", text: $nav.query).textFieldStyle(.plain)
                        .focused($focus).onAppear { DispatchQueue.main.async { focus = true } }
                        .onExitCommand {
                            nav.query = ""
                            nav.searching = false
                        }
                    Button {
                        nav.query = ""
                        nav.searching = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).controlHover().foregroundStyle(.secondary)
                }.padding(.horizontal, 10).frame(height: 34).background(
                    .white.opacity(0.06), in: .rect(cornerRadius: 10)
                )
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            VStack(spacing: 1) {
                SideAction(label: "새 채팅", symbol: "square.and.pencil") {
                    nav.reset()
                    state.new()
                }
                SideAction(label: "프로젝트 추가", symbol: "folder.badge.plus") { nav.dialog = .group(nil, false) }
                if nav.page != .chats {
                    SideAction(label: "모든 대화로 돌아가기", symbol: "arrow.left") { nav.reset() }
                }
            }.padding(.horizontal, 12)
            if nav.filter != .all {
                Button {
                    nav.filter = .all
                } label: {
                    Label(nav.filter.rawValue, systemImage: "xmark.circle").font(.caption).padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }.buttonStyle(.plain).controlHover(.capsule).background(.white.opacity(0.07), in: .capsule).padding(
                    .top, 6)
            }
            if nav.organizing { bulkBar.transition(.opacity.combined(with: .move(edge: .top))) }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !searchText.isEmpty || nav.filter != .all || nav.page != .chats {
                            results
                        } else {
                            library
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .onChange(of: state.selected) { _, id in
                    DispatchQueue.main.async {
                        withAnimation(reduced ? nil : .smooth(duration: 0.2)) { proxy.scrollTo(id) }
                    }
                }
            }
            HStack(spacing: 0) {
                IconButton(symbol: "gearshape", label: "설정") { state.onPreferences?() }
                IconButton(symbol: "archivebox", label: "보관함") { nav.reset(nav.page == .archive ? .chats : .archive) }
                Spacer()
                Button {
                    if nav.organizing { nav.endSelection() } else { nav.organizing = true }
                } label: {
                    Text(nav.organizing ? "완료" : "대화 정리")
                        .font(.system(size: 12, weight: .medium))
                        .frame(minWidth: 48).padding(.horizontal, 8).frame(height: 28)
                        .contentShape(.rect)
                }.buttonStyle(.plain).controlHover()
                options
            }.foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 44)
        }.font(.system(size: 14)).foregroundStyle(.white.opacity(0.73))
            .animation(reduced ? nil : .smooth(duration: 0.2), value: nav.searching)
            .animation(reduced ? nil : .smooth(duration: 0.2), value: nav.organizing)
            .animation(reduced ? nil : .smooth(duration: 0.22), value: nav.showAll)
            .animation(reduced ? nil : .smooth(duration: 0.2), value: state.folded)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: nav.page)
            .animation(reduced ? nil : .smooth(duration: 0.22), value: state.groups)
            .onChange(of: nav.filter) { _, _ in nav.checked.removeAll() }
            .onChange(of: searchText) { _, _ in nav.checked.removeAll() }
    }

    private var options: some View {
        GlassMenuButton(
            title: "대화 정렬 및 필터",
            entries: {
                [
                    MenuEntry("새 섹션", "rectangle.stack.badge.plus") { nav.dialog = .group(nil, true) },
                    MenuEntry(nav.organizing ? "정리 마치기" : "대화 정리", "checklist") {
                        if nav.organizing { nav.endSelection() } else { nav.organizing = true }
                    },
                    MenuEntry(
                        "정렬 기준", "arrow.up.arrow.down", separated: true,
                        children: LibrarySort.allCases.map { sort in
                            MenuEntry(sort.rawValue, "list.bullet", checked: nav.sort == sort) { nav.sort = sort }
                        }),
                    MenuEntry(
                        "필터 기준", "line.3.horizontal.decrease",
                        children: LibraryFilter.allCases.map { filter in
                            MenuEntry(filter.rawValue, "line.3.horizontal.decrease", checked: nav.filter == filter) {
                                nav.filter = filter
                            }
                        }),
                    MenuEntry("모든 프로젝트 접기", "chevron.up", separated: true) {
                        state.folded.formUnion(state.groups.filter { !$0.section }.map { "group:" + $0.name })
                    },
                    MenuEntry("모두 펼치기", "chevron.down") { state.folded.removeAll() },
                ]
            }
        ) { Image(systemName: "ellipsis").frame(width: 29, height: 25) }
    }

    private var bulkBar: some View {
        HStack(spacing: 6) {
            Text("\(nav.checked.count)개 선택").font(.caption).monospacedDigit()
            Spacer()
            if nav.page != .archive {
                GlassMenuButton(title: "대화 묶음 이동", entries: { moveEntries(nav.checked, state: state, nav: nav) }) {
                    MenuLabel(title: "이동", symbol: "folder")
                }
                let unpin = !nav.checked.isEmpty && nav.checked.allSatisfy { tree.all[$0]?.pinnedAt != nil }
                IconButton(symbol: unpin ? "pin.slash" : "pin", label: unpin ? "선택한 대화 고정 해제" : "선택한 대화 고정") {
                    if state.pin(nav.checked, !unpin) {
                        state.folded.remove("pins")
                        nav.endSelection()
                    }
                }
            }
            IconButton(
                symbol: nav.page == .archive ? "arrow.uturn.backward" : "archivebox",
                label: nav.page == .archive ? "선택 복원" : "선택 보관"
            ) {
                if state.archive(nav.checked, nav.page != .archive) { nav.endSelection() }
            }
        }.disabled(nav.checked.isEmpty).padding(.horizontal, 14).padding(.top, 6)
    }

    @ViewBuilder private var library: some View {
        let index = tree
        let roots = index.roots.filter { $0.archived != true }
        let pinned = state.sessions.filter { $0.pinnedAt != nil && !index.archived($0.id) }.sorted {
            state.manualPins ? $0.pinnedAt! > $1.pinnedAt! : $0.changed > $1.changed
        }
        let groups = state.groups.filter { !$0.section }
        heading("고정된 스레드", key: "pins") {
            GlassMenuButton(
                title: "고정 정렬", width: 195,
                entries: {
                    [
                        MenuEntry("최근 업데이트순", "clock", checked: !state.manualPins) { state.manualPins = false },
                        MenuEntry("수동 정렬", "arrow.up.arrow.down", checked: state.manualPins) {
                            state.manualPins = true
                        },
                    ]
                }
            ) { Image(systemName: "ellipsis").frame(width: 22, height: 20) }
        }
        if !state.folded.contains("pins") {
            ForEach(groups.filter(\.pinned)) { group in groupRows(group, roots, index) }
            if pinned.isEmpty && !groups.contains(where: \.pinned) { hint("대화를 우클릭해 고정하세요") }
            rows(pinned, index, key: "pins")
        }
        heading("프로젝트", key: "projects") {
            IconButton(symbol: "plus", label: "프로젝트 추가") { nav.dialog = .group(nil, false) }
        }
        if !state.folded.contains("projects") {
            if groups.isEmpty {
                Button("폴더 선택 또는 이름으로 추가") { nav.dialog = .group(nil, false) }
                    .buttonStyle(.plain).controlHover().font(.system(size: 12.5)).foregroundStyle(.secondary).padding(
                        .leading, 9
                    )
                    .frame(height: 27)
            }
            ForEach(groups.filter { !$0.pinned && $0.sectionName == nil }) { group in groupRows(group, roots, index) }
        }
        ForEach(state.groups.filter(\.section)) { group in
            let members = groups.filter { $0.sectionName == group.name }
            groupRows(group, roots, index, members: members)
            if !state.folded.contains("group:" + group.name) {
                ForEach(members.filter { !$0.pinned }) { project in
                    groupRows(project, roots, index).padding(.leading, 8)
                }
            }
        }
        heading("최근", key: "recent") { options }
        if !state.folded.contains("recent") {
            let recent = ordered(roots.filter { $0.project == nil && $0.pinnedAt == nil })
            if recent.isEmpty { hint("최근 대화가 없습니다") }
            rows(recent, index, key: "recent")
        }
    }

    @ViewBuilder private func groupRows(
        _ group: SessionGroup, _ roots: [Conversation], _ index: SessionIndex, members: [SessionGroup] = []
    ) -> some View {
        let key = "group:" + group.name
        let items = ordered(roots.filter { $0.project == group.name && $0.pinnedAt == nil })
        let names = Set([group.name] + members.map(\.name))
        FolderRow(state: state, nav: nav, group: group, items: roots.filter { $0.project.map(names.contains) == true })
            .padding(.top, group.section ? 14 : 4)
        if !state.folded.contains(key) {
            if items.isEmpty && members.isEmpty {
                Button("새 채팅 시작") {
                    nav.reset()
                    state.new(project: group.name)
                }
                .buttonStyle(.plain).controlHover().font(.system(size: 12)).foregroundStyle(.secondary).padding(
                    .leading, 32
                ).frame(
                    height: 26)
            }
            rows(items, index, key: key, indent: group.section ? 0 : 1, limit: 5)
        }
    }

    @ViewBuilder private func rows(
        _ items: [Conversation], _ index: SessionIndex, key: String, indent: Int = 0, limit: Int = 12
    ) -> some View {
        let selectedRoot = index.lineage(state.selected).last?.id
        let show = nav.showAll.contains(key)
        let overflow = show ? nil : items.dropFirst(limit).first { $0.id == selectedRoot }
        let visible = show ? items : Array(items.prefix(limit)) + [overflow].compactMap { $0 }
        ForEach(visible) { session in
            ThreadLine(state: state, nav: nav, tree: index, session: session, depth: indent).id(session.id)
        }
        if items.count > limit && (show || visible.count < items.count) {
            Button(show ? "접기" : "더 보기") {
                if show { nav.showAll.remove(key) } else { nav.showAll.insert(key) }
            }.buttonStyle(.plain).controlHover().padding(.leading, 32).foregroundStyle(.secondary).font(
                .system(size: 13)
            ).frame(
                height: 29)
        }
    }

    @ViewBuilder private var results: some View {
        let index = tree
        let source = searchText.isEmpty ? state.sessions : index.search(searchText)
        let found = ordered(
            filtered(
                source.filter {
                    nav.page == .archive
                        ? (searchText.isEmpty ? $0.archived == true : index.archived($0.id)) : !index.archived($0.id)
                }))
        if found.isEmpty {
            hint(searchText.isEmpty ? "표시할 대화가 없습니다" : "일치하는 대화가 없습니다").padding(.top, 22)
        } else if nav.page == .activity {
            let waiting = found.filter {
                $0.turns.isEmpty || !$0.draft.isEmpty || $0.unread == true
                    || [.failed, .uncertain, .stopped].contains($0.turns.last?.stage)
            }.filter { !$0.active }
            resultBlock("진행 중", found.filter(\.active), index)
            resultBlock("확인할 대화", waiting, index)
            resultBlock(
                "완료",
                found.filter { !$0.active && $0.draft.isEmpty && $0.unread != true && $0.turns.last?.stage == .done },
                index)
        } else {
            resultBlock(nav.page == .archive ? "보관된 대화" : "검색 결과", found, index)
        }
    }

    @ViewBuilder private func resultBlock(_ label: String, _ items: [Conversation], _ index: SessionIndex) -> some View
    {
        if !items.isEmpty {
            heading(label + "  \(items.count)", key: label) { EmptyView() }
            if !state.folded.contains(label) {
                ForEach(items) { s in
                    ThreadLine(state: state, nav: nav, tree: index, session: s, depth: 0, flat: true).id(s.id)
                }
            }
        }
    }

    private func heading<Content: View>(_ name: String, key: String, @ViewBuilder controls: () -> Content) -> some View
    {
        HStack {
            Button {
                if state.folded.contains(key) { state.folded.remove(key) } else { state.folded.insert(key) }
            } label: {
                HStack(spacing: 5) {
                    Text(name)
                    if state.folded.contains(key) { Image(systemName: "chevron.right").font(.caption2) }
                    Spacer()
                }.frame(height: 28).contentShape(.rect)
            }.buttonStyle(.plain).controlHover()
            controls()
        }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            .frame(height: 30).padding(.leading, 8).padding(.top, 16)
    }
    private func hint(_ message: String) -> some View {
        Text(message).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 9).frame(height: 25)
    }
}

struct SideAction: View {
    let label: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16)
                Text(label).fontWeight(.light)
                Spacer()
            }.padding(.horizontal, 8).frame(height: 31).contentShape(.rect)
        }.buttonStyle(.plain).controlHover()
    }
}
