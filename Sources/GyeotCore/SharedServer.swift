import Foundation

// 공용 연결을 고른 CLI가 표준 입출력으로 실행합니다. 원래 계정의 토큰은 Codex만 취급합니다.
public final class SharedServer {
    let target: Provider
    let link: SharedConnection
    let client = ProviderClient()
    private var child: Child?
    private var thread: String?
    private var tools = [String: Obj]()
    private var names = [String: String]()
    private var requestID = 100
    let prefs: UserDefaults

    public init?(id: UUID, target: Provider, prefs: UserDefaults = .standard) {
        let settings = ToolSettings.load(prefs)
        guard !prefs.bool(forKey: "off." + target.executable),
            let link = settings.active(target, codexAvailable: !prefs.bool(forKey: "off.codex")).first(where: {
                $0.id == id && $0.fromCodex
            })
        else { return nil }
        self.target = target
        self.prefs = prefs
        self.link = link
    }
    deinit { child?.close() }

    func allowed() -> Bool {
        let settings = ToolSettings.load(prefs)
        return !prefs.bool(forKey: "off." + target.executable)
            && settings.active(target, codexAvailable: !prefs.bool(forKey: "off.codex")).contains(link)
    }

    static func filter(_ rows: [Obj], _ link: SharedConnection) -> [String: Obj] {
        guard link.valid, link.fromCodex, let entry = rows.first(where: { $0["name"] as? String == link.server }),
            let entries = entry["tools"] as? Obj
        else { return [:] }
        var result = [String: Obj]()
        for (key, value) in entries {
            guard let obj = value as? Obj, let schema = obj["inputSchema"] as? Obj, key == obj["name"] as? String else {
                continue
            }
            if let id = link.connector {
                guard let meta = obj["_meta"] as? Obj,
                    (meta["connector_id"] as? String ?? meta["connectorId"] as? String) == id
                else { continue }
            }
            result[key] = ["description": obj["description"] as? String ?? key, "inputSchema": schema]
        }
        return result
    }

    private func loadTools() throws {
        guard allowed() else { throw ConnectionError.denied }
        if child != nil { return }
        try client.limited(40) {
            let c = try client.nativeServer(ToolRun(), discovery: true)
            do {
                let filtered = Self.filter(try c.serverStatus(server: link.server, connector: link.connector), link)
                guard !filtered.isEmpty else { throw ConnectionError.missing }
                for (i, key) in filtered.keys.sorted().enumerated() {
                    let safe = key.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
                    let label = String(safe.prefix(52)) + "_" + String(i)
                    names[label] = key
                    tools[label] = filtered[key]
                    tools[label]?["name"] = label
                }
                child = c
            } catch {
                c.close()
                throw error
            }
        }
    }

    private func call(_ p: Obj, _ ask: ToolAsk) throws -> Obj {
        guard allowed(), let tool = p["name"] as? String, let original = names[tool], let child else {
            throw ConnectionError.denied
        }
        let args = p["arguments"] as? Obj ?? [:]
        let question = ToolQuestion(
            "\(link.title) · \(original)",
            "\(target.rawValue)에서 Codex 계정으로 아래 도구를 호출하고 결과를 \(target.rawValue)에 보냅니다.\n\n" + NativeReply.detail(args))
        guard ask(question).allowed, allowed() else {
            return ["isError": true, "content": [["type": "text", "text": "사용자가 공용 도구 호출을 거절했습니다."]]]
        }
        return try client.limited(180) {
            if thread == nil {
                let result = try child.rpc(
                    90, "thread/start",
                    [
                        "ephemeral": true, "cwd": client.cwd.path, "sandbox": "read-only",
                        "approvalPolicy": "on-request", "approvalsReviewer": "user",
                    ])
                thread = (result["thread"] as? Obj)?["id"] as? String
            }
            guard let thread else { throw ConnectionError.failed }
            requestID += 1
            try child.json([
                "id": requestID, "method": "mcpServer/tool/call",
                "params": ["threadId": thread, "server": link.server, "tool": original, "arguments": args] as Obj,
            ])
            while let line = try child.one() {
                if let method = line["method"] as? String, let id = line["id"] {
                    guard method == "mcpServer/elicitation/request", let details = line["params"] as? Obj else {
                        throw ConnectionError.policy
                    }
                    try child.json(try NativeReply.codex(id, method, details, ask))
                    continue
                }
                guard line["id"] as? Int == requestID else { continue }
                guard let result = line["result"] as? Obj else { throw ConnectionError.failed }
                return result.filter {
                    ["content", "isError", "structuredContent"].contains($0.key) && !($0.value is NSNull)
                }
            }
            throw ConnectionError.disconnected
        }
    }

    public func serve(_ ask: ToolAsk) {
        while let input = readLine() {
            guard let request = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? Obj,
                let id = request["id"], let method = request["method"] as? String
            else { continue }
            var reply: Obj = ["jsonrpc": "2.0", "id": id]
            do {
                switch method {
                case "initialize":
                    let version = (request["params"] as? Obj)?["protocolVersion"] as? String ?? "2025-03-26"
                    reply["result"] =
                        [
                            "protocolVersion": version, "capabilities": ["tools": Obj()],
                            "serverInfo": ["name": link.title, "version": "1.0"],
                        ] as Obj
                case "ping": reply["result"] = Obj()
                case "tools/list":
                    try loadTools()
                    reply["result"] = ["tools": tools.keys.sorted().compactMap { tools[$0] }]
                case "tools/call": reply["result"] = try call(request["params"] as? Obj ?? [:], ask)
                default: reply["error"] = ["code": -32601, "message": "Unsupported method"] as Obj
                }
            } catch {
                reply["error"] =
                    ["code": -32603, "message": (error as? ConnectionError)?.localizedDescription ?? "공용 연결에 실패했습니다."]
                    as Obj
            }
            guard var out = try? JSONSerialization.data(withJSONObject: reply) else { break }
            out.append(10)
            do { try FileHandle.standardOutput.write(contentsOf: out) } catch { break }
        }
    }
}
