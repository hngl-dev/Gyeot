import XCTest

@testable import GyeotCore

final class SessionTests: XCTestCase {
    func testLegacySessionAndNewEmptyProjects() throws {
        let id = UUID()
        let old = """
            {"provider":"Codex","mode":"채팅","id":"\(id)","changed":0,"drafts":{"채팅":"임시 메모"},"turns":[],"project":"곁"}
            """
        let session = try JSONDecoder().decode(Conversation.self, from: Data(old.utf8))
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.draft, "임시 메모")
        XCTAssertEqual(SessionIndex([session]).project(id), "곁")
        XCTAssertFalse(SessionIndex([session]).archived(id))
        var empty = Conversation()
        XCTAssertTrue(empty.blank)
        empty.project = "테스트"
        XCTAssertFalse(empty.blank)
    }

    func testNestedSearchAndArchive() {
        var root = Conversation()
        root.project = "Seoul"
        root.archived = true
        var a = root.child(title: "장소 후보")
        var b = a.child(title: "경로", draft: "버스")
        var t = Exchange(.chat, "공원")
        t.finish("은행나무")
        b.turns = [t]
        a.project = nil
        let tree = SessionIndex([root, a, b])
        XCTAssertEqual(tree.roots.map(\.id), [root.id])
        XCTAssertEqual(tree.lineage(b.id).map(\.id), [b.id, a.id, root.id])
        XCTAssertEqual(tree.branch([a.id]), [a.id, b.id])
        XCTAssertTrue(tree.archived(b.id))
        XCTAssertEqual(tree.search("seoul 은행 공원 버스").map(\.id), [b.id])
        XCTAssertTrue(tree.search("경로 없는단어").isEmpty)
        XCTAssertEqual(SessionIndex([a, b]).roots.first?.id, a.id)
        XCTAssertFalse(SessionIndex([a, b]).archived(b.id))
    }

    func testSplitOnlyConfirmedPendingStepsAndKeepEachDraftLocal() throws {
        var parent = Conversation(.claude, .tasks)
        parent.project = "Test"
        parent.draft = "개인 메모"
        var turn = Exchange(.tasks, "앱 검토")
        turn.stage = .done
        var first = Step(key: "T1", title: "등록", output: "이름", criteria: "한 개")
        first.done = true
        turn.steps = [first, Step(key: "T2", title: "검색", output: "결과", criteria: "찾기", requires: ["T1"])]
        XCTAssertTrue(parent.taskChildren(for: turn, existing: []).isEmpty)
        turn.confirmed = true
        let children = parent.taskChildren(for: turn, existing: [])
        XCTAssertEqual(children.count, 1)
        let child = try XCTUnwrap(children.first)
        XCTAssertTrue(child.turns.isEmpty)
        XCTAssertEqual(child.provider, .claude)
        XCTAssertEqual(child.project, "Test")
        XCTAssertTrue(child.draft.contains("등록"))
        XCTAssertFalse(child.draft.contains("개인 메모"))
        XCTAssertTrue(parent.taskChildren(for: turn, existing: children).isEmpty)
        XCTAssertTrue(parent.taskChildren(for: turn, existing: [], only: "T1").isEmpty)
        XCTAssertEqual(parent.taskChildren(for: turn, existing: [], only: "T2").first?.title, "검색")
    }

    func testTransactionReloadAndRollback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var parent = Conversation()
        parent.project = "문서"
        parent.pinnedAt = Date()
        var child = parent.child(title: "목차")
        child.unread = true
        child.archived = true
        var group = SessionGroup("문서", path: "/tmp", pinned: true)
        group.sectionName = "일상"
        let groups = [group, SessionGroup("일상", section: true)]
        let db = try LocalStore(folder: dir)
        try db.organize([parent, child], groups: groups)
        parent.project = "다른 이름"
        var bad = Conversation()
        bad.draft = "테스트"
        bad.changed = Date(timeIntervalSinceReferenceDate: .nan)
        XCTAssertThrowsError(try db.organize([parent, bad], groups: [], deleting: child.id))
        let copy = try LocalStore(folder: dir)
        let tree = try SessionIndex(copy.all())
        XCTAssertEqual(try copy.groups(), groups)
        XCTAssertEqual(tree.project(child.id), "문서")
        XCTAssertNotNil(tree.all[parent.id]?.pinnedAt)
        XCTAssertTrue(tree.archived(child.id))
        XCTAssertEqual(tree.all[child.id]?.unread, true)
        child.parentID = nil
        try copy.organize([child], deleting: parent.id)
        XCTAssertEqual(try db.all().map(\.id), [child.id])
    }
}
