import AppKit
import GyeotCore
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

enum Trigger: String, CaseIterable {
    case orb = "원형 버튼"
    case left = "왼쪽 가장자리"
    case right = "오른쪽 가장자리"
    case off = "표시 안 함"
}
enum Shortcut: String, CaseIterable {
    case chord = "왼쪽 ⇧ + 오른쪽 ⌘"
    case shiftF13 = "왼쪽 ⇧ + F13"
    case gyeot = "⌃ ⌥ G"
    case control = "⌃ ⌥ Space"
    case alternate = "⌥ ⇧ G"
    case none = "사용 안 함"
}
private final class AuthBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ data: Data) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        text += String(decoding: data, as: UTF8.self)
        if text.count > 16384 { text = String(text.suffix(16384)) }
        return ProviderClient.extractAuthURL(text)
    }
}
@MainActor final class Workspace: ObservableObject {
    @Published private(set) var sessions: [Conversation]
    @Published private(set) var selected: UUID
    @Published private(set) var groups = [SessionGroup]()
    @Published var manualPins = false { didSet { prefs.set(manualPins, forKey: "library.manualPins") } }
    @Published var showChildren = true
    @Published var folded = Set<String>() { didSet { prefs.set(Array(folded), forKey: "library.folded") } }
    @Published var catalogs = [Provider: Catalog]()
    @Published private var choices = [Provider: Choice]()
    @Published var loading = Set<Provider>()
    @Published var authenticating = Set<Provider>()
    @Published var authURLs = [Provider: URL]()
    @Published var disabled = Set<Provider>()
    @Published var status: String?
    @Published var loginInfo: String?
    enum SettingsTab: Hashable { case appearance, providers, tools, macControl, controls }
    @Published var toolSettings: ToolSettings {
        didSet { if let data = try? JSONEncoder().encode(toolSettings) { prefs.set(data, forKey: ToolSettings.key) } }
    }
    @Published var integrationLists = [Provider: IntegrationCatalog]()
    @Published var checkingTools = Set<Provider>()
    @Published var toolIssues = [Provider: String]()
    @Published var toolProvider: Provider = .codex
    @Published var toolGroup: IntegrationKind = .mcp
    @Published var showShared = false
    var toolJobs = [Provider: ProviderClient]()
    var toolFolders = [Provider: String]()
    var draftReferences = [UUID: [Mode: [PromptReference]]]()
    @Published var localSkills = [SkillTarget]()
    var skillsFolder: String?
    var skillLoad: UUID?
    func bind(_ ref: PromptReference, id: UUID, mode: Mode) {
        var refs = draftReferences[id]?[mode] ?? []
        refs.removeAll { $0.token == ref.token }
        refs.append(ref)
        draftReferences[id, default: [:]][mode] = refs
    }
    func indexSkills() {
        let folder = workingFolder(current)
        let key = folder?.path ?? ""
        if key == skillsFolder { return }
        skillsFolder = key
        localSkills = []
        let job = UUID()
        skillLoad = job
        Task {
            let skills = await Task.detached(priority: .userInitiated) { SkillTarget.local(folder: folder) }.value
            if skillLoad == job {
                localSkills = skills
                skillLoad = nil
            }
        }
    }

