import AppKit
import GyeotCore
import SwiftUI

enum SessionDialog: Identifiable {
    case group(SessionGroup?, Bool)
    case move(Set<UUID>, Bool)
    case remove(SessionGroup)
    case archiveGroup(SessionGroup)
    case rename(UUID)
    case child(UUID)
    case delete(UUID)
    var id: String { title }
    var title: String {
        switch self {
        case .group(let old, let section): return (section ? "섹션" : "프로젝트") + (old == nil ? " 추가" : " 편집")
        case .move(_, let section): return section ? "새 섹션으로 이동" : "새 프로젝트로 이동"
        case .remove(let group): return group.section ? "섹션 제거" : "프로젝트 제거"
        case .archiveGroup: return "대화 모두 보관"
        case .rename: return "대화 이름 변경"
        case .child: return "하위 세션 만들기"
        case .delete: return "대화 삭제"
        }
    }
    var destructive: Bool {
        switch self {
        case .remove, .delete: true
        default: false
        }
    }
    var confirm: String {
        switch self {
        case .delete: "삭제"
        case .remove: "제거"
        case .archiveGroup: "보관"
        case .move: "만들고 이동"
        case .child: "만들기"
        default: "저장"
        }
    }
}

struct SessionForm: View {
    @ObservedObject var state: Workspace
    @ObservedObject var nav: SessionNavigation
    let action: SessionDialog
    @State private var name = ""
    @State private var path: String?
    @State private var goal = ""
    @State private var error: String?
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(action.title).font(.title2.weight(.semibold))
            switch action {
            case .child(let id):
                Label(state.index.all[id]?.title ?? "상위 세션", systemImage: "arrow.turn.down.right").foregroundStyle(
                    .secondary
                ).lineLimit(1)
                field("하위 세션 이름")
                TextField("이 세션에서 할 일", text: $goal, axis: .vertical)
                    .lineLimit(3...7).textFieldStyle(.plain).padding(12)
                    .background(.white.opacity(0.065), in: .rect(cornerRadius: 12))
                Text("상위 대화는 복사되지 않습니다. 만든 뒤 요청을 검토하고 보내세요.").foregroundStyle(.secondary)
            case .group(_, let section), .move(_, let section):
                field(section ? "섹션 이름" : "프로젝트 이름")
                if !section {
                    HStack {
                        Button("Mac 폴더 선택…", systemImage: "folder") {
                            let picker = NSOpenPanel()
                            picker.canChooseFiles = false
                            picker.canChooseDirectories = true
                            picker.allowsMultipleSelection = false
                            if picker.runModal() == .OK, let url = picker.url {
                                path = url.path
                                if name.isEmpty { name = url.lastPathComponent }
                            }
                        }.controlHover(.capsule)
                        if let path {
                            Text(path).font(.caption).lineLimit(1).truncationMode(.middle).help(path)
                            Button("연결 해제") { self.path = nil }.controlHover(.capsule)
                        }
                    }
                    Text("연결 모드에서는 이 폴더에서 공식 도구가 실행됩니다. 프로젝트 지침과 파일이 선택한 AI에 전달될 수 있습니다.").foregroundStyle(
                        .secondary)
                }
            case .rename: field("대화 이름")
            case .delete(let id):
                Text("‘\(state.index.all[id]?.title ?? "")’ 대화와 초안을 이 Mac에서 삭제합니다. 하위 세션은 유지됩니다. 이 작업은 되돌릴 수 없습니다.")
            case .remove(let group):
                Text("‘\(group.name)’을 목록에서 제거합니다. 일반 대화는 최근으로 이동하며 고정과 보관 상태는 유지됩니다. Mac의 폴더와 파일은 그대로 남습니다.")
            case .archiveGroup(let group):
                Text("‘\(group.name)’에 있는 대화와 하위 세션을 보관합니다. 보관함에서 복원할 수 있습니다.")
            }
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("취소") { nav.dialog = nil }.controlHover(.capsule).keyboardShortcut(.cancelAction)
                Button(action.confirm, role: action.destructive ? .destructive : nil) { commit() }.controlHover(
                    .capsule
                )
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(23).frame(width: 430).background(Color(white: 0.14)).environment(\.colorScheme, .dark)
        .onAppear {
            switch action {
            case .rename(let id): name = state.index.all[id]?.title ?? ""
            case .group(let old, _):
                name = old?.name ?? ""
                path = old?.path
            default: break
            }
            focus = true
        }
    }
    private func field(_ prompt: String) -> some View {
        TextField(prompt, text: $name).textFieldStyle(.plain).focused($focus).padding(12)
            .background(.white.opacity(0.065), in: .rect(cornerRadius: 12)).onSubmit { commit() }
    }
    private func commit() {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .delete, .remove, .archiveGroup: break
        default:
            if label.isEmpty {
                error = "이름을 입력해 주세요."
                return
            }
        }
        let done: Bool
        switch action {
        case .child(let id):
            done = state.spawn(id, name: label, goal: goal)
            if done {
                nav.reset()
                state.showChildren = true
            }
        case .group(let old, let section):
            var edited = SessionGroup(label, path: path, section: section, pinned: old?.pinned ?? false)
            edited.sectionName = old?.sectionName
            done = state.updateGroup(edited, replacing: old?.name)
            if done {
                nav.reset()
                state.revealGroup(label)
            }
        case .move(let ids, let section):
            done = state.updateGroup(SessionGroup(label, path: path, section: section), moving: ids)
            if done {
                nav.reset()
                state.revealGroup(label)
            }
        case .rename(let id): done = state.rename(id, to: label)
        case .remove(let group):
            state.removeGroup(group.name)
            done = !state.groups.contains(where: { $0.name == group.name })
        case .delete(let id):
            state.remove(id)
            done = state.index.all[id] == nil
        case .archiveGroup(let group):
            let names = Set([group.name] + state.groups.filter { $0.sectionName == group.name }.map(\.name))
            done = state.archive(
                Set(
                    state.index.roots.filter { item in
                        item.archived != true && item.project.map(names.contains) == true
                    }.map(\.id)), true)
        }
        if done { nav.dialog = nil } else { error = state.status ?? "변경 사항을 확인해 주세요." }
    }
}
