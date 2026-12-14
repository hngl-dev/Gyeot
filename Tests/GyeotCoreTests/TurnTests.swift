import Foundation
import XCTest

@testable import GyeotCore

final class TurnTests: XCTestCase {
    func testLiveHistoryDoesNotLoseNotesOrDuplicateDeltas() throws {
        var turn = Exchange(.chat, "first")
        turn.started = Date().addingTimeInterval(-594)
        turn.receive(.text("확인"))
        turn.receive(.text("확인하고 있습니다."))
        turn.receive(.messageBoundary)
        for n in 1...32 { turn.receive(.tool("작업 \(n)")) }
        turn.receive(.text("수정했습니다."))
        turn.receive(.tool("문서 읽기"))
        turn.receive(.text("결과"))
        turn.finish("결과")
        let saved = try JSONDecoder().decode(Exchange.self, from: JSONEncoder().encode(turn))
        XCTAssertEqual(saved.history.count, 35)
        XCTAssertEqual(saved.history.filter { $0.kind == .message }.map(\.text), ["확인하고 있습니다.", "수정했습니다."])
        XCTAssertEqual(saved.reply, "결과")
        XCTAssertEqual(saved.elapsed, 594)
        XCTAssertEqual(Exchange.duration(594), "9분 54초")
        turn.receive(.text("late"))
        XCTAssertEqual(turn.reply, "결과")
    }

