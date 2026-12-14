import GyeotCore
import SwiftUI

struct SessionStatus: View {
    let session: Conversation
    var body: some View {
        Group {
            if session.active {
                ProgressView().controlSize(.mini).help(session.statusText)
            } else if session.turns.last?.stage == .failed || session.turns.last?.stage == .uncertain {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            } else if session.unread == true {
                Circle().fill(.blue).frame(width: 7, height: 7)
            } else if session.turns.last?.stage == .done {
                Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
            } else if session.turns.last?.stage == .stopped {
                Image(systemName: "stop.circle").foregroundStyle(.secondary)
            } else {
                Image(systemName: session.draft.isEmpty ? "circle" : "pencil").foregroundStyle(.secondary)
            }
        }.font(.system(size: 13)).frame(width: 16, height: 16).accessibilityLabel(session.statusText)
    }
}

struct ThreadLine: View {
    @ObservedObject var state: Workspace
    @ObservedObject var nav: SessionNavigation
    let tree: SessionIndex
    let session: Conversation
    let depth: Int
    var flat = false
    @State private var hovered = false
    @State private var menuOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var active: Bool { state.selected == session.id }
    private var key: String { session.id.uuidString }
    private var children: [Conversation] {
        flat ? [] : (tree.children[session.id] ?? []).filter { $0.archived != true && $0.pinnedAt == nil }
    }
    private func choose() {
        if nav.organizing {
            if !nav.checked.insert(session.id).inserted { nav.checked.remove(session.id) }
        } else {
            state.select(session.id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                if nav.organizing {
                    Button(action: choose) {
                        Image(systemName: nav.checked.contains(session.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(nav.checked.contains(session.id) ? Color.blue : .gray)
                    }.buttonStyle(.plain).controlHover()
                }
                if !children.isEmpty {
                    Button {
                        if !state.folded.insert(key).inserted { state.folded.remove(key) }
                    } label: {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(state.folded.contains(key) ? 0 : 90))
                            .frame(width: 16, height: 25).contentShape(.rect)
                    }.buttonStyle(.plain).controlHover().help("하위 세션 접기 또는 펼치기")
                } else if session.parentID != nil || flat || session.pinnedAt != nil {
                    if flat || session.parentID != nil {
                        SessionStatus(session: session)
                    } else {
                        Image(systemName: session.mode.icon).font(.system(size: 13)).frame(width: 16)
                    }
                }
                Button(action: choose) {
                    HStack(spacing: 5) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.title).lineLimit(1).truncationMode(.tail)
                                .font(
                                    .system(
                                        size: session.parentID == nil ? 14 : 13,
                                        weight: session.unread == true ? .medium : .light))
                            if flat {
                                let parent = session.parentID.flatMap { tree.all[$0]?.title }
                                Text(
                                    [parent ?? session.project ?? session.provider.rawValue, session.statusText].joined(
                                        separator: " · ")
                                )
                                .font(.system(size: 11.5)).lineLimit(1).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 2)
                        if !flat && !hovered && !menuOpen {
                            if session.active || session.unread == true || session.turns.last?.stage == .failed
                                || session.turns.last?.stage == .uncertain
                            {
                                if !children.isEmpty && session.active {
                                    Text("\(children.count)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                                }
                                if session.parentID == nil || !children.isEmpty { SessionStatus(session: session) }
                            } else if !children.isEmpty {
                                if children.contains(where: \.active) { ProgressView().controlSize(.mini) }
                                Text("\(children.count)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                            } else if !session.draft.isEmpty {
                                Text("초안").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(height: flat ? 48 : 30).contentShape(.rect)
                }.buttonStyle(.plain).actionPointer().help(session.title)
                    .accessibilityAddTraits(active ? .isSelected : [])
                if (hovered || menuOpen) && !nav.organizing {
                    Button {
                        menuOpen.toggle()
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 22, height: 24).contentShape(.rect)
                    }.buttonStyle(.plain).controlHover().help("대화 메뉴").accessibilityLabel("대화 메뉴")
                }
            }
            .padding(.leading, 8 + CGFloat(min(depth, 5)) * 19).padding(.trailing, 8)
            .foregroundStyle(.white.opacity(active ? 0.96 : 0.72))
            .background(
                .white.opacity(active ? (hovered ? 0.11 : 0.067) : hovered ? 0.058 : 0), in: .rect(cornerRadius: 10)
            )
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: active)
            .animation(reduced ? nil : .easeOut(duration: 0.10), value: hovered)
            .contentShape(.rect).onHover { hovered = $0 }
            .modifier(
                MenuSurface(shown: $menuOpen, contextRow: true) {
                    threadEntries(session, state: state, nav: nav)
                })
            if !flat && !state.folded.contains(key) {
                ForEach(children) { child in
                    ThreadLine(state: state, nav: nav, tree: tree, session: child, depth: depth + 1)
                        .id(child.id)
                }
                .overlay(alignment: .leading) {
                    if !children.isEmpty {
                        Rectangle().fill(.white.opacity(0.11)).frame(width: 1)
                            .padding(.leading, CGFloat(min(depth, 5)) * 19 + 16).allowsHitTesting(false)
                    }
                }
            }
        }
    }
}

@MainActor func moveEntries(_ ids: Set<UUID>, state: Workspace, nav: SessionNavigation) -> [MenuEntry] {
    let tree = state.index
    let linked = ids.contains { tree.all[$0]?.parentID != nil }
    var rows = [
        MenuEntry("최근으로 이동", "clock", detail: linked ? "상위 대화와 하위 세션도 함께 이동" : nil) {
            if state.move(ids, to: nil) {
                nav.reset()
                state.folded.remove("recent")
            }
        }
    ]
    for group in state.groups {
        rows.append(
            MenuEntry(
                group.name, group.section ? "rectangle.3.group" : "folder",
                checked: ids.allSatisfy { tree.project($0) == group.name },
                separated: rows.count == 1
            ) {
                if state.move(ids, to: group.name) {
                    nav.reset()
                    state.revealGroup(group.name)
                }
            })
    }
    rows.append(MenuEntry("새 프로젝트로 이동", "folder.badge.plus", separated: true) { nav.dialog = .move(ids, false) })
    rows.append(MenuEntry("새 섹션으로 이동", "rectangle.stack.badge.plus") { nav.dialog = .move(ids, true) })
    return rows
}

@MainActor func threadEntries(_ session: Conversation, state: Workspace, nav: SessionNavigation) -> [MenuEntry] {
    let id = session.id
    let archived = state.index.archived(id)
    var rows = [MenuEntry]()
    if !archived {
        let pin = session.pinnedAt == nil
        rows.append(
            MenuEntry(pin ? "고정" : "고정 해제", pin ? "pin" : "pin.slash") {
                _ = state.pin([id], pin)
                state.folded.remove("pins")
            })
        if state.manualPins && !pin {
            rows.append(MenuEntry("위로 이동", "arrow.up") { state.shiftPin(id, by: -1) })
            rows.append(MenuEntry("아래로 이동", "arrow.down") { state.shiftPin(id, by: 1) })
        }
        rows.append(MenuEntry("하위 세션 만들기", "arrow.triangle.branch") { nav.dialog = .child(id) })
        if let parent = session.parentID {
            rows.append(MenuEntry("상위 세션 열기", "arrow.turn.up.left") { state.select(parent) })
            rows.append(MenuEntry("독립 대화로 분리", "arrow.up.right.square") { state.detach(id) })
        }
        rows.append(MenuEntry("대화 묶음 이동", "folder", children: moveEntries([id], state: state, nav: nav)))
    }
    rows.append(MenuEntry("이름 변경", "pencil", separated: !archived) { nav.dialog = .rename(id) })
    let unread = session.unread == true
    rows.append(
        MenuEntry(unread ? "읽음으로 표시" : "읽지 않음으로 표시", unread ? "envelope.open" : "envelope.badge") {
            state.edit([id]) { $0.unread = !unread }
        })
    if state.canStop(id) { rows.append(MenuEntry("작업 중지", "stop.circle") { state.stop(id) }) }
    rows.append(
        MenuEntry(
            archived ? "보관함에서 복원" : "보관", archived ? "arrow.uturn.backward" : "archivebox", separated: true,
            disabled: session.active
        ) {
            if state.archive([id], !archived), archived {
                nav.reset()
                state.select(id)
            }
        })
    rows.append(
        MenuEntry("이 Mac에서 삭제", "trash", disabled: session.active, destructive: true) { nav.dialog = .delete(id) })
    return rows
}

struct FolderRow: View {
    @ObservedObject var state: Workspace
    @ObservedObject var nav: SessionNavigation
    let group: SessionGroup
    let items: [Conversation]
    @State private var hovered = false
    @State private var menuOpen = false
    private var key: String { "group:" + group.name }
    private var collapsed: Bool { state.folded.contains(key) }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                if collapsed { state.folded.remove(key) } else { state.folded.insert(key) }
            } label: {
                HStack(spacing: 8) {
                    if hovered || collapsed {
                        Image(systemName: "chevron.right").font(.caption).rotationEffect(.degrees(collapsed ? 0 : 90))
                            .frame(width: 16)
                    } else if !group.section {
                        Image(systemName: "folder").font(.system(size: 13)).frame(width: 16)
                    }
                    Text(group.name).lineLimit(1).font(.system(size: group.section ? 13 : 14, weight: .light))
                        .foregroundStyle(.white.opacity(group.section ? 0.5 : 0.72))
                    Spacer(minLength: 1)
                }.frame(height: 31).contentShape(.rect)
            }.buttonStyle(.plain).actionPointer()
            if hovered || menuOpen {
                Button {
                    menuOpen.toggle()
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 25).contentShape(.rect)
                }.buttonStyle(.plain).controlHover().help("프로젝트 메뉴").accessibilityLabel("프로젝트 메뉴")
                IconButton(symbol: "square.and.pencil", label: "이곳에서 새 채팅") { create() }
            } else if collapsed {
                Text("\(items.count)").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 8).background(.white.opacity(hovered ? 0.045 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect).onHover { hovered = $0 }.modifier(
                MenuSurface(shown: $menuOpen, contextRow: true, entries: actions))
    }

    private func create() {
        nav.reset()
        state.new(project: group.name)
    }
    private func place(in sectionName: String?) {
        var copy = group
        copy.pinned = false
        copy.sectionName = sectionName
        if state.updateGroup(copy, replacing: group.name) { state.revealGroup(group.name) }
    }
    private func actions() -> [MenuEntry] {
        var rows = [MenuEntry("새 채팅", "square.and.pencil") { create() }]
        if !group.section {
            rows.append(
                MenuEntry(group.pinned ? "고정 해제" : "고정", group.pinned ? "pin.slash" : "pin") {
                    var copy = group
                    copy.pinned.toggle()
                    if state.updateGroup(copy, replacing: group.name) { state.revealGroup(group.name) }
                })
            let sections = state.groups.filter(\.section)
            if !sections.isEmpty {
                var destinations = [
                    MenuEntry("프로젝트 목록", "folder", checked: group.sectionName == nil && !group.pinned) {
                        place(in: nil)
                    }
                ]
                for owner in sections {
                    destinations.append(
                        MenuEntry(
                            owner.name, "rectangle.3.group", checked: group.sectionName == owner.name && !group.pinned
                        ) { place(in: owner.name) })
                }
                rows.append(MenuEntry("섹션으로 이동", "rectangle.3.group", children: destinations))
            }
        }
        rows.append(MenuEntry("편집", "pencil") { nav.dialog = .group(group, group.section) })
        if let path = group.path {
            rows.append(
                MenuEntry("Finder에서 보기", "folder") {
                    if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) { state.status = "폴더를 열 수 없습니다." }
                })
        }
        rows.append(
            MenuEntry("대화 모두 선택", "checkmark.circle", separated: true, disabled: items.isEmpty) {
                nav.organizing = true
                nav.checked.formUnion(items.map(\.id))
                state.revealGroup(group.name)
            })
        rows.append(MenuEntry("대화 모두 보관", "archivebox", disabled: items.isEmpty) { nav.dialog = .archiveGroup(group) })
        rows.append(
            MenuEntry(group.section ? "섹션 제거" : "프로젝트 제거", "minus.circle", separated: true, destructive: true) {
                nav.dialog = .remove(group)
            })
        return rows
    }
}
