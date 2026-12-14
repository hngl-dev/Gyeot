import Foundation

public struct IntegrationCatalog: Sendable {
    public var items = [Integration]()
    public var warnings = [String]()
    public init() {}
    mutating func add(_ row: Integration) {
        if !items.contains(where: { $0.id == row.id }) { items.append(row) }
    }
    mutating func section(_ name: String, _ work: () throws -> [Integration]) {
        do { try work().forEach { add($0) } } catch { warnings.append(name) }
    }
    static func servers(_ entries: [Obj]) -> [Integration] {
        entries.compactMap { r in
            guard let name = r["name"] as? String else { return nil }
            let state = r["status"] as? String ?? ""
            let isApp = name.hasPrefix("claude.ai ")
            let tools = r["tools"] as? [Obj] ?? []
            let title: String
            switch state {
            case "connected": title = "연결됨"
            case "failed": title = "연결 실패"
            case "disabled": title = "꺼짐"
            case "needs-auth": title = "로그인 필요"
            default: title = "확인 중"
            }
            return Integration(
                isApp ? .app : .mcp, isApp ? String(name.dropFirst(10)) : name, key: name, status: title,
                enabled: state == "connected", count: tools.count)
        }
    }
    static func agyMCP(_ output: String) -> [Integration] {
        output.split(whereSeparator: \.isNewline).compactMap { row in
            let cells = row.split(whereSeparator: \.isWhitespace)
            guard let index = cells.firstIndex(where: { $0 == "enabled" || $0 == "disabled" }), index >= 2 else {
                return nil
            }
            let enabled = cells[index] == "enabled"
            return Integration(
                .mcp, cells.prefix(index - 1).joined(separator: " "), status: enabled ? "등록됨" : "꺼짐", enabled: enabled)
        }
    }
    static func grokMCP(_ output: String) -> [Integration] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.lowercased().hasPrefix("no mcp"), let colon = line.firstIndex(of: ":") else {
                return nil
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let detail = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(" ") else { return nil }
            let disabled = detail.localizedCaseInsensitiveContains("(disabled)") || detail.lowercased() == "disabled"
            return Integration(.mcp, name, status: disabled ? "꺼짐" : "등록됨", enabled: !disabled)
        }
    }
    static func cursorMCP(_ output: String) -> [Integration] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.lowercased().hasPrefix("no mcp"), let colon = line.firstIndex(of: ":") else {
                return nil
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let state = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { return nil }
            let title: String
            let enabled: Bool
            switch state {
            case "ready", "connected":
                title = "연결됨"
                enabled = true
            case "requires_authentication", "needs-auth", "needs_auth":
                title = "로그인 필요"
                enabled = false
            case "disabled":
                title = "꺼짐"
                enabled = false
            case "error", "failed":
                title = "연결 실패"
                enabled = false
            default:
                title = "등록됨"
                enabled = true
            }
            return Integration(.mcp, name, status: title, enabled: enabled)
        }
    }
}

