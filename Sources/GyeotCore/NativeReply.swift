import Foundation

enum NativeReply {
    static func detail(_ data: Any) -> String {
        guard
            let value = try? JSONSerialization.data(
                withJSONObject: data, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "요청 상세를 표시할 수 없습니다." }
        return String(decoding: value, as: UTF8.self)
    }

    private static func filename(_ value: Any?) -> String? {
        guard let path = value as? String, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).lastPathComponent
    }
    static func commandName(_ value: Any?) -> String {
        let tokens = (value as? String ?? "").split(whereSeparator: \.isWhitespace)
        var token = tokens.first.map(String.init) ?? ""
        if ["bash", "zsh", "sh"].contains(URL(fileURLWithPath: token).lastPathComponent), tokens.count >= 3,
            ["-c", "-lc"].contains(tokens[1])
        {
            token = String(tokens[2]).trimmingCharacters(in: .init(charactersIn: "'\""))
        }
        let name = URL(fileURLWithPath: token).lastPathComponent
        guard !token.isEmpty, name.range(of: #"^[a-zA-Z0-9_.+-]{1,40}$"#, options: .regularExpression) != nil else {
            return "터미널 실행"
        }
        return "터미널 실행 · " + name
    }
    // 로그에 명령 전체를 남기지 않습니다. 실행 중인 화면에는 확인된 명령과 옵션만 보여 줍니다.
    static func preview(_ value: Any?) -> String? {
        guard let source = value as? String, !source.isEmpty else { return nil }
        let label = commandName(source)
        guard label.hasPrefix("터미널 실행 · ") else { return nil }
        let program = String(label.dropFirst("터미널 실행 · ".count))
        var parts = source.prefix(512).split(whereSeparator: \.isWhitespace).dropFirst()
        if let option = parts.first, ["-lc", "-c"].contains(option) { parts = parts.dropFirst(2) }
        let verbs: Set<String> = [
            "build", "test", "run", "check", "status", "diff", "log", "show", "ls-files", "fetch",
            "add", "commit", "worktree", "list", "install", "lint", "typecheck", "format", "--version", "--help",
            "--stat",
            "--short", "--name-only", "--cached", "--no-color", "--filter", "-v", "-l", "-a", "-la", "-n", "-q", "-r",
            "-w",
        ]
        var result = [program]
        for part in parts {
            let token = String(part).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if verbs.contains(token) {
                result.append(token)
            } else if ["cat", "ls", "head", "tail", "wc", "stat", "swift", "xcodebuild", "git"].contains(program),
                token.range(
                    of: #"^[\p{L}0-9._/-]+\.(swift|ts|tsx|js|jsx|py|md|kt|rs|css|html)$"#, options: .regularExpression)
                    != nil
            {
                result.append(URL(fileURLWithPath: token).lastPathComponent)
            } else {
                result.append("…")
                break
            }
        }
        return String(result.joined(separator: " ").prefix(120))
    }
    static func claudeActivity(_ part: Obj) -> String? {
        guard let name = part["name"] as? String else { return nil }
        let input = part["input"] as? Obj ?? [:]
        if name == "Bash" { return commandName(input["command"]) }
        if name == "Agent" || name == "Task" {
            if let label = SubagentTitle.claude(input: input) { return "하위 에이전트 · " + label }
            return "하위 에이전트"
        }
        if let file = filename(input["file_path"]) { return name + " · " + file }
        return name.replacingOccurrences(of: "mcp__", with: "").replacingOccurrences(of: "__", with: " · ")
    }
    static func activity(_ data: Obj) -> String? {
        switch data["type"] as? String {
        case "mcpToolCall": return [data["server"], data["tool"]].compactMap { $0 as? String }.joined(separator: " · ")
        case "fileChange":
            let paths = (data["changes"] as? [Obj] ?? []).compactMap { filename($0["path"]) }
            return paths.isEmpty ? "파일 변경" : "파일 변경 · " + paths.joined(separator: ", ")
        case "commandExecution":
            if let step = (data["commandActions"] as? [Obj])?.first {
                let file = filename(step["path"]) ?? filename(step["name"])
                let suffix = file.map { " · " + $0 } ?? ""
                switch step["type"] as? String {
                case "read": return "파일 읽기" + suffix
                case "listFiles": return "폴더 확인" + suffix
                case "search": return "파일 검색" + suffix
                default: break
                }
            }
            return commandName(data["command"])
        case "webSearch": return "웹 검색"
        case "imageView": return "이미지 확인" + (filename(data["path"]).map { " · " + $0 } ?? "")
        case "imageGeneration": return "이미지 생성"
        case "collabAgentToolCall": return "하위 에이전트"
        case "dynamicToolCall": return data["tool"] as? String ?? "도구 호출"
        default: return nil
        }
    }

    static func codex(_ id: Any, _ method: String, _ data: Obj, _ ask: ToolAsk) throws -> Obj {
        let body: Obj
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            let title = method.contains("fileChange") ? "파일 변경 요청" : "명령 실행 요청"
            var details = ["reason", "cwd", "command", "grantRoot"].compactMap { data[$0] as? String }
            if let permissions = data["additionalPermissions"] as? Obj { details.append(detail(permissions)) }
            let allow = ask(ToolQuestion(title, details.isEmpty ? detail(data) : details.joined(separator: "\n\n")))
                .allowed
            body = ["decision": allow ? "accept" : "decline"]
        case "item/permissions/requestApproval":
            guard let permissions = data["permissions"] as? Obj else { throw ConnectionError.policy }
            let allow = ask(ToolQuestion("이번 작업에 필요한 추가 권한", detail(data))).allowed
            body = ["permissions": allow ? permissions : Obj(), "scope": "turn"]
        case "mcpServer/elicitation/request":
            let schema = data["requestedSchema"] as? Obj
            let fields = schema?["properties"] as? Obj ?? [:]
            let isForm = data["mode"] as? String != "url"
            var accepted = false
            var values = Obj()
            if isForm && fields.isEmpty {
                accepted = ask(ToolQuestion("MCP 실행 승인", detail(data))).allowed
            } else if isForm && fields.count == 1, let first = fields.first, let spec = first.value as? Obj,
                spec["type"] as? String == "string", spec["format"] as? String != "password"
            {
                let reply = ask(
                    ToolQuestion("MCP 추가 입력", detail(data), choices: spec["enum"] as? [String] ?? [], input: true))
                accepted = reply.allowed
                values[first.key] = reply.text
            }
            body = ["action": accepted ? "accept" : "decline", "content": values]
        case "item/tool/requestUserInput":
            guard let qs = data["questions"] as? [Obj], !qs.isEmpty else { throw ConnectionError.policy }
            var answers = Obj()
            for q in qs {
                guard let key = q["id"] as? String, q["isSecret"] as? Bool != true else { throw ConnectionError.policy }
                let options = q["options"] as? [Obj] ?? []
                let message =
                    ([q["question"] as? String ?? ""]
                    + options.map { ($0["label"] as? String ?? "") + " · " + ($0["description"] as? String ?? "") })
                    .joined(separator: "\n")
                let answer = ask(
                    ToolQuestion(
                        q["header"] as? String ?? "선택 요청", message,
                        choices: options.compactMap { $0["label"] as? String }, input: true))
                guard answer.allowed else { throw ConnectionError.denied }
                answers[key] = ["answers": [answer.text]]
            }
            body = ["answers": answers]
        default: throw ConnectionError.policy
        }
        return ["id": id, "result": body]
    }

    static func claude(_ message: Obj, _ ask: ToolAsk) throws -> Obj {
        guard let id = message["request_id"] as? String, let request = message["request"] as? Obj else {
            throw ConnectionError.policy
        }
        var response: Obj = ["request_id": id, "subtype": "success"]
        if request["subtype"] as? String == "can_use_tool", let tool = request["tool_name"] as? String,
            let input = request["input"] as? Obj
        {
            var updated = input
            let allowed: Bool
            if tool == "AskUserQuestion", let questions = input["questions"] as? [Obj] {
                var values = [String: String]()
                for q in questions {
                    guard let prompt = q["question"] as? String else { throw ConnectionError.policy }
                    let options = (q["options"] as? [Obj] ?? []).compactMap { $0["label"] as? String }
                    let reply = ask(ToolQuestion("Claude 추가 질문", prompt, choices: options, input: true))
                    if !reply.allowed { break }
                    values[prompt] = reply.text
                }
                updated["answers"] = values
                allowed = !questions.isEmpty && values.count == questions.count
            } else {
                allowed = ask(ToolQuestion(tool + " 실행 요청", detail(input))).allowed
            }
            if allowed {
                response["response"] = ["behavior": "allow", "updatedInput": updated] as Obj
            } else {
                response["response"] = ["behavior": "deny", "message": "사용자가 거절했습니다."]
            }
        } else {
            response["subtype"] = "error"
            response["error"] = "Unsupported control request"
        }
        return ["type": "control_response", "response": response]
    }

    static func acp(_ id: Any, _ method: String, _ params: Obj, access: ToolAccess = .confirm, _ ask: ToolAsk) -> Obj {
        guard method == "session/request_permission" else {
            return [
                "jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unsupported client request"] as Obj,
            ]
        }
        let options = params["options"] as? [Obj] ?? []
        let tool = params["toolCall"] as? Obj ?? [:]
        let approve = options.first { $0["kind"] as? String == "allow_once" }?["optionId"] as? String
        let reject = options.first { $0["kind"] as? String == "reject_once" }?["optionId"] as? String
        let read = access == .automatic && ["read", "search"].contains(tool["kind"] as? String ?? "")
        let accepted =
            approve != nil && (read || ask(ToolQuestion(tool["title"] as? String ?? "도구 실행 요청", detail(tool))).allowed)
        var outcome = ["outcome": "cancelled"]
        if let choice = accepted ? approve : reject { outcome = ["outcome": "selected", "optionId": choice] }
        return ["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]]
    }
}