    func testExistingHistoryAndForkKeepOnlyEarlierMessages() throws {
        var s = Conversation(.claude)
        s.draft = "private"
        s.project = "A"
        s.turns = [Exchange(.chat, "one"), Exchange(.chat, "two")]
        s.turns[0].stage = .done
        s.turns[0].activities = Array(repeating: "터미널 실행", count: 32)
        s.turns[0].reply = "first"
        let original = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(s))
        XCTAssertNil(original.turns[0].elapsed)
        XCTAssertEqual(original.turns[0].history.count, 32)
        let copy = try XCTUnwrap(original.branch(through: original.turns[0].id))
        XCTAssertNotEqual(original.id, copy.id)
        XCTAssertEqual(copy.project, "A")
        XCTAssertEqual(copy.draft, "")
        XCTAssertEqual(copy.turns.map(\.reply), ["first"])
        XCTAssertEqual(copy.provider, .claude)
        XCTAssertNil(original.branch(through: original.turns[1].id))
    }

    func testPermissionsArePerProviderAndNeverPromoteLegacyPreferences() throws {
        XCTAssertEqual(try JSONDecoder().decode(ToolAccess.self, from: Data("\"기존 권한 사용\"".utf8)), .confirm)
        XCTAssertEqual(ToolAccess.levels, [.confirm, .automatic, .full])
        let manual = ToolRun()
        let automatic = ToolRun(access: .automatic)
        let full = ToolRun(access: .full)
        XCTAssertEqual(manual.codexPermissions["approvalsReviewer"] as? String, "user")
        XCTAssertEqual(automatic.codexPermissions["approvalsReviewer"] as? String, "auto_review")
        XCTAssertEqual(full.codexPermissions["approvalPolicy"] as? String, "never")
        XCTAssertEqual(full.codexPermissions["sandbox"] as? String, "danger-full-access")
        XCTAssertTrue(automatic.claudeArgs(Choice("a"), config: nil).contains("auto"))
        XCTAssertTrue(full.claudeArgs(Choice("a"), config: nil).contains("bypassPermissions"))
        XCTAssertTrue(full.agyArgs.contains("--dangerously-skip-permissions"))
        XCTAssertFalse(automatic.agyArgs.contains("--dangerously-skip-permissions"))
        XCTAssertTrue(manual.helperScope.isEmpty)
        XCTAssertThrowsError(try ToolRun(access: .text).validate())
        var prefs = ToolSettings()
        prefs[.codex].access = .full
        let saved = try JSONDecoder().decode(ToolSettings.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(saved[.codex].access, .full)
        XCTAssertEqual(saved[.claude].access, .confirm)
        XCTAssertEqual(saved[.agy].access, .confirm)
    }

    func testOnlyApprovalsCanSkipPrompts() throws {
        let full = ToolRun(access: .full)
        let noDialog: ToolAsk = { q in
            full.authorize(q) { _ in
                XCTFail("Unexpected confirmation")
                return .deny
            }
        }
        let response = try NativeReply.codex(
            7, "item/commandExecution/requestApproval",
            ["command": "echo example", "availableDecisions": ["accept", "decline"]], noDialog)
        XCTAssertEqual((response["result"] as? Obj)?["decision"] as? String, "accept")
        XCTAssertEqual(full.authorize(ToolQuestion("답변", "입력", input: true)) { _ in .deny }, .deny)
        XCTAssertThrowsError(try NativeReply.codex(8, "unknown", [:], noDialog))
        let _ = try NativeReply.codex(
            9, "item/commandExecution/requestApproval",
            ["command": "echo sample", "availableDecisions": ["accept", "decline"]]
        ) { q in
            XCTAssertEqual(q.details, "echo sample")
            return .deny
        }
        XCTAssertEqual(
            NativeReply.activity(["type": "commandExecution", "command": "/bin/cat --private private-key"]),
            "터미널 실행 · cat")
        let _ = NativeReply.acp(
            1, "session/request_permission",
            [
                "toolCall": ["kind": "read"],
                "options": [["optionId": "one", "kind": "allow_once"]],
            ], access: .automatic
        ) { _ in
            XCTFail()
            return .deny
        }
    }

    func testUnifiedDiffCountsAndSensitivePaths() {
        let patch = """
            diff --git a/A.swift b/A.swift
            --- a/A.swift
            +++ b/A.swift
            @@ -1 +1,2 @@
            -one
            +two
            +++three
            diff --git a/.env b/.env
            --- a/.env
            +++ b/.env
            @@ -1 +1 @@
            -old
            +new
            """
        let value = TurnChanges(patch: patch)
        XCTAssertEqual(value.files.map(\.path), ["A.swift"])
        XCTAssertEqual(value.files.first?.added, 2)
        XCTAssertEqual(value.files.first?.removed, 1)
        XCTAssertFalse(value.canUndo)
        XCTAssertTrue(value.incomplete)
    }

    // 격리된 임시 저장소에 빈 트리 하나를 가져옵니다. 사용자 Git 설정과 프로젝트를 사용하지 않습니다.
    func testSeparateIndexDiffUndoAndWorktree() throws {
        let fm = FileManager.default
        let fixture = fm.temporaryDirectory.appendingPathComponent("panel-test-" + UUID().uuidString)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fixture) }
        @discardableResult func git(_ args: [String], input: String = "") throws -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.currentDirectoryURL = fixture
            p.environment = ["HOME": fixture.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1"]
            p.arguments = args
            let pipe = Pipe()
            let writer = Pipe()
            p.standardOutput = pipe
            p.standardInput = writer
            try p.run()
            writer.fileHandleForWriting.write(Data(input.utf8))
            writer.fileHandleForWriting.closeFile()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            return String(decoding: data, as: UTF8.self)
        }
        try git(["init", "-q", "-b", "main"])
        try git(
            ["fast-import", "--quiet"],
            input:
                "commit refs/heads/main\ncommitter Fixture <fixture@example.invalid> 1234567890 +0000\ndata 4\nbase\nM 100644 inline example.txt\ndata 5\nbase\n\n\ndone\n"
        )
        try git(["read-tree", "HEAD"])
        try git(["checkout-index", "--all"])
        let file = fixture.appendingPathComponent("example.txt")
        let other = fixture.appendingPathComponent("unrelated.txt")
        let new = fixture.appendingPathComponent("새 문서.txt")
        try "original draft\n".write(to: file, atomically: true, encoding: .utf8)
        try "unrelated\n".write(to: other, atomically: true, encoding: .utf8)
        try git(["add", "--", "unrelated.txt"])
        let index = try git(["ls-files", "--stage"])
        let capture = try ProjectCapture(folder: fixture)
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        try "new\n".write(to: new, atomically: true, encoding: .utf8)
        let result = try capture.finish()
        XCTAssertEqual(result.files.map(\.path).sorted(), ["example.txt", "새 문서.txt"])
        XCTAssertEqual(result.files.reduce(0) { $0 + $1.added }, 3)
        XCTAssertEqual(result.files.reduce(0) { $0 + $1.removed }, 1)
        XCTAssertTrue(result.canUndo)
        XCTAssertEqual(try git(["ls-files", "--stage"]), index)
        let encoded = try JSONEncoder().encode(result)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("unrelated.txt"))
        let copy = try JSONDecoder().decode(TurnChanges.self, from: encoded)
        try "another edit\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try copy.undo(in: fixture))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "another edit\n")
        let worktree = try copy.worktree(in: fixture)
        defer {
            // 이 테스트가 소유한 임시 저장소와 그 워크트리만 정리합니다.
            if worktree.lastPathComponent == fixture.lastPathComponent {
                let parent = worktree.deletingLastPathComponent()
                try? fm.removeItem(at: worktree)
                if parent.lastPathComponent.hasPrefix("panel-") { _ = rmdir(parent.path) }
            }
        }
        XCTAssertEqual(
            try String(contentsOf: worktree.appendingPathComponent("example.txt"), encoding: .utf8), "one\ntwo\n")
        XCTAssertTrue(fm.fileExists(atPath: worktree.appendingPathComponent("새 문서.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: worktree.appendingPathComponent("unrelated.txt").path))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "another edit\n")
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        try copy.undo(in: fixture)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original draft\n")
        XCTAssertFalse(fm.fileExists(atPath: new.path))
        XCTAssertEqual(try git(["ls-files", "--stage"]), index)
    }
}