extension ProviderClient {
    public func integrations(_ provider: Provider, folder: URL? = nil) throws -> IntegrationCatalog {
        try limited(55) {
            let access = ToolRun(folder: folder)
            try access.validate()
            var catalog = IntegrationCatalog()
            switch provider {
            case .codex:
                let child = try nativeServer(access, discovery: true)
                defer { child.close() }
                let roots = [(folder ?? cwd).path]
                catalog.section("스킬") {
                    let rows = try child.rpc(11, "skills/list", ["cwds": roots])["data"] as? [Obj] ?? []
                    return rows.flatMap { $0["skills"] as? [Obj] ?? [] }.compactMap { r in
                        guard let name = r["name"] as? String else { return nil }
                        let on = r["enabled"] as? Bool != false
                        return Integration(
                            .skill, name, key: r["path"] as? String, status: on ? "사용 가능" : "꺼짐", enabled: on,
                            summary: r["description"] as? String ?? "")
                    }
                }
                catalog.section("플러그인") {
                    let markets = try child.rpc(12, "plugin/installed", ["cwds": roots])["marketplaces"] as? [Obj] ?? []
                    return markets.flatMap { $0["plugins"] as? [Obj] ?? [] }.compactMap { r in
                        guard let name = r["name"] as? String, let key = r["id"] as? String,
                            r["installed"] as? Bool != false
                        else { return nil }
                        let on = r["enabled"] as? Bool == true
                        return Integration(.plugin, name, key: key, status: on ? "사용 중" : "꺼짐", enabled: on)
                    }
                }
                var servers = [Obj]()
                catalog.section("MCP") {
                    let config = try child.rpc(10, "config/read", ["cwd": roots[0]])["config"] as? Obj
                    let known = config?["mcp_servers"] as? Obj ?? [:]
                    servers = try child.serverStatus()
                    return servers.compactMap { r in
                        guard let name = r["name"] as? String, name != "codex_apps" else { return nil }
                        let count = (r["tools"] as? Obj)?.count ?? 0
                        let status =
                            count > 0 ? "연결됨" : (r["authStatus"] as? String == "notLoggedIn" ? "로그인 필요" : "도구 없음")
                        return Integration(
                            .mcp, name, status: status, enabled: count > 0, count: count, configured: known[name] != nil
                        )
                    }
                }
                catalog.section("연결 앱") {
                    let tools = servers.first(where: { $0["name"] as? String == "codex_apps" })?["tools"] as? Obj ?? [:]
                    var counts = [String: Int]()
                    for case let r as Obj in tools.values {
                        if let id = (r["_meta"] as? Obj)?["connector_id"] as? String { counts[id, default: 0] += 1 }
                    }
                    let apps = try child.rpc(13, "app/installed")["apps"] as? [Obj] ?? []
                    return apps.compactMap { r in
                        guard let id = r["id"] as? String, let name = r["runtimeName"] as? String else { return nil }
                        let on = r["enabled"] as? Bool == true && r["callable"] as? Bool == true
                        return Integration(
                            .app, name, key: id, status: on ? "사용 가능" : "사용 불가", enabled: on, count: counts[id])
                    }
                }
            case .claude:
                let child = try start(
                    .claude,
                    [
                        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                        "--permission-mode", "manual", "--permission-prompt-tool", "stdio", "--no-session-persistence",
                    ], folder: folder)
                defer { child.close() }
                let initData = try child.claudeControl("initialize", id: "tools")
                for (key, kind) in [("commands", IntegrationKind.skill), ("agents", .agent)] {
                    for entry in initData[key] as? [Obj] ?? [] {
                        if let name = entry["name"] as? String {
                            catalog.add(
                                Integration(kind, name, status: "사용 가능", summary: entry["description"] as? String ?? "")
                            )
                        }
                    }
                }
                catalog.section("앱과 MCP") {
                    var entries = [Obj]()
                    for i in 0...3 {
                        if i > 0 { Thread.sleep(forTimeInterval: 0.65) }
                        entries = try child.claudeControl("mcp_status", id: "status-\(i)")["mcpServers"] as? [Obj] ?? []
                        if !entries.contains(where: { $0["status"] as? String == "pending" }) { break }
                    }
                    return IntegrationCatalog.servers(entries)
                }
                let base = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? Self.home + "/.claude"
                if let data = FileManager.default.contents(atPath: base + "/settings.json"),
                    let object = try? JSONSerialization.jsonObject(with: data) as? Obj,
                    let plugins = object["enabledPlugins"] as? [String: Bool]
                {
                    for (key, on) in plugins {
                        catalog.add(
                            Integration(
                                .plugin, key.components(separatedBy: "@").first ?? key, key: key,
                                status: on ? "설정됨" : "꺼짐", enabled: on))
                    }
                }
            case .agy:
                guard Self.binary(.agy) != nil else { throw ConnectionError.missing }
                catalog.section("MCP") {
                    IntegrationCatalog.agyMCP(String(decoding: try capture(.agy, ["mcp", "list"]), as: UTF8.self))
                }
                catalog.section("플러그인") {
                    let entries =
                        try JSONSerialization.jsonObject(with: capture(.agy, ["plugin", "list", "--json"])) as? [Obj]
                        ?? []
                    var result = [Integration]()
                    for row in entries {
                        guard let name = row["name"] as? String else { continue }
                        let enabled = row["enabled"] as? Bool == true
                        let list = row["skills"] as? [String] ?? []
                        result.append(Integration(.plugin, name, status: enabled ? "사용 중" : "꺼짐", enabled: enabled))
                        if enabled { result += list.map { Integration(.skill, $0, status: name) } }
                    }
                    return result
                }
                var paths = [
                    Self.home + "/.gemini/antigravity-cli/skills", Self.home + "/.gemini/skills",
                    Self.home + "/.agents/skills",
                ]
                if let folder { paths += [folder.path + "/.agents/skills", folder.path + "/.agent/skills"] }
                for path in paths {
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
                    where !name.hasPrefix(".") {
                        if FileManager.default.fileExists(atPath: path + "/" + name + "/SKILL.md") {
                            catalog.add(Integration(.skill, name, status: "로컬 파일"))
                        }
                    }
                }
            case .grok:
                guard Self.binary(.grok) != nil else { throw ConnectionError.missing }
                catalog.section("MCP") {
                    IntegrationCatalog.grokMCP(String(decoding: try capture(.grok, ["mcp", "list"]), as: UTF8.self))
                }
                var paths = [Self.home + "/.grok/skills", Self.home + "/.agents/skills"]
                if let folder { paths += [folder.path + "/.grok/skills", folder.path + "/.agents/skills"] }
                for path in paths {
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
                    where !name.hasPrefix(".") {
                        if FileManager.default.fileExists(atPath: path + "/" + name + "/SKILL.md") {
                            catalog.add(Integration(.skill, name, status: "로컬 파일"))
                        }
                    }
                }
            case .cursor:
                guard Self.binary(.cursor) != nil else { throw ConnectionError.missing }
                catalog.section("MCP") {
                    IntegrationCatalog.cursorMCP(String(decoding: try capture(.cursor, ["mcp", "list"]), as: UTF8.self))
                }
                var paths = [
                    Self.home + "/.cursor/skills", Self.home + "/.cursor/skills-cursor", Self.home + "/.agents/skills",
                ]
                if let folder { paths += [folder.path + "/.cursor/skills", folder.path + "/.agents/skills"] }
                for path in paths {
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
                    where !name.hasPrefix(".") {
                        if FileManager.default.fileExists(atPath: path + "/" + name + "/SKILL.md") {
                            catalog.add(Integration(.skill, name, status: "로컬 파일"))
                        }
                    }
                }
            }
            catalog.items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return catalog
        }
    }
}

