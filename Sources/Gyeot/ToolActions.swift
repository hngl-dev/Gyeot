import AppKit
import GyeotCore
import SwiftUI

extension Workspace {
    func workingFolder(_ conversation: Conversation) -> URL? {
        guard let project = conversation.project,
            let path = groups.first(where: { !$0.section && $0.name == project })?.path, !path.isEmpty
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    func runTools(_ session: Conversation, references: [PromptReference] = []) -> ToolRun {
        let provider = session.provider
        return ToolRun(
            folder: workingFolder(session), muted: toolSettings[provider].muted,
            shared: toolSettings.active(provider, codexAvailable: !disabled.contains(.codex)), references: references,
            access: toolSettings[provider].access)
    }
    func startQuestion(_ session: Conversation, model: Model, tools: ToolRun) -> ToolQuestion {
        let path = tools.folder?.path ?? "임시 폴더 · 프로젝트 미선택"
        let hasSkill = tools.references.contains {
            if case .skill = $0 { return true }
            return false
        }
        let skillNote = hasSkill ? "선택한 스킬의 지침과 파일 경로도 전달될 수 있습니다. " : ""
        let shared = tools.shared.map(\.title).joined(separator: ", ")
        let refs = tools.references.map { ref in
            switch ref {
            case .desktop(let app): return ref.token + " (Mac · " + app.bundle + ")"
            case .skill(let skill): return ref.token + " (" + (skill.path ?? skill.origin) + ")"
            case .app: return ref.token + " (연결 앱)"
            case .server(_, _, _, let shared): return ref.token + (shared ? " (공용 연결)" : " (MCP)")
            }
        }.joined(separator: "\n")
        let selected = refs.isEmpty ? "" : "\n선택한 참조   " + refs
        let note = shared.isEmpty ? "" : "\n공용 연결   " + shared
        return ToolQuestion(
            "연결한 도구로 시작할까요?",
            "\(model.name)   ·   \(session.mode.rawValue)\n\(path)\(note)\(selected)\n\n공식 도구의 기존 로그인과 권한을 사용합니다. \(skillNote)프로젝트 지침과 파일이 모델에 전달될 수 있고 이미 허용한 작업, 명령과 훅은 바로 실행될 수 있습니다. 추가 승인이 필요하면 다시 묻습니다."
        )
    }
    func openTools(_ p: Provider, shared: Bool = false) {
        toolProvider = p
        settingsTab = .tools
        showShared = shared
        onPreferences?()
        if !shared && toolSettings[p].access != .text { loadTools(p) }
    }
    func loadTools(_ p: Provider, force: Bool = false) {
        let folder = workingFolder(current)
        let key = folder?.path ?? ""
        guard !disabled.contains(p), toolSettings[p].access != .text else { return }
        if toolFolders[p] != key {
            toolJobs[p]?.stop()
            toolJobs[p] = nil
            integrationLists[p] = nil
            checkingTools.remove(p)
        }
        guard !checkingTools.contains(p), force || integrationLists[p] == nil else { return }
        toolFolders[p] = key
        checkingTools.insert(p)
        toolIssues[p] = nil
        let job = ProviderClient()
        toolJobs[p] = job
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try job.integrations(p, folder: folder) }
            }.value
            guard toolJobs[p] === job else { return }
            toolJobs[p] = nil
            checkingTools.remove(p)
            switch result {
            case .success(let list):
                integrationLists[p] = list
                if !list.warnings.isEmpty { toolIssues[p] = list.warnings.joined(separator: ", ") + " 목록을 확인하지 못했습니다." }
            case .failure(let error):
                integrationLists[p] = nil
                toolIssues[p] = error.localizedDescription
            }
        }
    }

    func changeToolAccess(_ access: ToolAccess, provider: Provider) {
        guard toolSettings[provider].access != access else { return }
        toolSettings[provider].access = access
    }

    func attachFolder() {
        let original = current
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "연결 모드에서 이 폴더의 지침과 파일을 사용합니다. 현재 대화를 해당 프로젝트로 옮깁니다."
        panel.prompt = "작업 폴더 연결"
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL, original.id == selected else { return }
        if let existing = groups.first(where: { $0.path == url.path && !$0.section }) {
            _ = move([selected], to: existing.name)
        } else {
            let title = url.lastPathComponent
            var name = title
            var n = 2
            while groups.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                name = title + " " + String(n)
                n += 1
            }
            _ = updateGroup(SessionGroup(name, path: url.path), moving: [selected])
        }
    }
    func chooseSkill(_ item: Integration, provider p: Provider) {
        if current.provider != p { new(p) }
        guard !current.active else { return }
        let name = item.kind == .agent ? "@" + item.name : "$" + item.name
        if item.kind == .skill {
            let native = p == .codex && item.key != item.name
            bind(
                .skill(SkillTarget(item.name, origin: p.rawValue, path: native ? item.key : nil, codexNative: native)),
                id: selected, mode: current.mode)
        }
        updateDraft(name + " " + current.draft, in: selected, mode: current.mode)
        refocus()
        onPanel?()
    }
    func openApplication(_ p: Provider, ide: Bool = false) {
        let identifiers: [String]
        switch p {
        case .codex: identifiers = ["com.openai.codex"]
        case .claude: identifiers = ["com.anthropic.claudefordesktop"]
        case .agy: identifiers = [ide ? "com.google.antigravity-ide" : "com.google.antigravity"]
        case .grok: identifiers = []
        case .cursor: identifiers = ["com.todesktop.230313mzl4w4u92"]
        }
        guard let url = identifiers.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first
        else {
            toolIssues[p] = p == .grok ? "Grok은 CLI로 실행할 수 있습니다." : "이 Mac에서 원래 앱을 찾지 못했습니다."
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { _, error in
            if error != nil { DispatchQueue.main.async { self.toolIssues[p] = "원래 앱을 열 수 없습니다." } }
        }
        if (ide || p == .cursor), let folder = workingFolder(current) {
            NSWorkspace.shared.open([folder], withApplicationAt: url, configuration: config, completionHandler: done)
        } else {
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: done)
        }
    }

    func openTerminal(_ p: Provider) {
        let base = workingFolder(current)
        guard let binary = ProviderClient.binary(p),
            let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else {
            toolIssues[p] = "공식 CLI 또는 터미널을 찾지 못했습니다."
            return
        }
        do {
            try ToolRun(folder: base).validate()
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(
                "panel-cli-" + UUID().uuidString + ".command")
            func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
            var args = [binary.path]
            let c = choice(for: p)
            if let model = catalogs[p]?.models.first(where: { $0.id == c.model }), let resolved = try? model.resolved(c)
            {
                if !(p == .cursor && resolved.model == "default[]") {
                    args += ["--model", resolved.model]
                }
                if (p == .claude || p == .grok) && !resolved.effort.isEmpty { args += ["--effort", resolved.effort] }
                if p == .codex {
                    if !resolved.effort.isEmpty { args += ["-c", "model_reasoning_effort=" + resolved.effort] }
                    if let tier = resolved.serviceTier { args += ["-c", "service_tier=" + tier] }
                }
            }
            let folder = base ?? FileManager.default.homeDirectoryForCurrentUser
            let command =
                "#!/bin/zsh\n/bin/rm -f -- \"$0\"\ncd -- " + quote(folder.path) + " || exit 1\nexec "
                + args.map(quote).joined(separator: " ") + "\n"
            try Data(command.utf8).write(to: path, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
            NSWorkspace.shared.open([path], withApplicationAt: terminal, configuration: .init()) {
                [weak self] _, error in
                if error != nil {
                    try? FileManager.default.removeItem(at: path)
                    DispatchQueue.main.async { self?.toolIssues[p] = "터미널에서 CLI를 열 수 없습니다." }
                }
            }
        } catch { toolIssues[p] = "CLI를 열기 전에 폴더 경로와 권한을 확인하세요." }
    }
}

