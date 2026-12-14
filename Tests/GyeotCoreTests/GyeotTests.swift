import AppKit
import XCTest

@testable import GyeotCore

final class GyeotTests: XCTestCase {
    func testEffortPassesThroughWithoutDowngrade() throws {
        for level in ["low", "medium", "high", "xhigh", "max", "ultra", "persistent"] {
            let codex = Model("model", "Model", [level])
            let chosen = try codex.resolved(Choice("model", level))
            let turn = ProviderClient.turnParameters("t", chosen, "안녕")
            XCTAssertEqual(turn["effort"] as? String, level)
            XCTAssertEqual(turn["model"] as? String, codex.id)
            XCTAssertEqual((turn["input"] as? [[String: String]])?.first?["text"], "안녕")
        }
        XCTAssertNil(ProviderClient.turnParameters("t", Choice("a"), "q")["effort"])
        for level in ["low", "medium", "high", "xhigh", "max"] {
            XCTAssertEqual(
                ProviderClient.command(.claude, Choice("haiku", level)), ["--model", "haiku", "--effort", level])
        }
        XCTAssertEqual(ProviderClient.command(.claude, Choice("a")), ["--model", "a"])
    }
    func testAntigravityKeepsExactVariantAndRestrictions() throws {
        let rows = Model.google(
            """
            Fetching available models...
            gemini-4-hydrogen-xhigh Gemini 4 Hydrogen (XHigh)
            gemini-4-hydrogen-low Gemini 4 Hydrogen (Low)
            gemini-4-hydrogen-high Gemini 4 Hydrogen (High)
            gemini-4-hydrogen-medium Gemini 4 Hydrogen (Medium)
            gemini-4-carbon-low Gemini 4 Carbon (Low)
            gemini-pro-orchestrator Orchestrator (Carbon)
            """)
        XCTAssertEqual(rows.count, 3)
        let model = try XCTUnwrap(rows.first)
        XCTAssertEqual(model.name, "Gemini 4 Hydrogen")
        XCTAssertEqual(model.levels, ["low", "medium", "high", "xhigh"])
        for level in model.levels {
            let c = try model.resolved(Choice(model.id, level))
            let args = ProviderClient.command(.agy, c)
            XCTAssertEqual(Array(args.prefix(4)), ["--model", "gemini-4-hydrogen-" + level, "--effort", level])
            XCTAssertTrue(args.contains("plan"))
            let settings = try XCTUnwrap(args.firstIndex(of: "--settings"))
            let permissions = try JSONDecoder().decode(
                [String: [String: [String]]].self, from: Data(args[settings + 1].utf8))
            let denied = try XCTUnwrap(permissions["permissions"]?["deny"])
            for tool in ["read_file", "write_file", "command", "mcp", "unsandboxed"] {
                XCTAssertTrue(denied.contains(tool + "(*)"))
            }
        }
        XCTAssertThrowsError(try model.resolved(Choice(model.id)))
        XCTAssertThrowsError(try rows[1].resolved(Choice(rows[1].id, "medium")))
        XCTAssertTrue(rows[2].levels.isEmpty)
    }
    func testGrokAndCursorOAuthContractsAndModels() throws {
        XCTAssertEqual(Provider.grok.executable, "grok")
        XCTAssertEqual(Provider.grok.loginArgs, ["login", "--oauth"])
        XCTAssertEqual(Provider.grok.statusArgs, ["models"])
        XCTAssertTrue(Provider.grok.usesACP)

        XCTAssertEqual(Provider.cursor.executable, "cursor-agent")
        XCTAssertEqual(Provider.cursor.loginArgs, ["login"])
        XCTAssertEqual(Provider.cursor.statusArgs, ["status"])
        XCTAssertTrue(Provider.cursor.usesACP)

        XCTAssertFalse(
            ProviderClient.isGrokAuthenticated("You are not authenticated.\n\nAvailable models:\n  * grok-4.6 (default)"))
        XCTAssertTrue(ProviderClient.isGrokAuthenticated("Default model: grok-4.6\n\nAvailable models:\n  * grok-4.6 (default)\n  - grok-4.5"))

        XCTAssertFalse(ProviderClient.isCursorAuthenticated("Not logged in\n"))
        XCTAssertTrue(ProviderClient.isCursorAuthenticated("✓ Logged in as user@example.com\n"))

        let grokInit: Obj = [
            "_meta": [
                "modelState": [
                    "currentModelId": "grok-4.6",
                    "availableModels": [
                        [
                            "modelId": "grok-4.6",
                            "name": "Grok 4.6",
                            "_meta": [
                                "reasoningEffort": "high",
                                "reasoningEfforts": [
                                    ["id": "xhigh", "default": false],
                                    ["id": "high", "default": true],
                                    ["id": "medium", "default": false],
                                    ["id": "low", "default": false],
                                ],
                            ],
                        ],
                        [
                            "modelId": "grok-4.5",
                            "name": "Grok 4.5",
                            "_meta": [
                                "reasoningEfforts": [
                                    ["id": "high", "default": true],
                                    ["id": "low", "default": false],
                                ],
                            ],
                        ],
                    ],
                ]
            ]
        ]
        let grokModels = Model.grok(grokInit)
        XCTAssertEqual(grokModels.count, 2)
        let g46 = try XCTUnwrap(grokModels.first)
        XCTAssertEqual(g46.id, "grok-4.6")
        XCTAssertEqual(g46.name, "Grok 4.6")
        XCTAssertTrue(g46.recommended)
        XCTAssertEqual(g46.levels, ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(g46.defaultEffort, "high")
        let grokArgs = ProviderClient.command(.grok, try g46.resolved(Choice("grok-4.6", "high")))
        XCTAssertEqual(Array(grokArgs.prefix(4)), ["--model", "grok-4.6", "--effort", "high"])
        XCTAssertTrue(grokArgs.contains("streaming-messages-json"))
        XCTAssertTrue(grokArgs.contains("--tools"))
        XCTAssertTrue(grokArgs.contains("--disable-web-search"))
        XCTAssertTrue(grokArgs.contains("--no-subagents"))

        let cliFallback = Model.grokCLI("Default model: grok-4.6\nAvailable models:\n  * grok-4.6 (default)\n  - grok-4.5")
        XCTAssertEqual(cliFallback.map(\.id), ["grok-4.6", "grok-4.5"])
        XCTAssertTrue(cliFallback[0].recommended)
        XCTAssertFalse(cliFallback[1].recommended)

        let cursorSession: Obj = [
            "models": [
                "availableModels": [
                    ["modelId": "default[]", "name": "Auto"],
                    ["modelId": "grok-4.7[context=256k,reasoning_effort=high,fast=true]", "name": "grok-4.7"],
                    ["modelId": "claude-opus-5-5[context=300k,effort=medium,fast=false]", "name": "claude-opus-5-5"],
                    ["modelId": "gpt-6.2-sol[context=272k,reasoning=high,fast=false]", "name": "gpt-6.2-sol"],
                ]
            ]
        ]
        let cursorModels = Model.cursor(cursorSession)
        XCTAssertEqual(cursorModels.count, 4)
        XCTAssertEqual(cursorModels[0].id, "default[]")
        XCTAssertEqual(cursorModels[0].name, "Auto")
        XCTAssertTrue(cursorModels[0].recommended)
        XCTAssertEqual(cursorModels[1].name, "Grok 4.7")
        XCTAssertEqual(cursorModels[2].name, "Claude Opus 5.5")
        XCTAssertEqual(cursorModels[3].name, "GPT-6.2 Sol")

        XCTAssertEqual(Provider.codex.logoutArgs, ["logout"])
        XCTAssertEqual(Provider.claude.logoutArgs, ["auth", "logout"])
        XCTAssertEqual(Provider.agy.logoutArgs, ["logout"])
        XCTAssertEqual(Provider.grok.logoutArgs, ["logout"])
        XCTAssertEqual(Provider.cursor.logoutArgs, ["logout"])

        XCTAssertEqual(ProviderClient.accountLabel(.codex, statusOutput: "Logged in using ChatGPT\n"), "ChatGPT")
        XCTAssertEqual(
            ProviderClient.accountLabel(
                .claude, statusOutput: "", raw: Data(#"{"loggedIn":true,"email":"dev@example.com"}"#.utf8)),
            "dev@example.com")
        XCTAssertEqual(
            ProviderClient.accountLabel(.agy, statusOutput: "Signed in as dev@example.com (Google OAuth)."),
            "dev@example.com")
        XCTAssertEqual(
            ProviderClient.accountLabel(.grok, statusOutput: "You are logged in with grok.com.\n\nDefault model: grok-4.7"),
            "grok.com")
        XCTAssertEqual(
            ProviderClient.accountLabel(.cursor, statusOutput: "✓ Logged in as dev@example.com\n"),
            "dev@example.com")

        XCTAssertEqual(
            ProviderClient.extractAuthURL("Open this URL:\n  https://auth.x.ai/oauth2/authorize?state=123\n")?.host,
            "auth.x.ai")
        XCTAssertEqual(
            ProviderClient.extractAuthURL("Link: https://cursor.com/loginDeepControl?uuid=abc.")?.absoluteString,
            "https://cursor.com/loginDeepControl?uuid=abc")
        XCTAssertNil(ProviderClient.extractAuthURL("http://insecure.local/callback"))
    }
    func testRejectsWrongProviderModelAndUnsupportedEffort() throws {
        let model = Model("haiku", "Haiku", ["low", "high"])
        XCTAssertThrowsError(try model.resolved(Choice("other", "low")))
        XCTAssertThrowsError(try model.resolved(Choice("haiku", "max")))
        XCTAssertEqual(try model.resolved(Choice("haiku")), Choice("haiku"))
    }
    func testProviderErrorsAreDistinct() {
        XCTAssertEqual(ConnectionError.classify("RESOURCE_EXHAUSTED model limit"), .quota)
        XCTAssertEqual(ConnectionError.classify("auth token expired"), .login)
        XCTAssertEqual(ConnectionError.classify("unsupported effort"), .unsupported)
        XCTAssertEqual(ConnectionError.classify("network"), .disconnected)
    }
    func testStoppedJobCannotLaunchAProcess() {
        let client = ProviderClient()
        client.stop()
        XCTAssertThrowsError(
            try client.run(provider: .codex, choice: Choice("synthetic"), prompt: "test") { _ in XCTFail() }
        ) {
            XCTAssertEqual($0 as? ConnectionError, .stopped)
        }
    }
    func testDoubleFnAndInterveningKey() {
        var chord = ShiftCommandChord()
        for _ in 0..<30 {
            XCTAssertFalse(chord.update(keyCode: 63, flags: .function))
            XCTAssertFalse(chord.update(keyCode: 63, flags: []))
            XCTAssertFalse(chord.update(keyCode: 63, flags: .function))
            XCTAssertFalse(chord.update(keyCode: 63, flags: []))
            XCTAssertFalse(chord.update(keyCode: 55, flags: .command))
            XCTAssertFalse(chord.update(keyCode: 63, flags: [.command, .function]))
            XCTAssertFalse(chord.update(keyCode: 55, flags: .function))
            XCTAssertFalse(chord.update(keyCode: 63, flags: []))
        }
    }
    func testFnLongPressAndTimeout() {
        var chord = ShiftCommandChord()
        for _ in 0..<60 { XCTAssertFalse(chord.update(keyCode: 63, flags: .function)) }
        XCTAssertFalse(chord.update(keyCode: 63, flags: []))
        XCTAssertFalse(chord.update(keyCode: 54, flags: .command))
        XCTAssertFalse(chord.update(keyCode: 54, flags: []))
    }
    func testKarabinerF13AcceptsOnlyLeftShiftWithOrWithoutFunctionFlag() {
        let left = NSEvent.ModifierFlags(rawValue: 0x02).union(.shift)
        let right = NSEvent.ModifierFlags(rawValue: 0x04).union(.shift)
        var hotKey = ShiftF13HotKey()
        for flags in [
            NSEvent.ModifierFlags(), .shift, right, right.union(.function), left.union(right),
            left.union(.command), left.union(.control), left.union(.option),
        ] {
            XCTAssertFalse(hotKey.update(pressed: true, flags: flags))
            XCTAssertFalse(hotKey.update(pressed: false, flags: []))
        }
        for flags in [left, left.union(.function), left.union(.capsLock), .init(rawValue: 0x2082_0002)] {
            XCTAssertTrue(hotKey.update(pressed: true, flags: flags))
            XCTAssertFalse(hotKey.update(pressed: false, flags: flags))
        }
    }

    func testKarabinerF13TogglesOnlyOnceUntilRelease() {
        var hotKey = ShiftF13HotKey()
        let flags = NSEvent.ModifierFlags(rawValue: 0x02).union(.shift)
        XCTAssertTrue(hotKey.update(pressed: true, flags: flags))
        for _ in 0..<20 {
            XCTAssertFalse(hotKey.update(pressed: true, flags: flags))
        }
        XCTAssertFalse(hotKey.update(pressed: false, flags: []))
        XCTAssertTrue(hotKey.update(pressed: true, flags: flags))
    }

    func testShiftCommandInBothOrdersOncePerPress() {
        for sided in [true, false] {
            var chord = ShiftCommandChord()
            let shift = NSEvent.ModifierFlags.shift.union(.init(rawValue: sided ? 0x02 : 0))
            let command = NSEvent.ModifierFlags.command.union(.init(rawValue: sided ? 0x10 : 0))
            for first in [UInt16(56), 54] {
                let second: UInt16 = first == 56 ? 54 : 56
                XCTAssertFalse(chord.update(keyCode: first, flags: first == 56 ? shift : command))
                XCTAssertTrue(chord.update(keyCode: second, flags: shift.union(command)))
                XCTAssertFalse(chord.update(keyCode: second, flags: shift.union(command)))
                XCTAssertFalse(chord.update(keyCode: first, flags: second == 56 ? shift : command))
                XCTAssertFalse(chord.update(keyCode: second, flags: []))
            }
        }
    }

    func testOnlyLeftShiftAndRightCommandAreAccepted() {
        for shift in [UInt16(56), 60] {
            for command in [UInt16(54), 55] {
                for shiftFirst in [false, true] {
                    for sided in [false, true] {
                        var chord = ShiftCommandChord()
                        let s = NSEvent.ModifierFlags.shift.union(.init(rawValue: sided ? (shift == 56 ? 2 : 4) : 0))
                        let c = NSEvent.ModifierFlags.command.union(
                            .init(rawValue: sided ? (command == 54 ? 16 : 8) : 0))
                        XCTAssertFalse(chord.update(keyCode: shiftFirst ? shift : command, flags: shiftFirst ? s : c))
                        XCTAssertEqual(
                            chord.update(keyCode: shiftFirst ? command : shift, flags: s.union(c)),
                            shift == 56 && command == 54)
                    }
                }
            }
        }
    }

    func testShiftCommandRejectsExtraKeysAndRecovers() {
        let right = NSEvent.ModifierFlags(rawValue: 0x10).union(.command)
        let left = NSEvent.ModifierFlags(rawValue: 0x02).union(.shift)
        let both = right.union(left)
        for modifier in [
            NSEvent.ModifierFlags.control, .option, .function, .init(rawValue: 0x04), .init(rawValue: 0x08),
        ] {
            var chord = ShiftCommandChord()
            XCTAssertFalse(chord.update(keyCode: 54, flags: right.union(modifier)))
            XCTAssertFalse(chord.update(keyCode: 56, flags: both.union(modifier)))
            XCTAssertFalse(chord.update(keyCode: 58, flags: both))
            XCTAssertFalse(chord.update(keyCode: 54, flags: []))
            XCTAssertTrue(chord.update(keyCode: 54, flags: both))
        }
    }

    func testPreviousCommandFnShortcutStaysOff() {
        var chord = ShiftCommandChord()
        XCTAssertFalse(chord.update(keyCode: 54, flags: .command))
        XCTAssertFalse(chord.update(keyCode: 63, flags: [.command, .function]))
        XCTAssertFalse(chord.update(keyCode: 54, flags: .function))
        XCTAssertFalse(chord.update(keyCode: 54, flags: [.command, .function]))
        XCTAssertFalse(chord.update(keyCode: 63, flags: .command))
        XCTAssertFalse(chord.update(keyCode: 54, flags: []))
    }
    private let example = """
        {"tasks":[{"key":"T1","title":"정리","output":"분류","criteria":"선택","requires":[],"done":true},{"key":"T2","title":"보관","output":"이동","criteria":"완료","requires":["T1"]}]}
        """
    func testTaskDraftDoesNotInheritCompletion() throws {
        var turn = Exchange(.tasks, "목록")
        turn.finish("```json\n" + example + "\n```")
        let rows = try XCTUnwrap(turn.steps)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.done, false)
        XCTAssertTrue(turn.markdown.contains("- [ ] **T1"))
        XCTAssertEqual(turn.stage, .done)
        XCTAssertFalse(turn.confirmed)
        XCTAssertFalse(turn.summary.contains("requires"))
    }
    func testDependenciesRejectReorderDeleteCyclesAndDuplicateKeys() throws {
        let list = try XCTUnwrap(Step.parse(example))
        XCTAssertNil(Step.validate(list))
        XCTAssertNotNil(Step.validate([list[1], list[0]]))
        XCTAssertNotNil(Step.validate([list[1]]))
        XCTAssertNotNil(Step.validate([list[0], list[0]]))
        var bad = list
        bad[0].requires = ["T2"]
        XCTAssertNotNil(Step.validate(bad))
        bad[0].requires = []
        bad[1].requires = ["T1", "T1"]
        XCTAssertNotNil(Step.validate(bad))
        bad[1].requires = []
        XCTAssertNil(Step.validate(bad))
    }
    func testBrokenTaskKeptAsTextAndEmptyReplyFails() {
        var turn = Exchange(.tasks, "작업")
        turn.finish("원문")
        XCTAssertNil(turn.steps)
        XCTAssertEqual(turn.markdown, "원문")
        turn.finish("  ")
        XCTAssertEqual(turn.stage, .failed)
    }
    func testOnlySelectedReportIsRevised() {
        var s = Conversation(.claude, .plan)
        var source = Exchange(.plan, "요청")
        source.finish("보고서 원본")
        var prior = Exchange(.chat, "다른 질문")
        prior.finish("다른 답변")
        var stopped = Exchange(.chat, "중지된 질문")
        stopped.reply = "보내지 말 것"
        stopped.stage = .stopped
        s.turns = [source, prior, stopped]
        let revised = s.prompt(for: Exchange(.plan, "변경", parent: source.id))
        XCTAssertTrue(revised.contains("보고서 원본"))
        XCTAssertFalse(revised.contains("다른 질문"))
        let next = s.prompt(for: Exchange(.tasks, "정리"))
        XCTAssertTrue(next.contains("다른 답변"))
        XCTAssertFalse(next.contains("보내지 말 것"))
        XCTAssertFalse(Conversation(.agy).prompt(for: Exchange(.chat, "다시")).contains("보고서 원본"))
    }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GyeotChecks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }
    func testSQLiteRecoveryDraftsAndRemoval() throws {
        let path = try folder()
        let store = try LocalStore(folder: path)
        var s = Conversation()
        s.draft = "임시 채팅"
        s.mode = .tasks
        s.draft = "임시 태스크"
        var t = Exchange(.chat, "요청", model: "모델")
        t.reply = "일부"
        t.stage = .writing
        t.effort = "high"
        s.turns = [t]
        try store.save(s)
        let restored = try LocalStore(folder: path).all()
        var saved = try XCTUnwrap(restored.first)
        XCTAssertEqual(saved.draft, "임시 태스크")
        saved.mode = .chat
        XCTAssertEqual(saved.draft, "임시 채팅")
        XCTAssertFalse(saved.active)
        XCTAssertEqual(saved.turns.last?.stage, .uncertain)
        XCTAssertEqual(saved.turns.last?.reply, "일부")
        XCTAssertEqual(saved.turns.last?.effort, "high")
        try store.remove(s.id)
        XCTAssertTrue(try store.all().isEmpty)
    }
    func testBlankDraftIsRemovedAndOtherSessionSurvives() throws {
        let db = try LocalStore(folder: folder())
        var a = Conversation(.claude)
        var b = Conversation(.codex)
        a.draft = "첫 번째"
        b.draft = "두 번째"
        try db.save(a)
        try db.save(b)
        a.draft = ""
        try db.save(a)
        XCTAssertEqual(try db.all().map(\.id), [b.id])
    }
    func testInvalidStoreIsNotOverwritten() throws {
        let path = try folder()
        let file = path.appendingPathComponent("Gyeot.sqlite")
        let data = Data("invalid-store".utf8)
        try data.write(to: file)
        XCTAssertThrowsError(try LocalStore(folder: path))
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertThrowsError(try LocalStore(folder: file))
    }
}
