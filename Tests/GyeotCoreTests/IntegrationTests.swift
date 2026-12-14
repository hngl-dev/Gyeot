import Foundation
import XCTest

@testable import GyeotCore

final class IntegrationTests: XCTestCase {
    func testTriggersRespectCursorAndKoreanText() throws {
        func atEnd(_ text: String) -> ReferenceQuery? {
            ReferenceQuery.find(in: text, cursor: NSRange(location: text.utf16.count, length: 0))
        }
        let draft = "문서 📑\n열기 @파인"
        let app = try XCTUnwrap(atEnd(draft))
        XCTAssertEqual(app.query, "파인")
        XCTAssertEqual((draft as NSString).replacingCharacters(in: app.range, with: "@Finder "), "문서 📑\n열기 @Finder ")
        XCTAssertEqual(atEnd("($better-ui")?.trigger, "$")
        XCTAssertEqual(atEnd("📌\n$")?.query, "")
        XCTAssertNil(atEnd("mail@domain"))
        XCTAssertNil(atEnd("$25"))
        XCTAssertNil(atEnd("@Finder "))
        XCTAssertNil(ReferenceQuery.find(in: "@abc", cursor: NSRange(location: 2, length: 1)))
        XCTAssertTrue(ReferenceQuery.contains("@Google Drive", in: "@Google Drive에서 문서 열어줘"))
        XCTAssertTrue(ReferenceQuery.contains("$better-ui", in: "($better-ui)"))
        XCTAssertFalse(ReferenceQuery.contains("$better-ui", in: "$better-ui-extra"))
        XCTAssertFalse(ReferenceQuery.contains("@Mail", in: "x@Mail"))
    }

    func testSelectedReferencesAreScopedToOneRequest() throws {
        let app = DesktopTarget(pid: 908, name: "Test", bundle: "test.pad", launched: 1_777_777_777_777_777)
        let run = ToolRun(references: [.desktop(app)])
        for p in Provider.allCases {
            let args = try run.desktopArgs(p)
            XCTAssertEqual(Array(args.prefix(2)), ["--panel-mac", p.executable])
            let data = try XCTUnwrap(Data(base64Encoded: args[2]))
            XCTAssertEqual(try JSONDecoder().decode([DesktopTarget].self, from: data), [app])
            XCTAssertTrue(try run.referenceInstructions(for: p).contains("panel_mac"))
            XCTAssertEqual(try ToolRun().referenceInstructions(for: p), "")
        }
        XCTAssertEqual(try run.descriptors(.agy).first?["name"] as? String, "panel_mac")
        XCTAssertEqual(try run.descriptors(.grok).first?["name"] as? String, "panel_mac")
        XCTAssertEqual(try run.descriptors(.cursor).first?["name"] as? String, "panel_mac")
        XCTAssertEqual(try run.descriptors(.claude).first?["type"] as? String, "stdio")
        XCTAssertTrue(try run.codexArgs().contains { $0.hasPrefix("mcp_servers.panel_mac.args=") })
        XCTAssertEqual(try ToolRun().codexArgs(), ["app-server", "--stdio"])
        XCTAssertTrue(try ToolRun().descriptors(.agy).isEmpty)
        XCTAssertTrue(try ToolRun().descriptors(.grok).isEmpty)
        XCTAssertTrue(try ToolRun().descriptors(.cursor).isEmpty)
        XCTAssertTrue(try ToolRun().descriptors(.claude).isEmpty)
    }

    func testSkillAndConnectorDispatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("SKILL.md")
        try "only-this-skill".write(to: url, atomically: true, encoding: .utf8)
        let skill = SkillTarget("layout", origin: "테스트", path: url.path, codexNative: true)
        let run = ToolRun(references: [.skill(skill)])
        XCTAssertEqual(run.codexReferences().first?["path"] as? String, url.path)
        XCTAssertEqual(try run.referenceInstructions(for: .codex), "")
        for p in [Provider.claude, .agy] {
            XCTAssertTrue(try run.referenceInstructions(for: p).contains("only-this-skill"))
        }
        let connector = ToolRun(references: [.app("Drive", "drive_fixture", .codex)])
        XCTAssertEqual(connector.codexReferences().first?["path"] as? String, "app://drive_fixture")
        XCTAssertThrowsError(try connector.referenceInstructions(for: .claude))
        let other = root.appendingPathComponent("readme")
        try "test".write(to: other, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try SkillTarget("invalid", origin: "", path: other.path).contents())
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
        XCTAssertThrowsError(try run.referenceInstructions(for: .agy))
        XCTAssertThrowsError(try ToolRun(folder: other).validate())
    }

    func testSharedRequiresBothEndsAndExplicitOptIn() throws {
        let drive = Integration(.app, "Drive", key: "drive_fixture", count: 1)
        var link = try XCTUnwrap(SharedConnection(source: drive))
        var settings = ToolSettings()
        settings.shared = [link]
        XCTAssertEqual(settings[.claude].access, .confirm)
        XCTAssertTrue(settings.active(.claude, codexAvailable: true).isEmpty)
        link.targets = [.claude, .codex]
        settings.shared = [link]
        XCTAssertEqual(settings.active(.claude, codexAvailable: true), [link])
        let mention = PromptReference.server("Drive", link.alias, .claude, shared: true)
        XCTAssertThrowsError(try ToolRun(references: [mention]).referenceInstructions(for: .claude))
        let run = ToolRun(shared: [link], references: [mention])
        XCTAssertTrue(try run.referenceInstructions(for: .claude).contains(link.alias))
        XCTAssertThrowsError(try run.referenceInstructions(for: .agy))
        XCTAssertThrowsError(
            try ToolRun(
                muted: [Integration(.mcp, "demo").id], references: [.server("Demo", "demo", .agy, shared: false)]
            ).referenceInstructions(for: .agy))
        XCTAssertTrue(settings.active(.codex, codexAvailable: true).isEmpty)
        XCTAssertTrue(settings.active(.agy, codexAvailable: true).isEmpty)
        XCTAssertTrue(settings.active(.claude, codexAvailable: false).isEmpty)
        settings[.codex].muted.insert(drive.id)
        XCTAssertTrue(settings.active(.claude, codexAvailable: true).isEmpty)
        settings[.codex].muted = []
        let suite = "panel.tests." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(try JSONEncoder().encode(settings), forKey: ToolSettings.key)
        let server = try XCTUnwrap(SharedServer(id: link.id, target: .claude, prefs: prefs))
        XCTAssertTrue(server.allowed())
        settings[.claude].access = .text
        prefs.set(try JSONEncoder().encode(settings), forKey: ToolSettings.key)
        XCTAssertFalse(server.allowed())
        prefs.set(Data("broken".utf8), forKey: ToolSettings.key)
        XCTAssertTrue(Provider.allCases.allSatisfy { ToolSettings.load(prefs)[$0].access == .text })
    }

    func testOnlyExactConnectorToolsAreExposed() throws {
        func tool(_ name: String, _ source: String) -> Obj {
            ["name": name, "_meta": ["connector_id": source], "inputSchema": ["type": "object"]]
        }
        let link = try XCTUnwrap(SharedConnection(source: Integration(.app, "Drive", key: "drive_fixture", count: 1)))
        let rows: [Obj] = [
            ["name": "other", "tools": ["another": tool("another", "drive_fixture")]],
            [
                "name": "codex_apps",
                "tools": [
                    "read": tool("read", "drive_fixture"), "mail": tool("mail", "mail"),
                    "wrong": tool("fake", "drive_fixture"),
                ],
            ],
        ]
        XCTAssertEqual(Array(SharedServer.filter(rows, link).keys), ["read"])
        for url in ["https://a:b@site.test", "https://site.test/mcp?key=1", "http://site.test/mcp", "file:///tmp/test"]
        {
            XCTAssertNil(SharedConnection(title: "invalid", address: url))
        }
        XCTAssertNotNil(SharedConnection(title: "local", address: "http://127.0.0.1:9001/mcp"))
    }

    func testNativeOptionsAndTextFallback() throws {
        let run = ToolRun(muted: [Integration(.mcp, "demo").id, Integration(.app, "files").id])
        XCTAssertTrue(try run.codexArgs().contains("mcp_servers.demo.enabled=false"))
        XCTAssertTrue(try run.codexArgs().contains("apps.files.enabled=false"))
        XCTAssertThrowsError(try ToolRun(muted: [Integration(.mcp, "bad.key").id]).codexArgs())
        let args = run.claudeArgs(Choice("haiku", "low"), config: nil)
        XCTAssertTrue(args.contains("mcp__demo"))
        XCTAssertTrue(args.contains("mcp__files"))
        XCTAssertTrue(args.contains("manual"))
        let session = Conversation(.claude)
        let turn = Exchange(.chat, "/review")
        XCTAssertEqual(session.prompt(for: turn, connected: true), "/review")
        XCTAssertNotEqual(session.prompt(for: turn), "/review")
        let tools = IntegrationCatalog.agyMCP(
            "sample http enabled https://private.test/example\nother stdio disabled cmd")
        XCTAssertEqual(tools.map(\.name), ["sample", "other"])
        XCTAssertEqual(tools.map(\.enabled), [true, false])
        let grokTools = IntegrationCatalog.grokMCP(
            "  reason-network: /Users/me/.reason/bin/reason-network mcp\n  legacy: /bin/x (disabled)\n")
        XCTAssertEqual(grokTools.map(\.name), ["reason-network", "legacy"])
        XCTAssertEqual(grokTools.map(\.enabled), [true, false])
        let cursorTools = IntegrationCatalog.cursorMCP(
            "Context7: ready\nFigma: requires_authentication\nOld: disabled\n")
        XCTAssertEqual(cursorTools.map(\.name), ["Context7", "Figma", "Old"])
        XCTAssertEqual(cursorTools.map(\.enabled), [true, false, false])
        XCTAssertEqual(cursorTools[1].status, "로그인 필요")
        XCTAssertEqual(
            ToolRun(access: .full).grokArgs(Choice("grok-4.6", "high")),
            ["agent", "--no-leader", "-m", "grok-4.6", "--effort", "high", "--always-approve", "stdio"])
        XCTAssertEqual(
            ToolRun(access: .confirm).grokArgs(Choice("grok-4.6")),
            ["agent", "--no-leader", "-m", "grok-4.6", "stdio"])
    }

    func testApprovalsAreSingleUseAndUnknownRequestsFailClosed() throws {
        let approved = try NativeReply.codex(1, "item/permissions/requestApproval", ["permissions": ["network": true]])
        { _ in .allow("") }
        XCTAssertEqual((approved["result"] as? Obj)?["scope"] as? String, "turn")
        let declined = try NativeReply.codex(2, "item/fileChange/requestApproval", [:]) { _ in .deny }
        XCTAssertEqual((declined["result"] as? Obj)?["decision"] as? String, "decline")
        XCTAssertThrowsError(try NativeReply.codex(3, "unknown", [:]) { _ in .allow("") })
        let request: Obj = ["subtype": "can_use_tool", "tool_name": "Edit", "input": ["name": "example"]]
        let result = try NativeReply.claude(["request_id": "id", "request": request]) { _ in .deny }
        let reply = (result["response"] as? Obj)?["response"] as? Obj
        XCTAssertEqual(reply?["behavior"] as? String, "deny")
        func selection(_ options: [Obj]) -> String? {
            let result = NativeReply.acp(1, "session/request_permission", ["options": options]) { _ in .allow("") }
            let outcome = (result["result"] as? Obj)?["outcome"] as? Obj
            return outcome?["optionId"] as? String
        }
        let all = ["kind": "allow_always", "optionId": "all"]
        XCTAssertNil(selection([all]))
        XCTAssertEqual(selection([all, ["kind": "allow_once", "optionId": "one"]]), "one")
    }
}
