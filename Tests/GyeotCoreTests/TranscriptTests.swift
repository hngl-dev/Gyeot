import Foundation
import XCTest

@testable import GyeotCore

final class TranscriptTests: XCTestCase {
    func testLiveOrderAndFinalResponse() throws {
        var turn = Exchange(.chat, "테스트")
        turn.receive(.waiting)
        XCTAssertEqual(turn.currentActivity, "생각 중")
        turn.receive(.text("작업을 확인합니다."))
        turn.receive(.messageBoundary)
        turn.receive(.tool("파일 읽기 · Panel.swift"))
        XCTAssertEqual(turn.liveSections.count, 1)
        XCTAssertEqual(turn.currentActivity, "파일 읽기 · Panel.swift")
        turn.receive(.toolFinished)
        turn.receive(.tool("터미널 실행 · swift", preview: "swift test"))
        XCTAssertEqual(turn.liveSections.count, 2)
        XCTAssertEqual(turn.liveSections.last?.entries.count, 1)
        XCTAssertEqual(turn.currentActivity, "swift test")
        turn.receive(.toolFinished)
        XCTAssertEqual(turn.liveSections.last?.entries.count, 2)
        XCTAssertEqual(turn.currentActivity, "생각 중")
        turn.receive(.text("두 번째 문장입니다."))
        turn.receive(.messageBoundary)
        XCTAssertEqual(turn.liveSections.compactMap(\.message), ["작업을 확인합니다.", "두 번째 문장입니다."])
        turn.receive(.finalAnswer)
        XCTAssertTrue(turn.live)
        turn.receive(.text("결과"))
        XCTAssertFalse(turn.live)
        turn.finish("결과입니다.")
        XCTAssertEqual(turn.markdown, "결과입니다.")
        XCTAssertEqual(turn.history.count, 4)
        let data = try JSONEncoder().encode(turn)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("swift test"))
        let saved = try JSONDecoder().decode(Exchange.self, from: data)
        XCTAssertFalse(saved.live)
        XCTAssertEqual(saved.history.map(\.text), turn.history.map(\.text))
    }
    func testUnknownPhaseAndCancel() {
        var t = Exchange(.chat, "내용")
        t.receive(.text("내용을 확인합니다."))
        t.receive(.tool("검색"))
        t.receive(.toolFinished)
        t.receive(.text("결과"))
        XCTAssertTrue(t.live)
        t.finish("결과")
        XCTAssertFalse(t.live)
        XCTAssertEqual(t.history.map(\.text), ["내용을 확인합니다.", "검색"])
        var stopped = Exchange(.chat, "중지")
        stopped.stage = .cancelling
        stopped.receive(.finalAnswer)
        XCTAssertEqual(stopped.currentActivity, "중지 요청 중")
        XCTAssertNil(stopped.presentingFinal)
    }
    func testCommandPreviewExcludesUntrustedArguments() {
        XCTAssertEqual(NativeReply.preview("/bin/zsh -lc 'swift test'"), "swift test")
        XCTAssertEqual(NativeReply.preview("git diff --stat"), "git diff --stat")
        XCTAssertEqual(NativeReply.preview("cat Sources/Panel.swift"), "cat Panel.swift")
        XCTAssertEqual(
            NativeReply.preview("curl -H 'Authorization: Bearer private-value' https://example.com"), "curl …")
        XCTAssertNil(NativeReply.preview("API_KEY=private-value example"))
        XCTAssertNil(NativeReply.preview(nil))
    }
    func testDocumentAndWebLinks() throws {
        let source =
            "확인 [Gmail에서 메일 보기](https://mail.google.com/mail/) · [동작 확인 영상](/tmp/한글 영상.mov) · [앱 다운로드](file:///tmp/AI%20Panel.zip)"
        let result = ReportLink.parse(source)
        let links = result.runs.compactMap { $0.link.flatMap(ReportLink.init) }
        XCTAssertEqual(links.map(\.symbol), ["envelope", "doc", "folder"])
        XCTAssertEqual(links.map(\.url.path), ["/mail", "/tmp/한글 영상.mov", "/tmp/AI Panel.zip"])
        XCTAssertTrue(links.last?.url.isFileURL == true)
        XCTAssertEqual(String(result.characters), "확인 Gmail에서 메일 보기 · 동작 확인 영상 · 앱 다운로드")
        let mixed = ReportLink.parse("**도움말** https://example.org/test 와 <https://example.net>")
        XCTAssertEqual(mixed.runs.compactMap { $0.link?.host }, ["example.org", "example.net"])
        XCTAssertNil(ReportLink(try XCTUnwrap(URL(string: "file://another-host/share/example"))))
        XCTAssertNil(ReportLink(try XCTUnwrap(URL(string: "custom-app://open"))))
        XCTAssertNil(ReportLink(try XCTUnwrap(URL(string: "../relative"))))
    }

    func testReportCollectsLinksAcrossParagraphsInOrder() {
        let source = """
            **작업을 마쳤습니다.** [결과 영상](/tmp/한글 영상.mov) · [앱](/tmp/app.zip)

            - 변경 사항은 그대로 유지됩니다.
            메일을 보냈습니다. [메일 보기](https://mail.google.com/)
            [같은 앱](/tmp/app.zip)
            """
        let report = ReportContent(source)
        XCTAssertEqual(
            report.lines.map { String($0.text.characters) }, ["작업을 마쳤습니다.", "변경 사항은 그대로 유지됩니다.", "메일을 보냈습니다."])
        XCTAssertTrue(report.lines[1].bullet)
        XCTAssertTrue(report.lines[1].paragraph)
        XCTAssertTrue(report.lines.allSatisfy { $0.text.runs.allSatisfy { $0.link == nil } })
        XCTAssertEqual(report.links.map(\.title), ["결과 영상", "앱", "메일 보기"])
        XCTAssertEqual(report.links.map(\.target.symbol), ["doc", "folder", "envelope"])
        var turn = Exchange(.chat, "확인")
        turn.finish(source)
        XCTAssertEqual(turn.markdown, source)
        let live = ReportContent(source, collectLinks: false)
        XCTAssertTrue(live.links.isEmpty)
        XCTAssertTrue(live.lines[0].text.runs.contains { $0.link != nil })
    }

    func testReportLinksKeepProseAndIgnoreCodeAndUnsupportedTargets() {
        let report = ReportContent(
            """
            [문서](https://example.org/doc)를 확인하세요.
            `https://example.org/code`
            ~~~
            https://example.org/sample
            ~~~
            [열 수 없음](bad-scheme://example)
            """)
        XCTAssertEqual(report.links.map(\.title), ["문서"])
        XCTAssertEqual(String(report.lines[0].text.characters), "문서를 확인하세요.")
        XCTAssertTrue(report.lines.allSatisfy { $0.text.link == nil })
        let only = ReportContent("- [첫 파일](/tmp/file.txt)\n- [둘째 파일](/tmp/note.txt)\nhttps://example.org/article")
        XCTAssertTrue(only.lines.isEmpty)
        XCTAssertEqual(only.links.map(\.title), ["첫 파일", "둘째 파일", "https://example.org/article"])
        XCTAssertTrue(ReportContent("링크가 없는 답변입니다.").links.isEmpty)
    }
}