extension Child {
    func claudeControl(_ subtype: String, id: String) throws -> Obj {
        try json(["type": "control_request", "request_id": id, "request": ["subtype": subtype]])
        while let line = try one() {
            if line["type"] as? String == "control_request" {
                try json(try NativeReply.claude(line, { _ in .deny }))
                continue
            }
            guard let envelope = line["response"] as? Obj, envelope["request_id"] as? String == id else { continue }
            guard let result = envelope["response"] as? Obj else { throw ConnectionError.failed }
            return result
        }
        throw ConnectionError.disconnected
    }
    func serverStatus(server: String? = nil, connector: String? = nil) throws -> [Obj] {
        var entries = [Obj]()
        var params: Obj = ["limit": 100]
        if let server { params["serverName"] = server }
        if let connector { params["connectorId"] = connector }
        repeat {
            let reply = try rpc(60, "mcpServerStatus/list", params)
            entries += reply["data"] as? [Obj] ?? []
            params["cursor"] = reply["nextCursor"] as? String
        } while !(params["cursor"] as? String ?? "").isEmpty
        return entries
    }
}

extension ProviderClient {
    public func setOriginal(_ item: Integration, _ p: Provider) throws {
        guard !item.key.isEmpty, !item.key.hasPrefix("-"),
            ((p == .agy || p == .grok) && (item.kind == .mcp || item.kind == .plugin))
                || (p == .claude && item.kind == .plugin)
                || (p == .cursor && item.kind == .mcp)
        else { throw ConnectionError.policy }
        var args = [item.kind == .plugin ? "plugin" : "mcp", item.enabled ? "disable" : "enable", item.key]
        if p == .claude { args += ["--scope", "user"] }
        _ = try limited(25) { try capture(p, args) }
    }
}