extension ProviderClient {
    func nativeServer(_ tools: ToolRun, discovery: Bool = false) throws -> Child {
        var args = try tools.codexArgs()
        if discovery { args += ["--disable", "hooks"] }
        let child = try start(.codex, args, folder: tools.folder)
        do {
            _ = try child.rpc(
                1, "initialize",
                [
                    "clientInfo": [
                        "name": "gyeot", "title": "AI 작업 패널",
                        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                            ?? "0.5.0",
                    ], "capabilities": ["experimentalApi": true],
                ])
            try child.json(["method": "initialized"])
            return child
        } catch {
            child.close()
            throw error
        }
    }

    static func claudeMessage(_ prompt: String, photo: Data?) -> Obj {
        var message: Obj = ["role": "user", "content": prompt]
        if let photo {
            let source = ["type": "base64", "media_type": "image/jpeg", "data": photo.base64EncodedString()]
            message["content"] = [["type": "image", "source": source], ["type": "text", "text": prompt]] as [Obj]
        }
        return ["type": "user", "message": message]
    }

    func claude(
        _ choice: Choice, _ prompt: String, _ tools: ToolRun, _ ask: ToolAsk, _ update: (ProviderEvent) -> Void,
        photo: Data?
    )
        throws -> String
    {
        var config: URL?
        if !tools.shared.isEmpty || !tools.desktop.isEmpty {
            try FileManager.default.createDirectory(
                at: cwd, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var entries = Obj()
            let definitions = try tools.descriptors(.claude)
            for (index, connection) in tools.shared.enumerated() {
                entries[connection.alias] = definitions[index]
            }
            if !tools.desktop.isEmpty { entries["panel_mac"] = definitions.last }
            let file = cwd.appendingPathComponent("servers.json")
            try JSONSerialization.data(withJSONObject: ["mcpServers": entries]).write(to: file, options: .atomic)
            config = file
        }
        let child = try start(.claude, tools.claudeArgs(choice, config: config), folder: tools.folder)
        defer { child.close() }
        try child.json(Self.claudeMessage(prompt, photo: photo))
        update(.waiting)
        var parser = ClaudeStreamParser()
        while let message = try child.one() {
            try check()
            if message["type"] as? String == "control_request" {
                try child.json(try NativeReply.claude(message, ask))
                continue
            }
            if case .result(let text) = try parser.consume(message, emit: update) {
                return text
            }
        }
        if !parser.lastResult.isEmpty { return parser.lastResult }
        throw ConnectionError.classify(child.log.message)
    }

    func acp(
        _ provider: Provider, _ choice: Choice, _ prompt: String, tools: ToolRun?, ask: ToolAsk,
        update: (ProviderEvent) -> Void, photo: Data?
    ) throws -> String {
        let launchArgs: [String]
        switch provider {
        case .agy: launchArgs = tools?.agyArgs ?? ["acp", "--stdio", "--disable-telemetry"]
        case .grok: launchArgs = (tools ?? ToolRun()).grokArgs(choice)
        case .cursor: launchArgs = ["acp"]
        default: throw ConnectionError.policy
        }
        let child = try start(provider, launchArgs, folder: tools?.folder)
        defer { child.close() }
        let handshake = try child.rpc(
            1, "initialize",
            ["protocolVersion": 1, "clientCapabilities": Obj(), "clientInfo": ["name": "panel", "version": "0.5.0"]])
        var content: [Obj] = [["type": "text", "text": prompt]]
        if let photo {
            let capabilities = handshake["agentCapabilities"] as? Obj
            guard (capabilities?["promptCapabilities"] as? Obj)?["image"] as? Bool == true else {
                throw ConnectionError.imageUnavailable
            }
            content.append(["type": "image", "data": photo.base64EncodedString(), "mimeType": "image/jpeg"])
        }
        let mcpServers = try tools?.descriptors(provider) ?? [Obj]()
        let initReply = try child.rpc(
            2, "session/new", ["cwd": (tools?.folder ?? cwd).path, "mcpServers": mcpServers])
        guard let session = initReply["sessionId"] as? String else { throw ConnectionError.failed }
        defer {
            try? child.json(["jsonrpc": "2.0", "id": 6, "method": "session/close", "params": ["sessionId": session]])
        }
        let models = initReply["models"] as? Obj
        let currentModel = models?["currentModelId"] as? String
        if let list = models?["availableModels"] as? [Obj], !list.isEmpty,
            !list.contains(where: { $0["modelId"] as? String == choice.model })
        {
            throw ConnectionError.unsupported
        }
        if provider != .grok || currentModel != choice.model {
            _ = try child.rpc(3, "session/set_model", ["sessionId": session, "modelId": choice.model])
        }
        if provider == .agy {
            _ = try child.rpc(4, "session/set_mode", ["sessionId": session, "modeId": "default"])
        } else if provider == .cursor {
            _ = try child.rpc(4, "session/set_mode", ["sessionId": session, "modeId": tools == nil ? "ask" : "agent"])
        }
        update(.remote(session))
        try child.json([
            "jsonrpc": "2.0", "id": 5, "method": "session/prompt",
            "params": ["sessionId": session, "prompt": content] as Obj,
        ])
        update(.waiting)
        var text = ""
        var thought = ""
        var calls = Set<String>()
        var subagentCalls = Set<String>()
        while let line = try child.one() {
            try check()
            if let method = line["method"] as? String, let p = line["params"] as? Obj {
                if let id = line["id"] {
                    if let tools {
                        try child.json(NativeReply.acp(id, method, p, access: tools.access, ask))
                    } else {
                        try child.json(NativeReply.acp(id, method, p, access: .confirm) { _ in .deny })
                    }
                    continue
                }
                guard method == "session/update", p["sessionId"] as? String == session, let item = p["update"] as? Obj
                else { continue }
                let tag = item["sessionUpdate"] as? String
                if tag == "agent_thought_chunk", let chunk = item["content"] as? Obj,
                    let value = chunk["text"] as? String
                {
                    thought += value
                    update(.summary(thought))
                }
                if tag == "agent_message_chunk", let chunk = item["content"] as? Obj,
                    let value = chunk["text"] as? String
                {
                    text += value
                    update(.text(text))
                }
                if tag == "tool_call_update", let status = item["status"] as? String,
                    ["completed", "failed"].contains(status)
                {
                    if let callID = item["toolCallId"] as? String, subagentCalls.remove(callID) != nil {
                        let summary = (item["rawOutput"] as? String)
                            ?? (item["content"] as? [Obj])?.compactMap { ($0["content"] as? Obj)?["text"] as? String }
                            .joined(separator: "\n")
                        update(
                            .subagentFinished(
                                id: callID, state: status == "failed" ? .failed : .done,
                                summary: summary?.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                    update(.toolFinished)
                }
                if tag == "tool_call", let id = item["toolCallId"] as? String, calls.insert(id).inserted {
                    text = ""
                    let file = (item["locations"] as? [Obj])?.first?["path"] as? String
                    let kind = item["kind"] as? String ?? "도구 호출"
                    let rawInput = item["rawInput"] as? Obj
                    let title = item["title"] as? String ?? ""
                    let isSubagent =
                        kind == "invoke_subagent"
                        || title.localizedCaseInsensitiveContains("subagent")
                        || (rawInput?["TypeName"] != nil && rawInput?["Prompt"] != nil)
                    if isSubagent {
                        subagentCalls.insert(id)
                        let agentTitle =
                            SubagentTitle.clean(rawInput?["Role"] as? String)
                            ?? SubagentTitle.clean(rawInput?["TypeName"] as? String)
                            ?? SubagentTitle.clean(title) ?? "하위 에이전트"
                        let agentPrompt = rawInput?["Prompt"] as? String ?? ""
                        update(.subagentStarted(SubagentInfo(id: id, title: agentTitle, prompt: agentPrompt)))
                    }
                    let command = kind == "execute" ? rawInput?["command"] : nil
                    let label =
                        [
                            "read": "파일 읽기", "search": "파일 검색", "edit": "파일 변경",
                            "execute": NativeReply.commandName(command), "fetch": "웹 요청",
                        ][kind] ?? (isSubagent ? "하위 에이전트" : kind)
                    update(
                        .tool(
                            label + (file.map { " · " + URL(fileURLWithPath: $0).lastPathComponent } ?? ""),
                            preview: NativeReply.preview(command)))
                }
            } else if line["id"] as? Int == 5 {
                guard let result = line["result"] as? Obj else {
                    throw ConnectionError.classify(String(describing: line["error"]))
                }
                if result["stopReason"] as? String == "cancelled" { throw ConnectionError.stopped }
                guard !text.isEmpty else { throw ConnectionError.failed }
                return text
            }
        }
        throw ConnectionError.disconnected
    }
}
