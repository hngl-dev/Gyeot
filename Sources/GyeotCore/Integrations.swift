import Foundation

public enum ToolAccess: String, Codable, CaseIterable, Sendable {
    case confirm = "시작 전 확인"
    case automatic = "나 대신 승인"
    case full = "전체 액세스"
    case text = "텍스트만"

    public static let levels: [Self] = [.confirm, .automatic, .full]
    public var title: String { self == .confirm ? "승인 요청" : rawValue }
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        if value == "기존 권한 사용" {
            self = .confirm
            return
        }
        guard let choice = Self(rawValue: value) else { throw ConnectionError.policy }
        self = choice
    }
    public var symbol: String {
        switch self {
        case .confirm: "hand.raised"
        case .automatic: "shield.lefthalf.filled"
        case .full: "exclamationmark.shield"
        case .text: "text.bubble"
        }
    }
}

public enum IntegrationKind: String, CaseIterable, Sendable {
    case mcp = "MCP"
    case app = "연결 앱"
    case plugin = "플러그인"
    case skill = "스킬·명령"
    case agent = "에이전트"
    public var symbol: String {
        switch self {
        case .app: "square.grid.2x2"
        case .mcp: "point.3.connected.trianglepath.dotted"
        case .plugin: "puzzlepiece.extension"
        case .skill: "wand.and.stars"
        case .agent: "person.2"
        }
    }
}

public struct Integration: Identifiable, Equatable, Sendable {
    public let kind: IntegrationKind
    public let name, key, status: String
    public let summary: String
    public let configured: Bool
    public let enabled: Bool
    public let count: Int?
    public var id: String { kind.rawValue + "/" + key }
    public init(
        _ kind: IntegrationKind, _ name: String, key: String? = nil,
        status: String = "등록됨", enabled: Bool = true, count: Int? = nil, configured: Bool = true, summary: String = ""
    ) {
        self.summary = summary
        self.kind = kind
        self.name = name
        self.key = key ?? name
        self.status = status
        self.enabled = enabled
        self.configured = configured
        self.count = count
    }

    public func canMute(_ p: Provider) -> Bool {
        if p == .claude { return kind == .app || kind == .mcp }
        guard p == .codex else { return false }
        return kind == .app || (kind == .plugin && Self.simpleName(key.replacingOccurrences(of: "@", with: "")))
            || (kind == .mcp && configured && Self.simpleName(key))
    }
    static func simpleName(_ s: String) -> Bool {
        !s.isEmpty && s.range(of: "[^a-zA-Z0-9_-]", options: .regularExpression) == nil
    }
    public var shareable: Bool {
        enabled
            && ((kind == .app && (count ?? 0) > 0)
                || (kind == .mcp && Self.simpleName(key) && key != "codex_apps" && (count ?? 0) > 0))
    }
}

public struct SharedConnection: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public let server: String
    public let connector: String?
    public let url: String?
    public var targets: Set<Provider>
    public var alias: String {
        "panel_" + id.uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    }
    public var fromCodex: Bool { url == nil }
    public init?(source: Integration) {
        guard source.shareable else { return nil }
        id = UUID()
        title = source.name
        server = source.kind == .app ? "codex_apps" : source.key
        connector = source.kind == .app ? source.key : nil
        url = nil
        targets = []
    }
    public init?(title: String, address: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64, Self.validAddress(address) else { return nil }
        self.title = name
        self.id = UUID()
        self.url = address
        self.server = ""
        self.connector = nil
        self.targets = []
    }
    public static func validAddress(_ address: String) -> Bool {
        guard let u = URLComponents(string: address), let host = u.host, !host.isEmpty, u.url != nil,
            u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
            !address.contains(where: { $0.isWhitespace || $0.isNewline })
        else { return false }
        return u.scheme == "https" || (u.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
    }
    public var valid: Bool {
        if let url { return Self.validAddress(url) && connector == nil && server == "" }
        return Integration.simpleName(server)
            && (server == "codex_apps" ? !(connector ?? "").isEmpty : connector == nil)
    }
    public var sourceID: String {
        if let connector { return IntegrationKind.app.rawValue + "/" + connector }
        return IntegrationKind.mcp.rawValue + "/" + server
    }
    func descriptor(for provider: Provider, executable: String) throws -> Obj {
        guard valid, targets.contains(provider), provider != .codex else { throw ConnectionError.policy }
        let acp = provider.usesACP
        var r: Obj
        if let url {
            r = ["type": "http", "url": url]
            if acp { r["headers"] = [Obj]() }
        } else {
            r = ["command": executable, "args": ["--panel-mcp", id.uuidString, provider.executable]]
            if acp { r["env"] = [Obj]() } else { r["type"] = "stdio" }
        }
        if acp { r["name"] = alias }
        return r
    }
}

