import Darwin
import Foundation

typealias Obj = [String: Any]
public struct Choice: Equatable, Codable, Sendable {
    public var model, effort: String
    public var serviceTier: String?
    public init(_ model: String = "", _ effort: String = "", serviceTier: String? = nil) {
        self.model = model
        self.effort = effort
        self.serviceTier = serviceTier
    }
}
public struct Model: Identifiable, Equatable, Sendable {
    public let id, name: String
    public let levels: [String]
    public var variants: [String: String] = [:]
    public private(set) var defaultEffort: String?
    public private(set) var recommended = false
    public private(set) var fastTier: String?
    public private(set) var speedLabel: String?
    private var inheritedFast = false
    public init(_ id: String, _ name: String, _ levels: [String]) {
        self.id = id
        self.name = name
        self.levels = levels
    }
    static func codex(_ item: Obj, configuredEffort: String? = nil, configuredTier: String? = nil) -> Model? {
        guard let id = item["model"] as? String, item["hidden"] as? Bool != true else { return nil }
        let options = (item["supportedReasoningEfforts"] as? [Obj] ?? []).compactMap {
            $0["reasoningEffort"] as? String
        }
        var model = Model(id, item["displayName"] as? String ?? id, options)
        model.recommended = item["isDefault"] as? Bool == true
        if let effort = configuredEffort ?? item["defaultReasoningEffort"] as? String, options.contains(effort) {
            model.defaultEffort = effort
        }
        guard id.lowercased().hasPrefix("gpt-") else { return model }
        let tiers = item["serviceTiers"] as? [Obj] ?? []
        if let fast = tiers.first(where: { $0["id"] as? String == "priority" || $0["id"] as? String == "fast" }) {
            model.fastTier = fast["id"] as? String
            if let text = fast["description"] as? String,
                let range = text.range(of: #"[0-9]+(\.[0-9]+)?(?=x speed)"#, options: .regularExpression)
            {
                model.speedLabel = String(text[range]) + "배 속도"
            }
        } else if tiers.isEmpty, (item["additionalSpeedTiers"] as? [String])?.contains("fast") == true {
            model.fastTier = "priority"
        }
        let tier = configuredTier ?? item["defaultServiceTier"] as? String
        model.inheritedFast = tier == "priority" || tier == "fast"
        return model
    }

    public func fastEnabled(for choice: Choice) -> Bool {
        guard let fastTier, choice.model == id else { return false }
        if let tier = choice.serviceTier { return tier == fastTier }
        return inheritedFast
    }

    public func displayedEffort(for choice: Choice) -> String {
        choice.effort.isEmpty ? defaultEffort ?? "" : choice.effort
    }

    public var initialChoice: Choice {
        Choice(id, variants.isEmpty ? "" : levels.first ?? "")
    }
    public var effortStops: [String] {
        guard !levels.isEmpty else { return [] }
        return variants.isEmpty && defaultEffort == nil ? [""] + levels : levels
    }
    public static func google(_ output: String) -> [Model] {
        var rows = [Model]()
        for row in output.split(whereSeparator: \.isNewline) {
            let cols = row.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard cols.count == 2 else { continue }
            let raw = String(cols[0])
            let label = String(cols[1]).trimmingCharacters(in: .whitespaces)
            guard raw.range(of: "^[a-z0-9]+[-a-z0-9._]+$", options: .regularExpression) != nil else { continue }
            let levels = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
            if let level = levels.first(where: { raw.hasSuffix("-" + $0) }) {
                let key = String(raw.dropLast(level.count + 1))
                var model =
                    rows.first(where: { $0.id == key })
                    ?? Model(key, label.components(separatedBy: " (").first ?? key, [])
                model.variants[level] = raw
                var result = Model(key, model.name, levels.filter { model.variants[$0] != nil })
                result.variants = model.variants
                if let i = rows.firstIndex(where: { $0.id == key }) { rows[i] = result } else { rows.append(result) }
            } else if !rows.contains(where: { $0.id == raw }) {
                rows.append(Model(raw, label, []))
            }
        }
        return rows
    }
    public func resolved(_ choice: Choice) throws -> Choice {
        guard choice.model == id, choice.effort.isEmpty || levels.contains(choice.effort) else {
            throw ConnectionError.unsupported
        }
        if let tier = choice.serviceTier {
            guard let fastTier, tier == fastTier || tier == "default" else { throw ConnectionError.unsupported }
        }
        if variants.isEmpty { return choice }
        guard let raw = variants[choice.effort] else { throw ConnectionError.unsupported }
        return Choice(raw, choice.effort)
    }
}
public enum ConnectionError: Error, LocalizedError {
    case imageUnavailable
    case missing, login, quota, unsupported, policy, disconnected, timeout, stopped, failed, folder, denied, reference
    public var errorDescription: String? {
        switch self {
        case .imageUnavailable: "이 연결에서는 사진을 보낼 수 없습니다. 사진을 제거하거나 이미지 입력을 지원하는 연결을 선택해 주세요."
        case .reference: "참조한 앱이나 스킬을 사용할 수 없습니다. 다시 선택해 주세요."
        case .folder: "작업 폴더를 열 수 없습니다. 프로젝트 폴더를 다시 선택해 주세요."
        case .denied: "작업 요청을 허용하지 않았습니다."
        case .missing: "공식 도구를 설치한 뒤 다시 확인해 주세요."
        case .login: "로그인이 필요합니다. 설정에서 다시 연결해 주세요."
        case .quota: "사용 한도에 도달했습니다. 한도가 돌아온 뒤 다시 보내세요."
        case .unsupported: "이 모델이나 추론 단계를 사용할 수 없습니다. 모델 목록을 새로고침해 주세요."
        case .policy: "도구 제한을 확인할 수 없습니다. 공식 CLI와 설정을 확인해 주세요."
        case .disconnected: "연결이 끊겨 결과를 확인할 수 없습니다. 기존 요청을 확인해 주세요."
        case .timeout: "응답 시간이 길어졌습니다. 연결과 요청 상태를 확인해 주세요."
        case .stopped: "이 Mac에서 응답 수신을 중지했습니다."
        case .failed: "요청을 마치지 못했습니다. 연결과 모델 설정을 확인해 주세요."
        }
    }
    public static func classify(_ message: String) -> Self {
        let s = message.lowercased()
        if [
            "quota", "usage limit", "rate_limit", "rate limit", "resource_exhausted", "429", "out of credits",
            "capacity", "hit your limit",
        ].contains(where: s.contains) {
            return .quota
        }
        if ["sign in", "login", "authenticat", "not logged", "401", "unauthorized", "token expired", "/login"].contains(
            where: s.contains)
        {
            return .login
        }
        if ["model", "effort", "unsupported"].contains(where: s.contains) { return .unsupported }
        if ["network", "connection", "stream disconnected", "timed out"].contains(where: s.contains) {
            return .disconnected
        }
        return .failed
    }
}
public enum ProviderEvent: Sendable {
    case waiting
    case text(String)
    case summary(String)
    case remote(String)
    case tool(String, preview: String? = nil)
    case finalAnswer
    case toolFinished
    case messageBoundary
    case diff(String)
}
public struct Catalog: Sendable {
    public let models: [Model]
    public var error: ConnectionError?
    public init(_ models: [Model] = [], _ error: ConnectionError? = nil) {
        self.models = models
        self.error = error
    }
}

final class Stderr {
    private let lock = NSLock()
    private var bytes = Data()
    func add(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        bytes.append(data)
        bytes = bytes.suffix(16384)
    }
    var message: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// 한 요청이 공식 CLI의 stdin과 stdout을 소유합니다. 프롬프트와 인증 정보를 명령줄에 넣지 않습니다.
final class Child {
    let proc = Process(), input = Pipe(), output = Pipe(), errors = Pipe(), log = Stderr()
    private var buffer = Data()
    var configuredEffort: String?
    var configuredTier: String?
    init(_ url: URL, _ args: [String], cwd: URL) throws {
        proc.executableURL = url
        proc.arguments = args
        proc.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment.filter {
            [
                "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL", "__CF_USER_TEXT_ENCODING",
                "XDG_CONFIG_HOME", "CODEX_HOME", "CLAUDE_CONFIG_DIR",
            ].contains($0.key)
        }
        env["PATH"] = ([url.deletingLastPathComponent().path] + ProviderClient.dirs).joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["LANG"] = "en_US.UTF-8"
        proc.environment = env
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = errors
        let sink = log
        errors.fileHandleForReading.readabilityHandler = { h in
            let b = h.availableData
            if b.isEmpty { h.readabilityHandler = nil } else { sink.add(b) }
        }
        do { try proc.run() } catch {
            errors.fileHandleForReading.readabilityHandler = nil
            throw ConnectionError.missing
        }
    }
    func write(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: data) }
    func json(_ d: Obj) throws {
        var b = try JSONSerialization.data(withJSONObject: d)
        b.append(10)
        try write(b)
    }
    func eof() { try? input.fileHandleForWriting.close() }
    func close() {
        eof()
        if proc.isRunning { proc.terminate() }
        errors.fileHandleForReading.readabilityHandler = nil
        try? output.fileHandleForReading.close()
    }
    func one() throws -> Obj? {
        while true {
            if let index = buffer.firstIndex(of: 10) {
                let fragment = Data(buffer[..<index])
                buffer.removeSubrange(...index)
                if let d = try? JSONSerialization.jsonObject(with: fragment) as? Obj { return d }
                continue
            }
            let b = output.fileHandleForReading.availableData
            if b.isEmpty {
                if !buffer.isEmpty {
                    buffer.append(10)
                    continue
                }
                return nil
            }
            buffer.append(b)
            if buffer.count > 16_777_216 { throw ConnectionError.failed }
        }
    }
    func rpc(_ n: Int, _ method: String, _ params: Obj = [:]) throws -> Obj {
        try json(["jsonrpc": "2.0", "method": method, "id": n, "params": params])
        while let frame = try one() {
            if frame["method"] != nil && frame["id"] != nil { throw ConnectionError.policy }
            if frame["id"] as? Int == n {
                guard let d = frame["result"] as? Obj else {
                    throw ConnectionError.classify(String(describing: frame["error"]))
                }
                return d
            }
        }
        throw ConnectionError.classify(log.message)
    }
}

public final class ProviderClient: @unchecked Sendable {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static var dirs: [String] {
        let nvm = home + "/.nvm/versions/node"
        let versions =
            (try? FileManager.default.contentsOfDirectory(atPath: nvm))?.sorted {
                $0.localizedStandardCompare($1) == .orderedDescending
            } ?? []
        return [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] + versions.map { nvm + "/" + $0 + "/bin" }
            + [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
                "/Applications/Codex.app/Contents/Resources", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            ]
    }
    public static func binary(_ p: Provider) -> URL? {
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(p.executable)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                if p == .codex && url.resolvingSymlinksInPath().pathExtension == "js" {
                    #if arch(arm64)
                        let arch = "aarch64"
                        let pkg = "arm64"
                    #else
                        let arch = "x86_64"
                        let pkg = "x64"
                    #endif
                    let native = url.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
                        .appendingPathComponent(
                            "node_modules/@openai/codex-darwin-" + pkg + "/vendor/" + arch + "-apple-darwin/bin/codex")
                    if FileManager.default.isExecutableFile(atPath: native.path) { return native }
                }
                return url
            }
        }
        return nil
    }
    private let lock = NSLock()
    private var current: Process?
    private var cancelled: ConnectionError?
    let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("gyeot-" + UUID().uuidString)
    public init() {}
    deinit { try? FileManager.default.removeItem(at: cwd) }
    public func stop(_ cause: ConnectionError = .stopped) {
        lock.lock()
        if cancelled == nil { cancelled = cause }
        let p = current
        lock.unlock()
        if let p, p.isRunning {
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
    }
    func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if let cancelled { throw cancelled }
    }
    func start(_ p: Provider, _ args: [String], folder: URL? = nil) throws -> Child {
        try check()
        guard let url = Self.binary(p) else { throw ConnectionError.missing }
        try FileManager.default.createDirectory(
            at: cwd, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let job = try Child(url, args, cwd: folder ?? cwd)
        lock.lock()
        current = job.proc
        let err = cancelled
        lock.unlock()
        if let err {
            job.close()
            throw err
        }
        return job
    }
    func limited<T>(_ seconds: Double, _ work: () throws -> T) throws -> T {
        let deadline = DispatchWorkItem { [weak self] in self?.stop(.timeout) }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: deadline)
        defer { deadline.cancel() }
        do {
            let value = try work()
            try check()
            return value
        } catch {
            try check()
            throw error
        }
    }
    func capture(_ p: Provider, _ args: [String]) throws -> Data {
        let child = try start(p, args)
        defer { child.close() }
        child.eof()
        let data = try child.output.fileHandleForReading.readToEnd() ?? Data()
        child.proc.waitUntilExit()
        guard child.proc.terminationStatus == 0 else { throw ConnectionError.classify(child.log.message) }
        return data
    }
    private var claudeOptions: [String] {
        [
            "-p", "--output-format", "stream-json", "--verbose", "--tools", "", "--strict-mcp-config", "--safe-mode",
            "--disable-slash-commands", "--no-session-persistence", "--permission-mode", "dontAsk",
        ]
    }
    private func server(_ names: [String] = []) throws -> Child {
        var args = [
            "app-server", "--stdio", "-c", "sandbox_mode=\"read-only\"", "-c", "approval_policy=\"never\"", "-c",
            "web_search=\"disabled\"", "-c", "project_doc_max_bytes=0", "-c", "notify=[]",
        ]
        for flag in ["shell_tool", "unified_exec", "hooks", "apps", "plugins", "memories", "multi_agent"] {
            args += ["--disable", flag]
        }
        for name in names {
            guard name.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil else {
                throw ConnectionError.policy
            }
            args += ["-c", "mcp_servers." + name + ".enabled=false"]
        }
        let child = try start(.codex, args)
        do {
            _ = try child.rpc(
                1, "initialize",
                [
                    "clientInfo": [
                        "name": "gyeot", "title": "AI 작업 패널",
                        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                            ?? "0.5.0",
                    ]
                ])
            try child.json(["method": "initialized"])
            guard let cfg = try child.rpc(2, "config/read")["config"] as? Obj, let flags = cfg["features"] as? Obj,
                ["shell_tool", "unified_exec", "hooks", "apps", "plugins", "multi_agent"].allSatisfy({
                    flags[$0] as? Bool == false
                }),
                cfg["sandbox_mode"] as? String == "read-only", cfg["approval_policy"] as? String == "never",
                cfg["web_search"] as? String == "disabled"
            else { throw ConnectionError.policy }
            child.configuredEffort = cfg["model_reasoning_effort"] as? String
            child.configuredTier = cfg["service_tier"] as? String
            let servers = cfg["mcp_servers"] as? [String: Obj] ?? [:]
            let active = servers.filter { $0.value["enabled"] as? Bool != false }.map(\.key)
            if !active.isEmpty {
                guard names.isEmpty else { throw ConnectionError.policy }
                child.close()
                return try server(active)
            }
            return child
        } catch {
            child.close()
            throw error
        }
    }
    public func catalog(_ p: Provider) -> Catalog {
        do {
            let list: [Model] = try limited(25) {
                guard Self.binary(p) != nil else { throw ConnectionError.missing }
                let auth: Data
                do { auth = try capture(p, p.statusArgs) } catch { throw ConnectionError.login }
                switch p {
                case .codex:
                    let child = try server()
                    defer { child.close() }
                    var result = [Model]()
                    var cursor: String?
                    repeat {
                        var params: Obj = ["limit": 100]
                        if let c = cursor { params["cursor"] = c }
                        let reply = try child.rpc(3, "model/list", params)
                        result += (reply["data"] as? [Obj] ?? []).compactMap {
                            Model.codex(
                                $0, configuredEffort: child.configuredEffort, configuredTier: child.configuredTier)
                        }
                        cursor = reply["nextCursor"] as? String
                    } while cursor != nil && cursor != ""
                    return result
                case .claude:
                    guard let d = try? JSONSerialization.jsonObject(with: auth) as? Obj, d["loggedIn"] as? Bool == true
                    else { throw ConnectionError.login }
                    let job = try start(p, claudeOptions + ["--input-format", "stream-json"])
                    defer { job.close() }
                    try job.json([
                        "type": "control_request", "request_id": "catalog", "request": ["subtype": "initialize"],
                    ])
                    job.eof()
                    while let line = try job.one() {
                        guard let envelope = line["response"] as? Obj, let payload = envelope["response"] as? Obj,
                            let models = payload["models"] as? [Obj]
                        else { continue }
                        return models.compactMap { m in
                            guard let name = m["value"] as? String, name != "default" else { return nil }
                            return Model(
                                name, m["displayName"] as? String ?? name, m["supportedEffortLevels"] as? [String] ?? []
                            )
                        }
                    }
                    throw ConnectionError.failed
                case .agy: return Model.google(String(decoding: try capture(p, ["models"]), as: UTF8.self))
                }
            }
            return list.isEmpty ? Catalog([], .unsupported) : Catalog(list)
        } catch let e as ConnectionError { return Catalog([], e) } catch { return Catalog([], .failed) }
    }
    public func run(
        provider p: Provider, choice: Choice, prompt: String, photo: Data? = nil, tools: ToolRun? = nil,
        ask: @escaping ToolAsk = { _ in .deny }, update: @escaping (ProviderEvent) -> Void
    )
        throws -> String
    {
        try limited(tools == nil ? 600 : 3600) {
            guard !choice.model.isEmpty else { throw ConnectionError.unsupported }
            if let tools {
                try tools.validate()
                let text = try tools.instructions(prompt) + tools.referenceInstructions(for: p)
                let permission: ToolAsk = { question in
                    tools.authorize(question, ask: ask)
                }
                switch p {
                case .codex: return try codex(choice, text, update, photo: photo, tools: tools, ask: permission)
                case .claude: return try claude(choice, text, tools, permission, update, photo: photo)
                case .agy: return try antigravity(choice, text, tools, permission, update, photo: photo)
                }
            }
            if p == .codex { return try codex(choice, prompt, update, photo: photo) }
            var args = Self.command(p, choice)
            if p == .claude { args = claudeOptions + ["--include-partial-messages"] + args }
            if photo != nil {
                guard p == .claude else { throw ConnectionError.imageUnavailable }
                args += ["--input-format", "stream-json"]
            }
            let child = try start(p, args)
            defer { child.close() }
            if let photo {
                try child.json(Self.claudeMessage(prompt, photo: photo))
            } else if p == .agy {
                try child.json(["event": "user", "message": ["content": prompt]])
            } else {
                try child.write(Data((prompt + "\n").utf8))
            }
            child.eof()
            var answer = ""
            var result: String?
            var seen = false
            while let frame = try child.one() {
                try check()
                if !seen {
                    update(.waiting)
                    seen = true
                }
                if p == .agy {
                    switch frame["event"] as? String {
                    case "init": if let id = frame["conversation_id"] as? String { update(.remote(id)) }
                    case "step_update":
                        if let step = frame["step_update"] as? Obj, step["step_type"] as? String == "agent_response",
                            let delta = step["text_delta"] as? String
                        {
                            answer += delta
                            update(.text(answer))
                        }
                    case "result":
                        guard let data = frame["result"] as? Obj, data["is_error"] as? Bool != true,
                            data["error"] as? Obj == nil, let text = data["response"] as? String, !text.isEmpty
                        else { throw ConnectionError.classify(String(describing: frame)) }
                        result = text
                    case "error": throw ConnectionError.classify(String(describing: frame))
                    default: break
                    }
                    continue
                }
                if let id = frame["session_id"] as? String { update(.remote(id)) }
                switch frame["type"] as? String {
                case "stream_event":
                    if let event = frame["event"] as? Obj, let part = event["delta"] as? Obj,
                        let text = part["text"] as? String
                    {
                        answer += text
                        update(.text(answer))
                    }
                case "assistant":
                    let msg = frame["message"] as? Obj
                    if let parts = msg?["content"] as? [Obj] {
                        let text = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                            .joined(separator: "\n")
                        if !text.isEmpty {
                            answer = text
                            update(.text(answer))
                        }
                    } else if let text = frame["content"] as? String {
                        answer += text
                        update(.text(answer))
                    }
                case "result":
                    if frame["is_error"] as? Bool == true || frame["subtype"] as? String == "error" {
                        throw ConnectionError.classify(String(describing: frame))
                    }
                    result = frame["result"] as? String ?? frame["response"] as? String ?? answer
                case "error": throw ConnectionError.classify(String(describing: frame))
                default: break
                }
            }
            child.proc.waitUntilExit()
            try check()
            guard child.proc.terminationStatus == 0, let result, !result.isEmpty else {
                throw ConnectionError.classify(child.log.message + " " + answer)
            }
            return result
        }
    }
    public static func command(_ p: Provider, _ c: Choice) -> [String] {
        var a = ["--model", c.model]
        if !c.effort.isEmpty { a += ["--effort", c.effort] }
        if p == .agy {
            let restrictions =
                #"{"permissions":{"deny":["read_file(*)","write_file(*)","read_url(*)","execute_url(*)","download_url(*)","command(*)","unsandboxed(*)","mcp(*)"]}}"#
            a += [
                "--disable-slash-commands", "--mode", "plan", "--settings", restrictions, "--output-format",
                "stream-json", "--input-format", "stream-json",
            ]
        }
        return a
    }
    static func turnParameters(_ id: String, _ choice: Choice, _ prompt: String, photo: Data? = nil) -> Obj {
        var input: [Obj] = [["type": "text", "text": prompt]]
        if let photo {
            input.append(["type": "image", "url": "data:image/jpeg;base64," + photo.base64EncodedString()])
        }
        var params: Obj = ["threadId": id, "input": input, "model": choice.model]
        if !choice.effort.isEmpty { params["effort"] = choice.effort }
        // 앱에서 직접 선택한 속도만 이번 요청에 적용하고 CLI의 공용 설정은 유지합니다.
        if let tier = choice.serviceTier { params["serviceTierForTurn"] = tier }
        return params
    }
    func codex(
        _ choice: Choice, _ prompt: String, _ update: @escaping (ProviderEvent) -> Void,
        photo: Data? = nil, tools: ToolRun? = nil, ask: @escaping ToolAsk = { _ in .deny }
    ) throws -> String {
        let child: Child
        var params: Obj = ["model": choice.model, "ephemeral": true, "cwd": (tools?.folder ?? cwd).path]
        if let tools {
            child = try nativeServer(tools)
            params.merge(tools.codexPermissions) { _, new in new }
            params["allowProviderModelFallback"] = false
        } else {
            child = try server()
            params["approvalPolicy"] = "never"
            params["sandbox"] = "read-only"
            params["developerInstructions"] =
                "Provide text responses only. No tools, shell commands, external actions or file access."
        }
        defer { child.close() }
        let start = try child.rpc(3, "thread/start", params)
        guard let thread = start["thread"] as? Obj, let id = thread["id"] as? String else {
            throw ConnectionError.failed
        }
        if let actual = start["model"] as? String, actual != choice.model { throw ConnectionError.unsupported }
        update(.remote(id))
        var turn = Self.turnParameters(id, choice, prompt, photo: photo)
        if let tools, let input = turn["input"] as? [Obj] { turn["input"] = input + tools.codexReferences() }
        _ = try child.rpc(4, "turn/start", turn)
        update(.waiting)
        var answer = ""
        var summary = ""
        var lastID = ""
        var runningTools = Set<String>()
        while let message = try child.one() {
            try check()
            guard let method = message["method"] as? String, let d = message["params"] as? Obj else { continue }
            if let request = message["id"] {
                guard tools != nil else { throw ConnectionError.policy }
                try child.json(try NativeReply.codex(request, method, d, ask))
                continue
            }
            switch method {
            case "turn/diff/updated":
                if let patch = d["diff"] as? String { update(.diff(patch)) }
            case "item/started":
                guard let item = d["item"] as? Obj else { continue }
                if item["type"] as? String == "agentMessage", item["phase"] as? String == "final_answer" {
                    update(.messageBoundary)
                    update(.finalAnswer)
                    answer = ""
                    lastID = item["id"] as? String ?? ""
                } else if let title = NativeReply.activity(item) {
                    if let key = item["id"] as? String { runningTools.insert(key) }
                    let preview =
                        item["type"] as? String == "commandExecution" ? NativeReply.preview(item["command"]) : nil
                    update(.tool(title, preview: preview))
                    answer = ""
                }
            case "item/agentMessage/delta":
                let key = d["itemId"] as? String ?? ""
                if key != lastID {
                    update(.messageBoundary)
                    answer = ""
                    lastID = key
                }
                answer += d["delta"] as? String ?? ""
                update(.text(answer))
            case "item/reasoning/summaryTextDelta":
                summary += d["delta"] as? String ?? ""
                update(.summary(summary))
            case "item/completed":
                if let item = d["item"] as? Obj, let key = item["id"] as? String,
                    runningTools.remove(key) != nil && runningTools.isEmpty
                {
                    update(.toolFinished)
                }
                if let item = d["item"] as? Obj, item["type"] as? String == "agentMessage",
                    let text = item["text"] as? String
                {
                    if let key = item["id"] as? String, key != lastID {
                        update(.messageBoundary)
                        lastID = key
                    }
                    if item["phase"] as? String == "final_answer" { update(.finalAnswer) }
                    answer = text
                    update(.text(answer))
                    if item["phase"] as? String == "commentary" {
                        update(.messageBoundary)
                        answer = ""
                    }
                }
            case "turn/completed":
                guard let turn = d["turn"] as? Obj, turn["status"] as? String == "completed" else {
                    throw ConnectionError.classify(String(describing: d["turn"]))
                }
                return answer
            case "error": if d["willRetry"] as? Bool != true { throw ConnectionError.classify(String(describing: d)) }
            default: break
            }
        }
        throw ConnectionError.disconnected
    }
}