    @Published var settingsTab: SettingsTab = .appearance
    func accounts() {
        settingsTab = .providers
        onPreferences?()
    }
    @Published var visible = false
    @Published var focusID = 0
    @Published var shortcutMessage = ""
    @Published var fallbackActive = false
    var shortcutLabel: String { fallbackActive ? Shortcut.gyeot.rawValue : shortcut.rawValue }
    @Published var season: Season { didSet { prefs.set(season.rawValue, forKey: "atmosphere") } }
    @Published var power: Double { didSet { prefs.set(power, forKey: "amount") } }
    @Published var trigger: Trigger {
        didSet {
            prefs.set(trigger.rawValue, forKey: "trigger")
            onLauncher?()
        }
    }
    @Published var shortcut: Shortcut {
        didSet {
            prefs.set(shortcut.rawValue, forKey: "shortcut")
            onShortcut?()
        }
    }
    @Published var notifications: Bool { didSet { prefs.set(notifications, forKey: "notifications") } }
    private let prefs: UserDefaults
    private let storage: LocalStore?
    private struct AgentRef: Hashable {
        let parentID: UUID
        let turnID: UUID
        let key: String
    }
    private var jobs = [UUID: ProviderClient]()
    private var agentSessions = [AgentRef: UUID]()
    private var pending = [UUID: DispatchWorkItem]()
    private var authProcesses = [Provider: Process]()
    private var authInputs = [Provider: Pipe]()
    private var authOutputs = [Provider: Pipe]()
    private var scan = [Provider: UUID]()
    var onSession: (() -> Void)?, onPreferences: (() -> Void)?, onHide: (() -> Void)?, onPanel: (() -> Void)?,
        onLauncher: (() -> Void)?, onShortcut: (() -> Void)?, onCount: ((Int) -> Void)?
    var activeCount: Int { jobs.count }
    func canStop(_ id: UUID) -> Bool { jobs[id] != nil && index.all[id]?.active == true }
    var current: Conversation { sessions.first { $0.id == selected } ?? sessions[0] }
    var choice: Choice { choice(for: current.provider) }
    var model: Model? { catalogs[current.provider]?.models.first { $0.id == choice.model } }
    var last: Exchange? { current.turns.last }
    var connectionHint: String? {
        let p = current.provider
        if disabled.contains(p) { return "연결 해제됨" }
        if loading.contains(p) { return "연결 확인 중" }
        if let err = catalogs[p]?.error { return err == .missing ? "설치 필요" : err == .login ? "로그인 필요" : "연결 확인 필요" }
        guard let model else { return "모델 선택" }
        if (try? model.resolved(choice)) == nil { return "추론 단계 선택" }
        return nil
    }
    init(folder: URL? = nil, prefs: UserDefaults = .standard) {
        self.prefs = prefs
        toolSettings = ToolSettings.load(prefs)
        let directory =
            folder
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gyeot", isDirectory: true)
        var stored = [Conversation]()
        var warning: String?
        var base: LocalStore?
        do {
            base = try LocalStore(folder: directory)
            stored = try base!.all()
            var saved = try base!.groups()
            for name in stored.compactMap(\.project) where !saved.contains(where: { $0.name == name }) {
                saved.append(SessionGroup(name))
            }
            groups = saved
        } catch {
            warning = "세션 저장소를 열지 못했습니다. 원본을 보존하려고 전송을 중단했습니다."
            base = nil
        }
        storage = base
        if stored.isEmpty { stored = [Conversation()] }
        let recent = prefs.string(forKey: "selected")
        let tree = SessionIndex(stored)
        let initial =
            stored.first { $0.id.uuidString == recent && !tree.archived($0.id) }
            ?? stored.first { !tree.archived($0.id) } ?? Conversation()
        if tree.all[initial.id] == nil { stored.insert(initial, at: 0) }
        sessions = stored
        selected = initial.id
        season = Season(rawValue: prefs.object(forKey: "atmosphere") as? Int ?? 1) ?? .snow
        power = prefs.object(forKey: "amount") as? Double ?? 0.82
        trigger = Trigger(rawValue: prefs.string(forKey: "trigger") ?? "") ?? .orb
        let oldShortcut = prefs.string(forKey: "shortcut") ?? ""
        shortcut = Shortcut(rawValue: oldShortcut) ?? .chord
        if oldShortcut == "오른쪽 ⌘ + Fn" || oldShortcut == "⌥ Space" || prefs.bool(forKey: "fnEnabled") {
            shortcut = .chord
            prefs.set(Shortcut.chord.rawValue, forKey: "shortcut")
        }
        prefs.removeObject(forKey: "fnEnabled")
        notifications = prefs.bool(forKey: "notifications")
        status = warning
        manualPins = prefs.bool(forKey: "library.manualPins")
        folded = Set(prefs.stringArray(forKey: "library.folded") ?? [])
        for p in Provider.allCases {
            if prefs.bool(forKey: "off." + p.executable) { disabled.insert(p) }
            if let data = prefs.data(forKey: "choice." + p.executable),
                let c = try? JSONDecoder().decode(Choice.self, from: data)
            {
                choices[p] = c
            }
        }
    }
    func choice(for p: Provider) -> Choice { choices[p] ?? Choice() }
    func refresh(_ p: Provider) {
        guard !disabled.contains(p), !loading.contains(p) else { return }
        loading.insert(p)
        let token = UUID()
        scan[p] = token
        Task {
            let cat = await Task.detached(priority: .utility) { ProviderClient().catalog(p) }.value
            guard scan[p] == token else { return }
            loading.remove(p)
            catalogs[p] = cat
            if choices[p] == nil, !cat.models.isEmpty {
                let preferred: String
                switch p {
                case .codex: preferred = "gpt-6-luna"
                case .claude: preferred = "haiku"
                case .agy: preferred = "gemini-4-hydrogen"
                case .grok: preferred = "grok-4.7"
                case .cursor: preferred = "default[]"
                }
                if let model = cat.models.first(where: { $0.id == preferred })
                    ?? ((p == .grok || p == .cursor)
                        ? (cat.models.first(where: \.recommended) ?? cat.models.first) : nil)
                {
                    choices[p] = model.initialChoice
                }
            }
        }
    }
    func refreshAll() { Provider.allCases.forEach { refresh($0) } }
    func toggleConnection(_ p: Provider) {
        guard !sessions.contains(where: { $0.provider == p && $0.active }) else {
            loginInfo = "진행 중인 응답을 마친 뒤 해제해 주세요."
            return
        }
        if disabled.contains(p) {
            disabled.remove(p)
            refresh(p)
        } else {
            disabled.insert(p)
            toolJobs.removeValue(forKey: p)?.stop()
            checkingTools.remove(p)
            integrationLists[p] = nil
            catalogs[p] = nil
            scan[p] = nil
            loading.remove(p)
        }
        prefs.set(disabled.contains(p), forKey: "off." + p.executable)
    }
    func login(_ p: Provider) {
        guard let binary = ProviderClient.binary(p) else {
            NSWorkspace.shared.open(p.website)
            return
        }
        guard authProcesses[p] == nil else {
            if let url = authURLs[p] { NSWorkspace.shared.open(url) }
            return
        }
        let child = Process()
        child.executableURL = binary
        child.arguments = p.loginArgs
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = [
            binary.deletingLastPathComponent().path, home + "/.local/bin", home + "/.grok/bin",
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        ].joined(separator: ":")
        child.environment = env
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        child.standardInput = inputPipe
        child.standardOutput = outputPipe
        child.standardError = outputPipe
        let capture = AuthBuffer()
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let url = capture.append(chunk) {
                DispatchQueue.main.async {
                    if self?.authenticating.contains(p) == true, self?.authURLs[p] != url {
                        self?.authURLs[p] = url
                    }
                }
            }
        }
        child.terminationHandler = { [weak self] process in
            outputPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                let wasActive = self.authProcesses[p] === process
                if wasActive {
                    self.authProcesses[p] = nil
                    self.authenticating.remove(p)
                    self.authURLs[p] = nil
                    try? self.authInputs.removeValue(forKey: p)?.fileHandleForWriting.close()
                    try? self.authOutputs.removeValue(forKey: p)?.fileHandleForReading.close()
                    self.loginInfo =
                        process.terminationStatus == 0
                        ? "\(p.rawValue) 로그인 상태를 확인합니다."
                        : "공식 도구에서 로그인을 마치지 못했습니다. 터미널에서 \(p.executable) \(p.loginArgs.joined(separator:" ")) 후 새로고침해 주세요."
                    self.refresh(p)
                }
            }
        }
        do {
            try child.run()
            authProcesses[p] = child
            authInputs[p] = inputPipe
            authOutputs[p] = outputPipe
            authenticating.insert(p)
            authURLs[p] = nil
            loginInfo = "\(p.rawValue)에서 연 브라우저에서 로그인을 마쳐 주세요."
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            try? inputPipe.fileHandleForWriting.close()
            try? outputPipe.fileHandleForReading.close()
            loginInfo = "로그인을 시작하지 못했습니다. 공식 도구의 설치를 확인해 주세요."
        }
    }
    func cancelLogin(_ p: Provider) {
        let process = authProcesses.removeValue(forKey: p)
        authenticating.remove(p)
        authURLs[p] = nil
        if let output = authOutputs.removeValue(forKey: p) {
            output.fileHandleForReading.readabilityHandler = nil
            try? output.fileHandleForReading.close()
        }
        try? authInputs.removeValue(forKey: p)?.fileHandleForWriting.close()
        if let process, process.isRunning { process.terminate() }
        loginInfo = "\(p.rawValue) 로그인을 취소했습니다."
    }
    func logout(_ p: Provider) {
        guard !sessions.contains(where: { $0.provider == p && $0.active }) else {
            loginInfo = "진행 중인 응답을 마친 뒤 로그아웃해 주세요."
            return
        }
        if authenticating.contains(p) { cancelLogin(p) }
        loading.insert(p)
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try ProviderClient().logout(p) }
            }.value
            loading.remove(p)
            switch result {
            case .success:
                choices[p] = nil
                prefs.removeObject(forKey: "choice." + p.executable)
                loginInfo = "\(p.rawValue)에서 로그아웃했습니다."
                refresh(p)
            case .failure(let error):
                loginInfo = "\(p.rawValue) 로그아웃에 실패했습니다. \(error.localizedDescription)"
            }
        }
    }
    func configure(_ p: Provider, _ selection: Choice) {
        guard let m = catalogs[p]?.models.first(where: { $0.id == selection.model }),
            (try? m.resolved(selection)) != nil
        else { return }
        choices[p] = selection
        prefs.set(try? JSONEncoder().encode(selection), forKey: "choice." + p.executable)
    }
    func new(_ provider: Provider? = nil, _ mode: Mode = .chat, project: String? = nil) {
        let p = provider ?? current.provider
        var s = Conversation(p, mode)
        s.project = project
        sessions = [s] + sessions.filter { !$0.blank }
        select(s.id)
        if project != nil { save(s.id) }
    }
    func select(_ id: UUID) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        selected = id
        if s.unread == true { edit([id]) { $0.unread = false } }
        prefs.set(id.uuidString, forKey: "selected")
        focusID += 1
    }
    private func modify(_ id: UUID, _ action: (inout Conversation) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var s = sessions[i]
        action(&s)
        s.changed = Date()
        sessions[i] = s
    }
    @discardableResult func save(_ id: UUID) -> Bool {
        pending[id]?.cancel()
        pending[id] = nil
        guard let storage, let s = sessions.first(where: { $0.id == id }) else { return false }
        do {
            try storage.save(s)
            status = nil
            return true
        } catch {
            status = "저장할 수 없습니다. 디스크 여유 공간과 접근 권한을 확인해 주세요."
            return false
        }
    }
    private func schedule(_ id: UUID) {
        guard pending[id] == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.save(id) }
        pending[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
    }
    func changeModel(provider p: Provider, model: Model, copyDraft: Bool = false) {
        guard !current.active else { return }
        if current.provider != p {
            let draft = current.draft
            let photo = current.draftPhoto
            let mode = current.mode
            if let parent = current.parentID {
                if current.turns.isEmpty && !current.hasPhotos && current.drafts.values.allSatisfy({ $0.isEmpty }) {
                    guard edit([selected], { $0.provider = p }) else { return }
                } else if let root = index.all[parent] {
                    var sibling = root.child(title: current.title + " · " + p.rawValue)
                    sibling.provider = p
                    sibling.mode = mode
                    if copyDraft {
                        sibling.draft = draft
                        sibling.draftPhoto = photo
                    }
                    guard addChildren([sibling], to: root, open: true) else { return }
                }
            } else {
                new(p, mode, project: current.project)
                if copyDraft {
                    updateDraft(draft, in: selected, mode: mode)
                    updatePhoto(photo)
                }
            }
        }
        if choice(for: p).model != model.id || (try? model.resolved(choice(for: p))) == nil {
            configure(p, model.initialChoice)
        }
    }
    func changeMode(_ mode: Mode) {
        guard !current.active else { return }
        modify(selected) { $0.mode = mode }
        focusID += 1
        schedule(selected)
    }
    func updateDraft(_ value: String, in id: UUID, mode: Mode) {
        guard let s = sessions.first(where: { $0.id == id }), s.drafts[mode.rawValue] != value else {
            return
        }
        draftReferences[id]?[mode]?.removeAll { !ReferenceQuery.contains($0.token, in: value) }
        modify(id) { $0.drafts[mode.rawValue] = value }
        schedule(id)
    }
    func updatePhoto(_ photo: Data?) {
        modify(selected) { $0.draftPhoto = photo }
        schedule(selected)
    }
    func refocus() {
        focusID += 1
    }
    var index: SessionIndex { SessionIndex(sessions) }

    @discardableResult private func persist(
        _ changes: [Conversation], groups updated: [SessionGroup]? = nil, deleting id: UUID? = nil
    ) -> Bool {
        guard let storage else {
            status = "세션 저장소에 연결할 수 없습니다."
            return false
        }
        do { try storage.organize(changes, groups: updated, deleting: id) } catch {
            status = "변경 사항을 저장하지 못했습니다. 기존 목록을 유지합니다."
            return false
        }
        let edits = Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0) })
        let added = changes.filter { item in !sessions.contains(where: { $0.id == item.id }) }
        for key in edits.keys { pending.removeValue(forKey: key)?.cancel() }
        if let id { pending.removeValue(forKey: id)?.cancel() }
        let next = added + sessions.filter { $0.id != id }.map { edits[$0.id] ?? $0 }
        sessions = next.isEmpty ? [Conversation()] : next
        if let updated { groups = updated }
        status = nil
        return true
    }

    @discardableResult func edit(_ ids: Set<UUID>, _ update: (inout Conversation) -> Void) -> Bool {
        let edits = sessions.filter { ids.contains($0.id) }.map { item in
            var copy = item
            update(&copy)
            return copy
        }
        return !edits.isEmpty && persist(edits)
    }

    func rename(_ id: UUID, to title: String) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && edit([id]) { $0.customTitle = name }
    }

    func updateGroup(_ group: SessionGroup, replacing old: String? = nil, moving ids: Set<UUID> = []) -> Bool {
        var next = groups
        var group = group
        group.name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !group.name.isEmpty,
            !groups.contains(where: {
                $0.name != old && $0.name.localizedCaseInsensitiveCompare(group.name) == .orderedSame
            })
        else {
            status = "다른 프로젝트나 섹션과 겹치지 않는 이름을 입력해 주세요."
            return false
        }
        var edits = [Conversation]()
        if let old, let i = next.firstIndex(where: { $0.name == old }) {
            if group.section { group.sectionName = nil }
            if let owner = group.sectionName, !next.contains(where: { $0.section && $0.name == owner }) {
                status = "이 섹션이 목록에 없습니다."
                return false
            }
            next[i] = group
            if old != group.name {
                for index in next.indices where next[index].sectionName == old { next[index].sectionName = group.name }
                edits = sessions.filter { $0.project == old }.map {
                    var copy = $0
                    copy.project = group.name
                    return copy
                }
            }
        } else {
            next.insert(group, at: 0)
        }
        if !ids.isEmpty {
            let tree = index
            let branch = tree.branch(Set(ids.compactMap { tree.lineage($0).last?.id }))
            edits = sessions.filter { branch.contains($0.id) }.map {
                var copy = $0
                copy.project = group.name
                return copy
            }
        }
        return persist(edits, groups: next)
    }

    func removeGroup(_ name: String) {
        let edits = sessions.filter { $0.project == name }.map { item in
            var copy = item
            copy.project = nil
            if copy.blank { copy.customTitle = item.title }
            return copy
        }
        var remaining = groups.filter { $0.name != name }
        for index in remaining.indices where remaining[index].sectionName == name { remaining[index].sectionName = nil }
        _ = persist(edits, groups: remaining)
    }

    func revealGroup(_ name: String) {
        folded.remove("group:" + name)
        guard let group = groups.first(where: { $0.name == name }) else { return }
        if group.pinned {
            folded.remove("pins")
        } else if let owner = group.sectionName {
            folded.remove("group:" + owner)
        } else if !group.section {
            folded.remove("projects")
        }
    }

    func move(_ ids: Set<UUID>, to name: String?) -> Bool {
        let tree = index
        let roots = Set(ids.compactMap { tree.lineage($0).last?.id })
        return edit(tree.branch(roots)) { item in
            item.project = name
            if name == nil && (ids.contains(item.id) || roots.contains(item.id)) { item.pinnedAt = nil }
            if item.blank { item.customTitle = item.title }
        }
    }

    func archive(_ ids: Set<UUID>, _ value: Bool) -> Bool {
        let tree = index
        let affected = tree.branch(ids)
        if value, sessions.contains(where: { affected.contains($0.id) && $0.active }) {
            status = "진행 중인 하위 작업까지 끝난 뒤 보관할 수 있습니다."
            return false
        }
        let targets = value ? ids : Set(ids.flatMap { tree.lineage($0).map(\.id) })
        guard edit(targets, { $0.archived = value }) else { return false }
        if value && affected.contains(selected) {
            let next = index
            if let candidate = sessions.first(where: { !next.archived($0.id) }) { select(candidate.id) } else { new() }
        }
        return true
    }

    func pin(_ ids: Set<UUID>, _ value: Bool) -> Bool {
        edit(ids) { $0.pinnedAt = value ? Date() : nil }
    }

    func shiftPin(_ id: UUID, by delta: Int) {
        let tree = index
        let rows = sessions.filter { $0.pinnedAt != nil && !tree.archived($0.id) }.sorted {
            $0.pinnedAt! > $1.pinnedAt!
        }
        guard let pos = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(pos + delta) else { return }
        let other = rows[pos + delta]
        edit([id, other.id]) { $0.pinnedAt = $0.id == id ? other.pinnedAt : rows[pos].pinnedAt }
    }

    func insertResult(_ child: Conversation) {
        guard child.parentID == selected, let answer = child.turns.last, answer.stage == .done, !current.active else {
            return
        }
        let separator = current.draft.isEmpty ? "" : "\n\n"
        updateDraft(
            current.draft + separator + "## " + child.title + "\n" + answer.markdown, in: selected, mode: current.mode)
        refocus()
    }

    func spawn(_ parent: UUID, name: String, goal: String) -> Bool {
        guard let source = sessions.first(where: { $0.id == parent }), !index.archived(parent) else { return false }
        let child = source.child(title: name, draft: goal)
        return addChildren([child], to: source, open: true)
    }

    private func addChildren(_ children: [Conversation], to parent: Conversation, open: Bool) -> Bool {
        guard let first = children.first else { return false }
        var root = parent
        if root.blank { root.customTitle = "새 대화" }
        guard persist([root] + children) else { return false }
        if open { select(first.id) }
        return true
    }

    func split(_ turn: Exchange, step: String? = nil) {
        guard !index.archived(selected) else { return }
        let kids = current.taskChildren(for: turn, existing: sessions, only: step)
        if addChildren(kids, to: current, open: step != nil) { showChildren = true }
    }

    func detach(_ id: UUID) {
        edit([id]) {
            $0.parentID = nil
            $0.sourceID = nil
            $0.stepKey = nil
            $0.agentKey = nil
        }
    }

    func remove(_ id: UUID) {
        guard jobs[id] == nil, let item = index.all[id], !item.active else { return }
        let tree = index
        let children = (tree.children[id] ?? []).map { child in
            var copy = child
            copy.parentID = item.parentID
            copy.sourceID = nil
            copy.stepKey = nil
            if tree.archived(id) { copy.archived = true }
            return copy
        }
        guard persist(children, deleting: id) else { return }
        if id == selected { select(item.parentID.flatMap { index.all[$0]?.id } ?? sessions[0].id) }
    }
    func send(_ request: String? = nil, mode: Mode? = nil, parent: UUID? = nil) {
        let s = current
        let id = s.id
        let q = (request ?? s.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !s.active, jobs[id] == nil, !index.archived(id) else { return }
        guard connectionHint == nil, let model, let resolved = try? model.resolved(choice) else {
            accounts()
            return
        }
        var turn = Exchange(mode ?? s.mode, q, model: model.name, parent: parent)
        let photo = request == nil ? s.draftPhoto : nil
        turn.photoPreview = photo.flatMap { PastedPhoto.jpeg($0, limit: 256) }
        turn.effort = choice.effort
        let access = toolSettings[s.provider].access
        let selectedRefs =
            request == nil
            ? (draftReferences[id]?[s.mode] ?? []).filter { ReferenceQuery.contains($0.token, in: q) } : []
        if !selectedRefs.isEmpty && access == .text {
            openTools(s.provider)
            return
        }
        let tools = access == .text ? nil : runTools(s, references: selectedRefs)
        if let tools {
            do { try tools.validate() } catch {
                toolIssues[s.provider] = error.localizedDescription
                openTools(s.provider)
                return
            }
            if tools.references.contains(where: { ref in
                if case .desktop(let target) = ref { return DesktopAccess.application(target) == nil }
                return !tools.available(ref, for: s.provider)
            }) {
                _ = Consent.ask(
                    ToolQuestion("참조를 다시 선택해 주세요.", "앱이 종료되거나 연결이 꺼졌습니다. 입력창의 참조를 지우고 @ 목록에서 다시 선택하세요."),
                    source: s.provider.rawValue, action: "확인")
                return
            }
            if access == .confirm {
                let response = Consent.ask(
                    startQuestion(s, model: model, tools: tools), source: s.provider.rawValue, action: "작업 시작")
                guard case .allow = response else { return }
            }
        }
        guard current.id == id, !current.active else { return }
        turn.access = access
        turn.started = Date()
        let prompt = s.prompt(for: turn, connected: tools != nil)
        modify(id) { session in
            session.mode = turn.mode
            session.turns.append(turn)
            if request == nil {
                session.draft = ""
                session.draftPhoto = nil
            }
        }
        guard save(id) else {
            modify(id) { $0 = s }
            return
        }
        if request == nil { draftReferences[id]?[s.mode] = nil }
        let client = ProviderClient()
        jobs[id] = client
        onCount?(jobs.count)
        let token = turn.id
        let provider = s.provider
        let source = provider.rawValue + " · " + s.title
        DispatchQueue.global(qos: .userInitiated).async {
            let capture = tools?.folder.flatMap { try? ProjectCapture(folder: $0) }
            let result = Result {
                try client.run(
                    provider: provider, choice: resolved, prompt: prompt, photo: photo, tools: tools,
                    ask: { question in
                        DispatchQueue.main.sync {
                            guard self.jobs[id] === client, self.index.all[id]?.turns.last?.stage != .cancelling else {
                                return .deny
                            }
                            return Consent.ask(question, source: source)
                        }
                    }
                ) { event in
                    DispatchQueue.main.async { self.ingest(event, id: id, turnID: token) }
                }
            }
            let previous = s.turns.compactMap(\.changes).filter {
                !$0.undone && $0.folder == tools?.folder?.resolvingSymlinksInPath().path
            }
            let report = try? capture?.finish(previousPaths: Set(previous.flatMap { $0.files.map(\.path) }))
            DispatchQueue.main.async {
                self.finish(result, id: id, turnID: token, report: report, references: selectedRefs, photo: photo)
            }
        }
    }
    private func ingest(_ e: ProviderEvent, id: UUID, turnID: UUID) {
        guard let last = sessions.first(where: { $0.id == id })?.turns.last, last.id == turnID, last.stage.active,
            last.stage != .cancelling
        else { return }
        switch e {
        case .subagentStarted(let info):
            startSubagent(info, rootID: id, turnID: turnID)
            return
        case .subagentUpdate(let key, let title, let prompt, let model, let effort, let remoteID):
            updateSubagent(
                key: key, rootID: id, turnID: turnID, title: title, prompt: prompt, model: model, effort: effort,
                remoteID: remoteID)
            return
        case .subagentEvent(let key, let inner):
            ingestSubagent(inner, key: key, rootID: id, turnID: turnID)
            return
        case .subagentFinished(let key, let state, let summary):
            finishSubagent(key: key, rootID: id, turnID: turnID, state: state, summary: summary)
            return
        default:
            break
        }
        var value = last
        if case .remote(let remote) = e, remote == value.remoteID { return }
        value.receive(e)
        modify(id) { $0.turns[$0.turns.count - 1] = value }
        schedule(id)
    }
    func displayModel(_ raw: String, provider: Provider) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if let models = catalogs[provider]?.models {
            if let exact = models.first(where: {
                $0.id.lowercased() == lower || $0.name.lowercased() == lower
            }) {
                return exact.pickerName
            }
            if provider == .claude,
                let matched = models.first(where: { lower.hasPrefix("claude-" + $0.id.lowercased()) })
            {
                return matched.pickerName
            }
        }
        if provider == .claude && lower.hasPrefix("claude-") {
            let parts = trimmed.dropFirst("claude-".count).split(separator: "-")
            if let family = parts.first {
                let version = parts.dropFirst().joined(separator: ".")
                return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
            }
        }
        return trimmed.replacingOccurrences(of: #"^(gpt|GPT)-([0-9.]+)-"#, with: "GPT-$2 ", options: .regularExpression)
    }

    private func startSubagent(_ info: SubagentInfo, rootID: UUID, turnID: UUID) {
        let ref = AgentRef(parentID: rootID, turnID: turnID, key: info.id)
        if let existingID = agentSessions[ref], let i = sessions.firstIndex(where: { $0.id == existingID }) {
            var s = sessions[i]
            if (s.customTitle == nil || s.customTitle == "하위 에이전트") && !info.title.isEmpty {
                s.customTitle = info.title
            }
            if !s.turns.isEmpty {
                var last = s.turns[s.turns.count - 1]
                if !last.stage.active {
                    last.stage = .waiting
                    last.completedAt = nil
                    last.error = nil
                }
                if !info.prompt.isEmpty && (last.question.isEmpty || last.question == "하위 에이전트") {
                    last.question = info.prompt
                }
                if !info.model.isEmpty { last.model = displayModel(info.model, provider: s.provider) }
                if !info.effort.isEmpty { last.effort = info.effort }
                s.turns[s.turns.count - 1] = last
            }
            s.changed = Date()
            sessions[i] = s
            schedule(existingID)
            return
        }
        guard let root = sessions.first(where: { $0.id == rootID }) else { return }
        let parentSessionID =
            info.parentID.flatMap { agentSessions[AgentRef(parentID: rootID, turnID: turnID, key: $0)] } ?? rootID
        var child = Conversation(root.provider, .chat)
        child.parentID = parentSessionID
        child.sourceID = turnID
        child.agentKey = info.id
        child.customTitle = info.title
        child.project = root.project
        let resolvedModel =
            info.model.isEmpty
            ? (root.turns.last?.model ?? "")
            : displayModel(info.model, provider: root.provider)
        var turn = Exchange(.chat, info.prompt.isEmpty ? info.title : info.prompt, model: resolvedModel)
        turn.effort = info.effort.isEmpty ? root.turns.last?.effort : info.effort
        turn.stage = .waiting
        turn.started = Date()
        turn.access = root.turns.last?.access
        child.turns = [turn]
        agentSessions[ref] = child.id
        sessions.append(child)
        folded.remove(parentSessionID.uuidString)
        save(child.id)
    }
    private func updateSubagent(
        key: String, rootID: UUID, turnID: UUID, title: String?, prompt: String?, model: String?, effort: String?,
        remoteID: String?
    ) {
        guard let childID = agentSessions[AgentRef(parentID: rootID, turnID: turnID, key: key)] else { return }
        modify(childID) { s in
            if let title, !title.isEmpty, s.customTitle == nil || s.customTitle == "하위 에이전트" {
                s.customTitle = title
            }
            guard !s.turns.isEmpty else { return }
            let lastIndex = s.turns.count - 1
            if let prompt, !prompt.isEmpty,
                s.turns[lastIndex].question.isEmpty || s.turns[lastIndex].question == "하위 에이전트"
                    || s.turns[lastIndex].question == s.customTitle
            {
                s.turns[lastIndex].question = prompt
            }
            if let model, !model.isEmpty { s.turns[lastIndex].model = displayModel(model, provider: s.provider) }
            if let effort, !effort.isEmpty { s.turns[lastIndex].effort = effort }
            if let remoteID, !remoteID.isEmpty { s.turns[lastIndex].remoteID = remoteID }
        }
        schedule(childID)
    }
    private func ingestSubagent(_ event: ProviderEvent, key: String, rootID: UUID, turnID: UUID) {
        let ref = AgentRef(parentID: rootID, turnID: turnID, key: key)
        if agentSessions[ref] == nil {
            startSubagent(SubagentInfo(id: key, title: "하위 에이전트"), rootID: rootID, turnID: turnID)
        }
        guard let childID = agentSessions[ref],
            let last = sessions.first(where: { $0.id == childID })?.turns.last, last.stage.active
        else { return }
        var value = last
        if case .remote(let remote) = event, remote == value.remoteID { return }
        value.receive(event)
        modify(childID) { $0.turns[$0.turns.count - 1] = value }
        schedule(childID)
    }
    private func finishSubagent(key: String, rootID: UUID, turnID: UUID, state: SubagentState, summary: String?) {
        guard let childID = agentSessions[AgentRef(parentID: rootID, turnID: turnID, key: key)],
            var last = sessions.first(where: { $0.id == childID })?.turns.last
        else { return }
        let cleanSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.stage.active {
            if state == .done, let text = cleanSummary, !text.isEmpty, last.reply.isEmpty {
                last.reply = text
                modify(childID) { $0.turns[$0.turns.count - 1] = last }
                save(childID)
            }
            return
        }
        last.completedAt = Date()
        last.runningActivity = nil
        switch state {
        case .done:
            let finalText =
                last.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (cleanSummary ?? "") : last.reply
            if !finalText.isEmpty {
                last.finish(finalText)
            } else {
                last.stage = .done
            }
        case .failed:
            last.stage = .failed
            if let text = cleanSummary, !text.isEmpty {
                if last.reply.isEmpty { last.reply = text } else { last.error = text }
            }
            if last.error == nil { last.error = "하위 에이전트 작업을 마치지 못했습니다." }
        case .stopped:
            last.stage = .stopped
            if let text = cleanSummary, !text.isEmpty, last.reply.isEmpty { last.reply = text }
        case .running:
            last.stage = .waiting
            last.completedAt = nil
        }
        modify(childID) { $0.turns[$0.turns.count - 1] = last }
        save(childID)
    }
    private func finalizeSubagents(rootID: UUID, turnID: UUID, parentStage: Stage) {
        let matching = agentSessions.keys.filter { $0.parentID == rootID && $0.turnID == turnID }
        for ref in matching {
            guard let childID = agentSessions.removeValue(forKey: ref),
                var last = sessions.first(where: { $0.id == childID })?.turns.last, last.stage.active
            else { continue }
            last.completedAt = Date()
            last.runningActivity = nil
            switch parentStage {
            case .done:
                let text = last.reply.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { last.finish(text) } else { last.stage = .done }
            case .stopped:
                last.stage = .stopped
            case .uncertain:
                last.stage = .uncertain
                if last.error == nil { last.error = "상위 세션의 연결이 끊겨 결과를 확인할 수 없습니다." }
            default:
                last.stage = .failed
                if last.error == nil { last.error = "상위 세션이 종료되어 하위 작업이 중단되었습니다." }
            }
            modify(childID) { $0.turns[$0.turns.count - 1] = last }
            save(childID)
        }
    }
    private func finish(
        _ result: Result<String, Error>, id: UUID, turnID: UUID, report: TurnChanges? = nil,
        references: [PromptReference] = [], photo: Data? = nil
    ) {
        jobs[id] = nil
        onCount?(jobs.count)
        guard var last = sessions.first(where: { $0.id == id })?.turns.last, last.id == turnID else { return }
        if let report { last.changes = report.including(provider: last.changes) }
        last.completedAt = Date()
        switch result {
        case .success(let text): last.finish(text)
        case .failure(let error):
            let e = error as? ConnectionError ?? .failed
            last.stage =
                e == .stopped
                ? .stopped : ([ConnectionError.timeout, .disconnected].contains(e) ? .uncertain : .failed)
            last.error = e.localizedDescription
        }
        modify(id) { s in
            s.turns[s.turns.count - 1] = last
            s.unread = selected != id
            if last.stage != .done && s.draft.isEmpty && s.draftPhoto == nil {
                s.draftPhoto = photo
                s.draft = last.question
                draftReferences[id, default: [:]][last.mode] = references
            }
        }
        save(id)
        finalizeSubagents(rootID: id, turnID: turnID, parentStage: last.stage)
        if notifications && (!visible || selected != id) {
            let notice = UNMutableNotificationContent()
            notice.title = "AI 작업 패널"
            notice.body = "\(last.mode.rawValue) · \(last.stage.rawValue)"
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: turnID.uuidString, content: notice, trigger: nil))
        }
    }
    func stop(_ target: UUID? = nil) {
        let id = target ?? selected
        guard let client = jobs[id], index.all[id]?.active == true else { return }
        modify(id) { $0.turns[$0.turns.count - 1].stage = .cancelling }
        client.stop()
    }
    func saveSteps(_ list: [Step], turnID: UUID, confirm: Bool) {
        guard !index.archived(selected), let i = current.turns.firstIndex(where: { $0.id == turnID }),
            Step.validate(list) == nil
        else { return }
        modify(selected) {
            $0.turns[i].steps = list
            $0.turns[i].confirmed = confirm
        }
        save(selected)
    }
    func export(_ turn: Exchange) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = turn.mode.rawValue + ".md"
        if panel.runModal() == .OK, let url = panel.url {
            do { try turn.markdown.write(to: url, atomically: true, encoding: .utf8) } catch {
                status = "저장하지 못했습니다. 다른 폴더를 선택해 주세요."
            }
        }
    }
    func shutdown() {
        toolJobs.values.forEach { $0.stop() }
        jobs.values.forEach { $0.stop() }
        authProcesses.values.filter(\.isRunning).forEach { $0.terminate() }
        authOutputs.values.forEach {
            $0.fileHandleForReading.readabilityHandler = nil
            try? $0.fileHandleForReading.close()
        }
        authOutputs.removeAll()
        authInputs.values.forEach { try? $0.fileHandleForWriting.close() }
        authInputs.removeAll()
        for id in Set(pending.keys).union(jobs.keys).union(agentSessions.values) { save(id) }
    }
}