public struct ToolPreferences: Codable, Equatable, Sendable {
    public var access: ToolAccess = .confirm
    public var muted: Set<String> = []
    public init() {}
}
public struct ToolSettings: Codable, Equatable, Sendable {
    public var profiles = [Provider: ToolPreferences]()
    public var shared = [SharedConnection]()
    public init() {}
    public static let key = "integrations.v1"
    public subscript(_ p: Provider) -> ToolPreferences {
        get { profiles[p] ?? ToolPreferences() }
        set { profiles[p] = newValue }
    }
    public static func load(_ prefs: UserDefaults) -> Self {
        guard let data = prefs.data(forKey: key) else { return Self() }
        if let settings = try? JSONDecoder().decode(Self.self, from: data) { return settings }
        var safe = Self()
        for p in Provider.allCases { safe[p].access = .text }
        return safe
    }
    public func active(_ p: Provider, codexAvailable: Bool) -> [SharedConnection] {
        guard self[p].access != .text else { return [] }
        return shared.filter { link in
            link.valid && link.targets.contains(p)
                && (!link.fromCodex
                    || (p != .codex && codexAvailable && self[.codex].access != .text
                        && !self[.codex].muted.contains(link.sourceID)))
        }
    }
}

public struct ToolRun: Sendable {
    public let access: ToolAccess
    public let folder: URL?
    public let muted: Set<String>
    public let shared: [SharedConnection]
    public let references: [PromptReference]
    public init(
        folder: URL? = nil, muted: Set<String> = [], shared: [SharedConnection] = [],
        references: [PromptReference] = [],
        access: ToolAccess = .confirm
    ) {
        self.access = access
        self.references = references
        self.folder = folder
        self.muted = muted
        self.shared = shared
    }
    public func validate() throws {
        guard access != .text else { throw ConnectionError.policy }
        if let folder {
            var isDir: ObjCBool = false
            guard folder.isFileURL, FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir),
                isDir.boolValue,
                FileManager.default.isReadableFile(atPath: folder.path)
            else { throw ConnectionError.folder }
        }
        guard shared.allSatisfy(\.valid) else { throw ConnectionError.policy }
    }
    func keys(_ kind: IntegrationKind) -> [String] {
        let prefix = kind.rawValue + "/"
        return muted.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }.sorted()
    }
    var helperScope: [String] { access == .full ? [String(ProcessInfo.processInfo.processIdentifier)] : [] }
    func authorize(_ question: ToolQuestion, ask: ToolAsk) -> ToolReply {
        if access == .full && !question.input && question.choices.isEmpty { return .allow("") }
        return ask(question)
    }
    func descriptors(_ p: Provider) throws -> [Obj] {
        guard let exec = Bundle.main.executableURL?.path else { throw ConnectionError.missing }
        var result = try shared.map { link in
            var definition = try link.descriptor(for: p, executable: exec)
            if let args = definition["args"] as? [String] { definition["args"] = args + helperScope }
            return definition
        }
        if !desktop.isEmpty {
            var m: Obj = ["command": exec, "args": try desktopArgs(p)]
            if p.usesACP {
                m["name"] = "panel_mac"
                m["env"] = [Obj]()
            } else {
                m["type"] = "stdio"
            }
            result.append(m)
        }
        return result
    }
    func codexArgs() throws -> [String] {
        var args = ["app-server", "--stdio"]
        func quoted(_ text: String) throws -> String {
            String(decoding: try JSONEncoder().encode(text), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        }
        if !desktop.isEmpty {
            guard let exec = Bundle.main.executableURL?.path else { throw ConnectionError.missing }
            let arguments = try desktopArgs(.codex).map { try quoted($0) }.joined(separator: ",")
            args += [
                "-c", "mcp_servers.panel_mac.command=" + (try quoted(exec)), "-c",
                "mcp_servers.panel_mac.args=[" + arguments + "]",
            ]
        }
        for (kind, name) in [(IntegrationKind.mcp, "mcp_servers"), (.app, "apps"), (.plugin, "plugins")] {
            for key in keys(kind) {
                guard Integration.simpleName(kind == .plugin ? key.replacingOccurrences(of: "@", with: "") : key) else {
                    throw ConnectionError.policy
                }
                args += ["-c", name + "." + key + ".enabled=false"]
            }
        }
        for link in shared {
            guard link.targets.contains(.codex), let url = link.url, link.valid else { throw ConnectionError.policy }
            args += ["-c", "mcp_servers." + link.alias + ".url=" + (try quoted(url))]
        }
        return args
    }
    var codexPermissions: Obj {
        [
            "approvalPolicy": access == .full ? "never" : "on-request",
            "approvalsReviewer": access == .automatic ? "auto_review" : "user",
            "sandbox": access == .full ? "danger-full-access" : (folder == nil ? "read-only" : "workspace-write"),
        ]
    }
    var agyArgs: [String] {
        ["acp", "--stdio", "--disable-telemetry"] + (access == .full ? ["--dangerously-skip-permissions"] : [])
    }

    func grokArgs(_ choice: Choice) -> [String] {
        var args = ["agent", "--no-leader", "-m", choice.model]
        if !choice.effort.isEmpty { args += ["--effort", choice.effort] }
        if access == .full { args += ["--always-approve"] }
        args.append("stdio")
        return args
    }

    func claudeArgs(_ choice: Choice, config: URL?) -> [String] {
        var args = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--permission-mode", access == .full ? "bypassPermissions" : (access == .automatic ? "auto" : "manual"),
            "--permission-prompt-tool", "stdio", "--include-partial-messages",
            "--no-session-persistence", "--model", choice.model,
        ]
        if !choice.effort.isEmpty { args += ["--effort", choice.effort] }
        if let config { args += ["--mcp-config", config.path] }
        for server in keys(.mcp) + keys(.app) {
            args += [
                "--disallowedTools",
                "mcp__" + server.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression),
            ]
        }
        return args
    }
    public func instructions(_ prompt: String) -> String {
        if shared.isEmpty { return prompt }
        let sources = shared.map { $0.alias + " = " + $0.title }.joined(separator: "\n")
        return prompt + "\n\n공용 연결 이름과 MCP 식별자\n" + sources
    }
}

public struct ToolQuestion: Sendable {
    public let title, details: String
    public var choices: [String] = []
    public var input: Bool = false
    public init(_ title: String, _ details: String, choices: [String] = [], input: Bool = false) {
        self.title = title
        self.details = details
        self.choices = choices
        self.input = input
    }
}
public enum ToolReply: Equatable, Sendable {
    case deny
    case allow(String)
    var allowed: Bool {
        if case .allow = self { return true }
        return false
    }
    var text: String {
        if case .allow(let answer) = self { return answer }
        return ""
    }
}
public typealias ToolAsk = (ToolQuestion) -> ToolReply
