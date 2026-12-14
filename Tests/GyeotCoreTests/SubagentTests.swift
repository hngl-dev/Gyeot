import Foundation
import XCTest

@testable import GyeotCore

final class SubagentTests: XCTestCase {
    func testClaudeParallelBackgroundSubagentsIsolateEventsAndLifecycle() throws {
        var parser = ClaudeStreamParser()
        var events = [ProviderEvent]()
        let emit: (ProviderEvent) -> Void = { events.append($0) }

        // 1. Parent announces and spawns 4 FE workers in parallel.
        let spawnMessage: Obj = [
            "type": "assistant",
            "parent_tool_use_id": NSNull(),
            "session_id": "sess-main",
            "message": [
                "role": "assistant",
                "content": [
                    ["type": "text", "text": "FE 작업자 4명을 띄웁니다."],
                    [
                        "type": "tool_use", "id": "toolu_w1", "name": "Agent",
                        "input": [
                            "name": "fe-1", "description": "CSO 모달 수정", "prompt": "CSO 모달 버그 수정",
                            "run_in_background": true,
                        ],
                    ],
                    [
                        "type": "tool_use", "id": "toolu_w2", "name": "Agent",
                        "input": [
                            "description": "어드민 테이블 정렬", "prompt": "어드민 테이블 수정", "run_in_background": true,
                        ],
                    ],
                    [
                        "type": "tool_use", "id": "toolu_w3", "name": "Agent",
                        "input": [
                            "description": "EDI 검증 로직", "prompt": "EDI 검증 수정", "run_in_background": true,
                        ],
                    ],
                    [
                        "type": "tool_use", "id": "toolu_w4", "name": "Agent",
                        "input": [
                            "description": "설정 페이지 테스트", "prompt": "설정 테스트 수정", "run_in_background": true,
                        ],
                    ],
                ],
            ],
        ]
        let out1 = try parser.consume(spawnMessage, emit: emit)
        if case .result = out1 { XCTFail("Unexpected result") }

        let started = events.compactMap { event -> SubagentInfo? in
            if case .subagentStarted(let info) = event { return info }
            return nil
        }
        XCTAssertEqual(started.map(\.id), ["toolu_w1", "toolu_w2", "toolu_w3", "toolu_w4"])
        XCTAssertEqual(started[0].title, "fe-1 · CSO 모달 수정")
        XCTAssertEqual(started[1].title, "어드민 테이블 정렬")
        XCTAssertTrue(started.allSatisfy { $0.parentID == nil })

        // 2. task_started for workers + a local_bash task that must be ignored.
        for (i, id) in ["toolu_w1", "toolu_w2", "toolu_w3", "toolu_w4"].enumerated() {
            _ = try parser.consume(
                [
                    "type": "system", "subtype": "task_started", "task_id": "task_\(i + 1)",
                    "tool_use_id": id, "task_type": "local_agent", "is_backgrounded": true,
                    "description": "Worker \(i + 1)",
                ], emit: emit)
        }
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_started", "task_id": "bash_1",
                "tool_use_id": "toolu_bash", "task_type": "local_bash", "is_backgrounded": true,
                "description": "npm run dev",
            ], emit: emit)

        // 3. Immediate async launch tool_result must NOT finish the background workers.
        _ = try parser.consume(
            [
                "type": "user", "parent_tool_use_id": NSNull(),
                "message": [
                    "role": "user",
                    "content": [
                        [
                            "type": "tool_result", "tool_use_id": "toolu_w1",
                            "content": [["type": "text", "text": "Async agent launched successfully.\nagentId: task_1"]],
                        ]
                    ],
                ],
            ], emit: emit)
        XCTAssertFalse(
            events.contains {
                if case .subagentFinished = $0 { return true }
                return false
            })

        // 4. Subagent messages & tools MUST stay isolated from parent turn, and capture actual subagent model.
        events.removeAll()
        _ = try parser.consume(
            [
                "type": "assistant", "parent_tool_use_id": "toolu_w1",
                "message": [
                    "role": "assistant",
                    "model": "claude-sonnet-5-5",
                    "content": [
                        ["type": "text", "text": "Before the fix, exactly the 8 new tests fail."],
                        [
                            "type": "tool_use", "id": "toolu_child_cmd", "name": "Bash",
                            "input": ["command": "pnpm test"],
                        ],
                    ],
                ],
            ], emit: emit)
        XCTAssertTrue(
            events.contains {
                if case .subagentUpdate(let id, _, _, let model, _, _) = $0 {
                    return id == "toolu_w1" && model == "claude-sonnet-5-5"
                }
                return false
            })
        _ = try parser.consume(
            [
                "type": "user", "parent_tool_use_id": "toolu_w1", "agent_id": "task_1",
                "message": [
                    "role": "user",
                    "content": [["type": "tool_result", "tool_use_id": "toolu_child_cmd", "content": "ok"]],
                ],
            ], emit: emit)

        // Verify zero parent .text or .tool events leaked.
        for event in events {
            switch event {
            case .text, .tool, .toolFinished:
                XCTFail("Subagent event leaked into parent stream: \(event)")
            default:
                break
            }
        }
        let childEvents = events.compactMap { event -> ProviderEvent? in
            if case .subagentEvent(let id, let inner) = event, id == "toolu_w1" { return inner }
            return nil
        }
        XCTAssertEqual(childEvents.count, 3)

        // 4b. Intermediate result emitted while background agents are still running must NOT terminate the turn.
        let earlyResult = try parser.consume(
            [
                "type": "result", "subtype": "success", "is_error": false,
                "result": "백그라운드 작업자 4명을 실행했고 완료를 기다리는 중입니다.",
            ], emit: emit)
        if case .result = earlyResult {
            XCTFail("Must not return early result while background subagents are active")
        }

        // 5. task_updated followed by task_notification completes workers cleanly.
        events.removeAll()
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_updated", "task_id": "task_1",
                "patch": ["status": "completed"],
            ], emit: emit)
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_notification", "task_id": "task_1",
                "tool_use_id": "toolu_w1", "status": "completed", "summary": "CSO 모달 수정 완료",
            ], emit: emit)
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_notification", "task_id": "task_2",
                "tool_use_id": "toolu_w2", "status": "failed", "summary": "빌드 오류",
            ], emit: emit)
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_notification", "task_id": "task_3",
                "tool_use_id": "toolu_w3", "status": "completed", "summary": "EDI 완료",
            ], emit: emit)
        // Simulate Turn 2 starting right after w1..w3 finished, while w4 finishes during Turn 2's TTFT.
        _ = try parser.consume(
            ["type": "system", "subtype": "status", "status": "requesting"], emit: emit)
        _ = try parser.consume(
            [
                "type": "system", "subtype": "task_notification", "task_id": "task_4",
                "tool_use_id": "toolu_w4", "status": "completed", "summary": "설정 완료",
            ], emit: emit)
        let staleTurnResult = try parser.consume(
            [
                "type": "result", "subtype": "success", "is_error": false,
                "result": "w4는 아직 진행 중입니다.",
            ], emit: emit)
        if case .result = staleTurnResult {
            XCTFail("Turn started before latest task_notification must not end parent session")
        }

        // Coalesced empty result right after background tasks finish must keep waiting for real final result.
        let emptyAfterBg = try parser.consume(
            ["type": "result", "subtype": "success", "is_error": false, "result": ""], emit: emit)
        if case .result = emptyAfterBg {
            XCTFail("Empty coalesced result after background subagents must not finish turn")
        }

        let finished = events.compactMap { event -> (String, SubagentState, String?)? in
            if case .subagentFinished(let id, let state, let summary) = event { return (id, state, summary) }
            return nil
        }
        XCTAssertTrue(finished.contains { $0.0 == "toolu_w1" && $0.1 == .done && $0.2 == "CSO 모달 수정 완료" })
        XCTAssertTrue(finished.contains { $0.0 == "toolu_w2" && $0.1 == .failed && $0.2 == "빌드 오류" })

        // Final turn starts after all notifications, then finishes cleanly.
        _ = try parser.consume(
            ["type": "system", "subtype": "status", "status": "requesting"], emit: emit)
        _ = try parser.consume(
            [
                "type": "stream_event", "parent_tool_use_id": NSNull(),
                "event": ["type": "message_start"],
            ], emit: emit)
        let finalOutcome = try parser.consume(
            ["type": "result", "subtype": "success", "is_error": false, "result": "전체 작업 완료"], emit: emit)
        guard case .result(let text) = finalOutcome else {
            return XCTFail("Expected final result")
        }
        XCTAssertEqual(text, "전체 작업 완료")
    }

    func testClaudeSyncSubagentAndNestedSubagent() throws {
        var parser = ClaudeStreamParser()
        var events = [ProviderEvent]()
        let emit: (ProviderEvent) -> Void = { events.append($0) }

        _ = try parser.consume(
            [
                "type": "assistant", "parent_tool_use_id": NSNull(),
                "message": [
                    "role": "assistant",
                    "content": [
                        [
                            "type": "tool_use", "id": "toolu_outer", "name": "Task",
                            "input": ["description": "상위 조사", "prompt": "조사해 줘"],
                        ]
                    ],
                ],
            ], emit: emit)
        _ = try parser.consume(
            [
                "type": "assistant", "parent_tool_use_id": "toolu_outer",
                "message": [
                    "role": "assistant",
                    "content": [
                        [
                            "type": "tool_use", "id": "toolu_inner", "name": "Agent",
                            "input": ["description": "하위 조사", "prompt": "세부 확인"],
                        ]
                    ],
                ],
            ], emit: emit)
        _ = try parser.consume(
            [
                "type": "user", "parent_tool_use_id": NSNull(),
                "message": [
                    "role": "user",
                    "content": [
                        ["type": "tool_result", "tool_use_id": "toolu_outer", "content": "조사 결과 요약"]
                    ],
                ],
            ], emit: emit)

        let started = events.compactMap { event -> SubagentInfo? in
            if case .subagentStarted(let info) = event { return info }
            return nil
        }
        XCTAssertEqual(started.count, 2)
        XCTAssertNil(started[0].parentID)
        XCTAssertEqual(started[1].id, "toolu_inner")
        XCTAssertEqual(started[1].parentID, "toolu_outer")

        XCTAssertTrue(
            events.contains {
                if case .subagentFinished(let id, let state, let summary) = $0 {
                    return id == "toolu_outer" && state == .done && summary == "조사 결과 요약"
                }
                return false
            })
    }

    func testCodexSubagentThreadsDoNotTerminateMainTurn() throws {
        var parser = CodexStreamParser(mainThreadID: "thread-main")
        var events = [ProviderEvent]()
        let emit: (ProviderEvent) -> Void = { events.append($0) }

        // Child thread started notification
        let r1 = try parser.consume(
            method: "thread/started",
            params: [
                "thread": [
                    "id": "thread-sub-1",
                    "parentThreadId": "thread-main",
                    "agentNickname": "Planck",
                    "agentRole": "worker",
                    "preview": "FE 이슈 1 수정",
                    "model": "gpt-6.2-sol",
                    "reasoningEffort": "xhigh",
                ]
            ], emit: emit)
        if case .completed = r1 { XCTFail("Should not complete") }

        // Collab tool item updates states & spawns second worker
        _ = try parser.consume(
            method: "item/completed",
            params: [
                "threadId": "thread-main",
                "turnId": "turn-1",
                "item": [
                    "id": "collab-1",
                    "type": "collabAgentToolCall",
                    "tool": "spawnAgent",
                    "status": "completed",
                    "senderThreadId": "thread-main",
                    "receiverThreadIds": ["thread-sub-1", "thread-sub-2"],
                    "prompt": "FE 이슈 2 수정",
                    "model": "gpt-6.2-sol",
                    "agentsStates": [
                        "thread-sub-1": ["status": "running", "message": NSNull()],
                        "thread-sub-2": ["status": "running", "message": NSNull()],
                    ],
                ],
            ], emit: emit)

        // Subagent delta & turn/completed must NOT terminate the main turn.
        _ = try parser.consume(
            method: "item/agentMessage/delta",
            params: ["threadId": "thread-sub-1", "itemId": "msg-sub-1", "delta": "작업 완료했습니다."], emit: emit)
        let subDone = try parser.consume(
            method: "turn/completed",
            params: ["threadId": "thread-sub-1", "turn": ["status": "completed"]], emit: emit)
        if case .completed = subDone { XCTFail("Subagent turn/completed must not end main turn") }

        // Wait collab item marks second worker errored.
        _ = try parser.consume(
            method: "item/completed",
            params: [
                "threadId": "thread-main",
                "turnId": "turn-1",
                "item": [
                    "id": "collab-2",
                    "type": "collabAgentToolCall",
                    "tool": "wait",
                    "status": "completed",
                    "senderThreadId": "thread-main",
                    "receiverThreadIds": ["thread-sub-2"],
                    "agentsStates": [
                        "thread-sub-2": ["status": "errored", "message": "테스트 실패"]
                    ],
                ],
            ], emit: emit)

        // Main thread final answer & completion.
        _ = try parser.consume(
            method: "item/completed",
            params: [
                "threadId": "thread-main",
                "item": [
                    "id": "msg-main", "type": "agentMessage", "phase": "final_answer", "text": "메인 요약입니다.",
                ],
            ], emit: emit)
        let mainDone = try parser.consume(
            method: "turn/completed",
            params: ["threadId": "thread-main", "turn": ["status": "completed"]], emit: emit)
        guard case .completed(let answer) = mainDone else {
            return XCTFail("Main turn should complete")
        }
        XCTAssertEqual(answer, "메인 요약입니다.")

        let started = events.compactMap { event -> SubagentInfo? in
            if case .subagentStarted(let info) = event { return info }
            return nil
        }
        XCTAssertEqual(started.map(\.id), ["thread-sub-1", "thread-sub-2"])
        XCTAssertEqual(started[0].title, "Planck · worker")
        XCTAssertEqual(started[0].model, "gpt-6.2-sol")
        XCTAssertEqual(started[0].effort, "xhigh")
        XCTAssertTrue(
            events.contains {
                if case .subagentFinished(let id, let state, let summary) = $0 {
                    return id == "thread-sub-1" && state == .done && summary == "작업 완료했습니다."
                }
                return false
            })
        XCTAssertTrue(
            events.contains {
                if case .subagentFinished(let id, let state, let summary) = $0 {
                    return id == "thread-sub-2" && state == .failed && summary == "테스트 실패"
                }
                return false
            })
    }

    func testSubagentConversationPersistsAndIndexesUnderParent() throws {
        var parent = Conversation(.claude, .chat)
        parent.project = "dterra-frontend"
        var child = parent.child(title: "FE 작업자 1")
        child.agentKey = "toolu_w1"
        var turn = Exchange(.chat, "작업 요청", model: "Opus 5.5")
        turn.stage = .waiting
        child.turns = [turn]

        let data = try JSONEncoder().encode(child)
        let decoded = try JSONDecoder().decode(Conversation.self, from: data)
        XCTAssertEqual(decoded.agentKey, "toolu_w1")
        XCTAssertEqual(decoded.parentID, parent.id)
        XCTAssertFalse(decoded.blank)

        let tree = SessionIndex([parent, decoded])
        XCTAssertEqual(tree.roots.map(\.id), [parent.id])
        XCTAssertEqual(tree.children[parent.id]?.map(\.id), [decoded.id])
    }
}