extension Workspace {
    func branch(_ turn: Exchange, worktree: Bool) {
        guard let fork = current.branch(through: turn.id) else { return }
        if !worktree {
            if persist([fork]) {
                select(fork.id)
                refocus()
            }
            return
        }
        var project = workingFolder(current)
        if project == nil {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.message = "여기까지의 대화를 가져올 Git 프로젝트를 선택하세요."
            guard panel.runModal() == .OK else { return }
            project = panel.url
        }
        guard let project else { return }
        let saved = turn.changes
        let hasSnapshot =
            saved?.head != nil && saved?.folder == project.resolvingSymlinksInPath().path && saved?.incomplete == false
        if !hasSnapshot {
            let alert = NSAlert()
            alert.messageText = "현재 커밋에서 워크트리를 만들까요?"
            alert.informativeText =
                "이 답변의 파일 상태를 온전히 저장하지 못했습니다. 선택한 답변까지의 대화와 \(project.lastPathComponent)의 현재 HEAD만 가져옵니다. 커밋하지 않은 변경은 제외됩니다."
            alert.addButton(withTitle: "워크트리 만들기")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let source = selected
        let thread = fork
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> URL in
                let snapshot = try (hasSnapshot ? saved : nil) ?? TurnChanges.currentHead(in: project)
                return try snapshot.worktree(in: project)
            }
            DispatchQueue.main.async {
                switch result {
                case .failure(let error):
                    self.status = "워크트리를 만들지 못했습니다. " + error.localizedDescription
                case .success(let url):
                    var copy = thread
                    let group = SessionGroup(
                        project.lastPathComponent + " · " + String(copy.id.uuidString.prefix(6)), path: url.path)
                    copy.project = group.name
                    if self.persist([copy], groups: [group] + self.groups) {
                        self.revealGroup(group.name)
                        if self.selected == source {
                            self.select(copy.id)
                            self.refocus()
                        }
                    } else {
                        self.status = "워크트리를 만들었지만 대화를 저장하지 못했습니다. " + url.path
                    }
                }
            }
        }
    }

    func undo(_ turn: Exchange) {
        guard !current.active, let changes = turn.changes, changes.canUndo, let folder = workingFolder(current) else {
            return
        }
        let source = selected
        let alert = NSAlert()
        alert.messageText = "파일 \(changes.files.count)개의 변경을 취소할까요?"
        alert.informativeText =
            "작업 시간 중 같은 파일에 직접 한 수정도 포함될 수 있습니다. 아래 파일을 확인해 주세요.\n\n"
            + changes.files.map(\.path).joined(separator: "\n")
        alert.addButton(withTitle: "돌아가기")
        alert.addButton(withTitle: "변경 취소")
        guard alert.runModal() == .alertSecondButtonReturn, source == selected, !current.active else { return }
        do {
            try changes.undo(in: folder)
            edit([source]) { session in
                guard let i = session.turns.firstIndex(where: { $0.id == turn.id }) else { return }
                session.turns[i].changes?.undone = true
                session.turns[i].changes?.canUndo = false
            }
        } catch { status = error.localizedDescription }
    }
}