@MainActor enum Consent {
    static func ask(
        _ question: ToolQuestion, source: String, action: String = "이번만 허용",
        focusOnApproval: NSRunningApplication? = nil
    ) -> ToolReply {
        let previous = NSWorkspace.shared.frontmostApplication
        var result = ToolReply.deny
        let window = NSPanel(
            contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = question.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 700
        let view = ConsentView(
            question: question, source: source, action: action, maxHeight: max(170, min(screenHeight - 270, 410))
        ) { reply in
            result = reply
            NSApp.stopModal()
        }
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        NSApp.activate()
        NSApp.runModal(for: window)
        window.orderOut(nil)
        if case .allow = result, let focusOnApproval {
            focusOnApproval.activate(options: [])
        } else if previous?.processIdentifier != getpid() {
            previous?.activate(options: [])
        }
        return result
    }
}
private struct ConsentView: View {
    let question: ToolQuestion
    let source, action: String
    let maxHeight: CGFloat
    let complete: (ToolReply) -> Void
    @State private var input = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Label(source, systemImage: "hand.raised").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Text(question.title).font(.title2.bold()).lineLimit(3)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(question.details).font(.body).textSelection(.enabled).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { _, option in
                        Button {
                            input = option
                        } label: {
                            Label(option, systemImage: input == option ? "checkmark.circle.fill" : "circle").frame(
                                maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain).controlHover()
                    }
                }.padding(14)
            }.frame(height: min(maxHeight, question.details.count > 450 || !question.choices.isEmpty ? 300 : 170))
                .background(.quaternary.opacity(0.44), in: .rect(cornerRadius: 14))
            if question.input { TextField("답변 입력", text: $input).textFieldStyle(.roundedBorder) }
            HStack {
                Spacer()
                Button("거절") { complete(.deny) }.keyboardShortcut(.cancelAction).buttonStyle(.glass).controlHover(
                    .capsule)
                Button(question.input ? "답변 보내기" : action) { complete(.allow(input)) }.controlHover(.capsule)
                    .disabled(question.input && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .buttonStyle(.glassProminent)
            }.controlSize(.large)
        }.padding(24).frame(width: 478).background(.regularMaterial)
    }
}

extension Workspace {
    func originalSwitch(_ item: Integration, _ p: Provider) {
        let action = item.enabled ? "끄기" : "켜기"
        guard
            case .allow = Consent.ask(
                ToolQuestion(
                    item.name + " " + action,
                    "이 제공자는 이 항목을 실제 CLI 설정에서 변경합니다. 패널뿐 아니라 \(p.rawValue)에서 새로 시작하는 작업에도 적용됩니다."), source: p.rawValue,
                action: "원본에서 " + action)
        else { return }
        checkingTools.insert(p)
        Task {
            let success = await Task.detached(priority: .utility) {
                do {
                    try ProviderClient().setOriginal(item, p)
                    return true
                } catch { return false }
            }.value
            checkingTools.remove(p)
            if success { loadTools(p, force: true) } else { toolIssues[p] = "원래 도구에서 설정을 변경하지 못했습니다." }
        }
    }
}
