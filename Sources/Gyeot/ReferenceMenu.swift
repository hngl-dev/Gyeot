import AppKit
import GyeotCore
import SwiftUI

struct ReferenceRow: Identifiable {
    let ref: PromptReference
    let title, detail, origin, hint: String
    var id: String {
        switch ref {
        case .desktop(let target): "mac/" + target.id
        case .app(_, let key, _): "app/" + key
        case .server(_, let key, _, let shared): (shared ? "shared/" : "server/") + key
        case .skill(let skill): "skill/" + skill.id
        }
    }
    var icon: String {
        switch ref {
        case .desktop: "macwindow"
        case .app: "square.grid.2x2"
        case .server: "point.3.connected.trianglepath.dotted"
        case .skill: "shippingbox"
        }
    }
    var image: NSImage? {
        if case .desktop(let target) = ref { return NSRunningApplication(processIdentifier: target.pid)?.icon }
        return nil
    }
}

@MainActor final class ReferenceMenu: ObservableObject {
    @Published var visible = false
    @Published var rows = [ReferenceRow]()
    @Published var selection = 0
    @Published var trigger = ""
    @Published var loading = false
    private var apps = [DesktopTarget]()
    private var segment: ReferenceQuery?
    private var inserting = false
    private weak var editor: PromptTextView?
    private weak var work: Workspace?
    private var session: UUID?
    private var mode: Mode?
    private var precedingMouse: CGPoint?
    func setup(_ view: PromptTextView, state: Workspace) {
        editor = view
        work = state
        session = state.selected
        mode = state.current.mode
    }
    func dismiss() {
        visible = false
        segment = nil
        selection = 0
        precedingMouse = nil
    }
    static func running() -> [DesktopTarget] {
        let previous = NSWorkspace.shared.frontmostApplication
        let windows =
            CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let pids = Set(
            windows.compactMap { row -> Int32? in
                guard row[kCGWindowLayer as String] as? Int == 0 else { return nil }
                return row[kCGWindowOwnerPID as String] as? Int32
            })
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                || ($0.activationPolicy == .accessory && pids.contains($0.processIdentifier))
        }.compactMap { DesktopAccess.target($0) }.sorted { first, second in
            if first.pid == second.pid { return false }
            if first.pid == previous?.processIdentifier { return true }
            if second.pid == previous?.processIdentifier { return false }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }
    func update() {
        guard !inserting, let view = editor, !view.hasMarkedText(), let work, work.selected == session,
            work.current.mode == mode
        else { return }
        guard let current = ReferenceQuery.find(in: view.string, cursor: view.selectedRange()) else {
            dismiss()
            return
        }
        let fresh = !visible || current.trigger != trigger
        if fresh || current != segment {
            selection = 0
            precedingMouse = NSEvent.mouseLocation
        }
        segment = current
        trigger = current.trigger
        if fresh {
            if trigger == "@" { apps = Self.running() } else { work.indexSkills() }
            let p = work.current.provider
            if work.toolSettings[p].access != .text { work.loadTools(p) }
        }
        rebuild()
        visible = true
    }
    func rebuild() {
        guard let segment, let state = work, session == state.selected else { return }
        let p = state.current.provider
        let native = state.integrationLists[p]?.items ?? []
        var list = [ReferenceRow]()
        if trigger == "@" {
            list = apps.map { t in
                ReferenceRow(
                    ref: .desktop(t), title: t.name, detail: "", origin: "Mac 앱", hint: t.bundle + " · Computer Use")
            }
            for app in native where app.kind == .app && app.enabled && !state.toolSettings[p].muted.contains(app.id) {
                list.append(
                    ReferenceRow(
                        ref: .app(app.name, app.key, p), title: app.name, detail: app.count.map { "도구 \($0)개" } ?? "",
                        origin: p.rawValue, hint: "연결 앱 · " + app.name))
            }
            for item in native where item.kind == .mcp && item.enabled && !state.toolSettings[p].muted.contains(item.id)
            {
                list.append(
                    ReferenceRow(
                        ref: .server(item.name, item.key, p, shared: false), title: item.name, detail: item.status,
                        origin: p.rawValue + " · MCP", hint: item.key))
            }
            for link in state.toolSettings.active(p, codexAvailable: !state.disabled.contains(.codex)) {
                list.append(
                    ReferenceRow(
                        ref: .server(link.title, link.alias, p, shared: true), title: link.title,
                        detail: link.fromCodex ? "Codex" : "MCP", origin: "공용 연결", hint: link.title))
            }
        } else {
            var skills = state.localSkills
            for item in native where item.kind == .skill && item.enabled {
                let nativePath = p == .codex && item.key != item.name ? item.key : nil
                let path = nativePath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                if let i = skills.firstIndex(where: { $0.path == path && path != nil || $0.name == item.name }) {
                    if let nativePath {
                        skills[i] = SkillTarget(
                            item.name, summary: item.summary.isEmpty ? skills[i].summary : item.summary,
                            origin: skills[i].origin, path: nativePath, codexNative: true)
                    }
                } else {
                    skills.append(
                        SkillTarget(
                            item.name, summary: item.summary, origin: p.rawValue, path: nativePath,
                            codexNative: nativePath != nil))
                }
            }
            list = skills.map { skill in
                let title = skill.name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
                    .capitalized
                return ReferenceRow(
                    ref: .skill(skill), title: title, detail: skill.summary, origin: skill.origin,
                    hint: skill.path ?? skill.name)
            }
        }
        let filter = segment.query
        if !filter.isEmpty {
            func score(_ value: ReferenceRow) -> Int {
                let token = value.ref.token.dropFirst().lowercased()
                if token.hasPrefix(filter.lowercased()) { return 0 }
                if token.contains(filter.lowercased())
                    || value.title.replacingOccurrences(of: " ", with: "").localizedCaseInsensitiveContains(filter)
                {
                    return 1
                }
                if value.detail.localizedCaseInsensitiveContains(filter)
                    || value.hint.localizedCaseInsensitiveContains(filter)
                {
                    return 2
                }
                return 3
            }
            list = list.filter { score($0) < 3 }.sorted { score($0) < score($1) }
        }
        let selectedKey = selection > 0 && rows.indices.contains(selection) ? rows[selection].id : nil
        rows = list
        selection = selectedKey.flatMap { key in rows.firstIndex { $0.id == key } } ?? 0
        loading = state.checkingTools.contains(p) || (trigger == "$" && state.skillLoad != nil)
    }
    func key(_ code: UInt16) -> Bool {
        guard visible else { return false }
        switch code {
        case 53: dismiss()
        case 125, 126:
            if rows.isEmpty { return true }
            selection = (selection + (code == 125 ? 1 : rows.count - 1)) % rows.count
            precedingMouse = NSEvent.mouseLocation
        case 36, 76, 48:
            if rows.indices.contains(selection) { choose(rows[selection]) } else if !loading { dismiss() }
        default: return false
        }
        return true
    }
    func highlight(_ index: Int) {
        let mouse = NSEvent.mouseLocation
        if mouse != precedingMouse && selection != index { selection = index }
        precedingMouse = mouse
    }
    func choose(_ row: ReferenceRow) {
        guard let input = editor, !input.hasMarkedText(), let state = work, let session, let mode,
            state.selected == session, state.current.mode == mode,
            let now = ReferenceQuery.find(in: input.string, cursor: input.selectedRange()), now == segment
        else {
            dismiss()
            return
        }
        let token = row.ref.token
        let replacement = token + " "
        guard input.shouldChangeText(in: now.range, replacementString: replacement) else { return }
        inserting = true
        input.textStorage?.replaceCharacters(in: now.range, with: replacement)
        input.setSelectedRange(NSRange(location: now.range.location + (replacement as NSString).length, length: 0))
        input.didChangeText()
        state.bind(row.ref, id: session, mode: mode)
        input.scrollRangeToVisible(input.selectedRange())
        input.window?.makeFirstResponder(input)
        inserting = false
        dismiss()
    }
}
private struct ReferenceList: View {
    @ObservedObject var menu: ReferenceMenu
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(menu.trigger == "@" ? "실행 중인 앱 · 연결 앱 · MCP" : "스킬").font(.system(size: 12, weight: .medium))
                Spacer()
                if menu.loading { ProgressView().controlSize(.mini) }
                Text("↑ ↓   이동     ↵   선택     esc   닫기").font(.system(size: 11))
            }.foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 32)
            if menu.rows.isEmpty {
                Text(menu.loading ? "불러오는 중…" : "일치하는 항목이 없습니다.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(menu.rows.enumerated()), id: \.element.id) { index, row in
                                Button {
                                    menu.choose(row)
                                } label: {
                                    HStack(spacing: 9) {
                                        if let app = row.image {
                                            Image(nsImage: app).resizable().frame(width: 18, height: 18)
                                        } else {
                                            Image(systemName: row.icon).frame(width: 18).foregroundStyle(.secondary)
                                        }
                                        Text(row.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                            .layoutPriority(1)
                                        if !row.detail.isEmpty {
                                            Text(row.detail).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Text(row.origin).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                            .fixedSize()
                                    }.padding(.horizontal, 10).frame(height: 32)
                                        .background(
                                            Color.primary.opacity(menu.selection == index ? 0.105 : 0),
                                            in: .rect(cornerRadius: 9)
                                        )
                                        .contentShape(.rect)
                                }.buttonStyle(.plain).actionPointer().id(index).help(row.hint).accessibilityLabel(
                                    row.title + " · " + row.origin
                                )
                                .onContinuousHover { phase in if case .active = phase { menu.highlight(index) } }
                            }
                        }.padding(.horizontal, 6)
                    }.scrollIndicators(.automatic)
                        .onChange(of: menu.selection) { _, index in
                            withAnimation(reduce ? nil : .easeOut(duration: 0.1)) { proxy.scrollTo(index) }
                        }
                        .onChange(of: menu.rows.first?.id) { _, _ in
                            if menu.selection == 0 { proxy.scrollTo(0, anchor: .top) }
                        }
                }
            }
        }.padding(.bottom, 6)
            .background(Color(white: 0.15).opacity(0.93), in: .rect(cornerRadius: 17))
            .glassEffect(.regular, in: .rect(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).stroke(.white.opacity(0.11), lineWidth: 0.8) }
            .environment(\.colorScheme, .dark)
    }
}
struct ReferenceSurface: View {
    @ObservedObject var menu: ReferenceMenu
    @ObservedObject var state: Workspace
    let panel: Bool
    var body: some View {
        GeometryReader { g in
            let width = panel ? 516 : min(830, g.size.width + 34)
            let height = CGFloat(min(max(1, menu.rows.count), 9) * 32 + 38)
            PickerPanel(
                presented: Binding(get: { menu.visible }, set: { if !$0 { menu.dismiss() } }),
                size: CGSize(width: width, height: height), menuOffset: panel ? -22 : -17, keepsEditorFocus: true
            ) {
                ReferenceList(menu: menu).frame(width: width, height: height)
            }.frame(width: g.size.width, height: g.size.height).offset(y: panel ? -14 : -11)
        }.onChange(of: state.localSkills) { _, _ in menu.rebuild() }
            .onChange(of: state.toolSettings) { _, _ in menu.rebuild() }
            .onChange(of: state.checkingTools) { _, _ in menu.rebuild() }
            .onChange(of: state.skillLoad) { _, _ in menu.rebuild() }
            .onChange(of: state.integrationLists[state.current.provider]?.items) { _, _ in menu.rebuild() }
            .onChange(of: state.visible) { _, visible in if panel && !visible { menu.dismiss() } }
            .onDisappear { menu.dismiss() }
    }
}
