import CoreGraphics
import XCTest

@testable import GyeotCore

final class PanelTests: XCTestCase {
    private let size = CGSize(width: 590, height: 340)
    private let screen = CGRect(x: -1800, y: 75, width: 1590, height: 1040)

    func testPositionSurvivesRestartAndDisplaySizeChanges() throws {
        let start = CGPoint(x: -1550, y: 600)
        let saved = PanelPosition(origin: start, size: size, screen: screen)
        let data = try JSONEncoder().encode(saved)
        let loaded = try JSONDecoder().decode(PanelPosition.self, from: data)
        XCTAssertEqual(loaded.origin(size: size, screen: screen), start)
        let changed = CGRect(x: 0, y: 20, width: 1390, height: 940)
        XCTAssertEqual(loaded.origin(size: size, screen: changed), CGPoint(x: 200, y: 470))
    }

    func testOffscreenDropKeepsComposerAndModesReachable() {
        for point in [CGPoint(x: -2200, y: -500), CGPoint(x: 1500, y: 3100)] {
            let position = PanelPosition(origin: point, size: size, screen: screen)
            let restored = position.origin(size: size, screen: screen)
            XCTAssertTrue(screen.contains(CGRect(origin: restored, size: size)))
        }
    }

    func testVerySmallScreenStillCentersPanel() {
        let area = CGRect(x: 0, y: 0, width: 560, height: 320)
        let saved = PanelPosition(origin: .zero, size: size, screen: area)
        XCTAssertEqual(saved.origin(size: size, screen: area), CGPoint(x: -15, y: -10))
    }

    func testQuickConversationKeepsInputAnchoredAndCapsLongReplies() {
        let anchor = CGPoint(x: -1678, y: 130)
        let closed = QuickPanelLayout.frame(anchor: anchor, transcript: nil, screen: screen)
        let short = QuickPanelLayout.frame(anchor: anchor, transcript: 90, screen: screen)
        let medium = QuickPanelLayout.frame(anchor: anchor, transcript: 245, screen: screen)
        let long = QuickPanelLayout.frame(anchor: anchor, transcript: 3600, screen: screen)
        XCTAssertEqual(closed.size, size)
        XCTAssertEqual(short.origin, anchor)
        XCTAssertEqual(long.origin, anchor)
        XCTAssertGreaterThan(medium.height, short.height)
        XCTAssertGreaterThan(long.height, medium.height)
        XCTAssertEqual(long.height, 758)
    }

    func testExpansionNearTopOnlyMovesAsFarAsNecessary() {
        let area = CGRect(x: 900, y: -620, width: 1080, height: 600)
        let anchor = CGPoint(x: 1056, y: -362)
        let expanded = QuickPanelLayout.frame(anchor: anchor, transcript: 900, screen: area)
        XCTAssertTrue(area.contains(expanded))
        XCTAssertEqual(expanded.maxY, area.maxY)
        XCTAssertEqual(expanded.minX, anchor.x)
        XCTAssertEqual(QuickPanelLayout.frame(anchor: anchor, transcript: nil, screen: area).origin, anchor)
    }

    func testPhotoStaysWithItsModeAndIsNotReplayedInContext() throws {
        let data = Data([35, 42, 188, 77, 222, 144])
        var session = Conversation()
        session.draftPhoto = data
        XCTAssertFalse(session.blank)
        session.mode = .plan
        XCTAssertNil(session.draftPhoto)
        session = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(session))
        session.mode = .chat
        XCTAssertEqual(session.draftPhoto, data)
        session.draftPhoto = nil
        XCTAssertTrue(session.blank)
        var turn = Exchange(.chat, "첫 질문")
        turn.photoPreview = data
        turn.finish("첫 답변")
        session.turns = [turn]
        let prompt = session.prompt(for: Exchange(.chat, "이어서 질문"))
        XCTAssertTrue(prompt.contains("첫 답변"))
        XCTAssertFalse(prompt.contains(data.base64EncodedString()))
    }

    func testPhotoIsOnlyIncludedOnExplicitImageTurns() throws {
        let photo = Data([1, 2, 3])
        let request = ProviderClient.turnParameters("t", Choice("test"), "질문", photo: photo)
        let blocks = try XCTUnwrap(request["input"] as? [Obj])
        XCTAssertEqual(blocks.compactMap { $0["type"] as? String }, ["text", "image"])
        XCTAssertEqual(blocks.last?["url"] as? String, "data:image/jpeg;base64,AQID")
        let message = try XCTUnwrap(ProviderClient.claudeMessage("질문", photo: photo)["message"] as? Obj)
        let content = try XCTUnwrap(message["content"] as? [Obj])
        XCTAssertEqual((content.first?["source"] as? Obj)?["data"] as? String, "AQID")
        XCTAssertEqual(content.last?["text"] as? String, "질문")
        let plain = try XCTUnwrap(ProviderClient.claudeMessage("다음", photo: nil)["message"] as? Obj)
        XCTAssertEqual(plain["content"] as? String, "다음")
        let next = ProviderClient.turnParameters("t", Choice("test"), "다음")
        XCTAssertEqual((next["input"] as? [Obj])?.count, 1)
    }

    func testSliderAndResetOnlyProduceSupportedRequests() throws {
        let codex = Model("astra", "Astra", ["low", "medium", "high", "xhigh", "max", "ultra", "persistent"])
        let claude = Model("opus", "Opus", ["low", "medium", "high", "max"])
        let fixed = Model("fixed", "Fixed", [])
        let gemini = try XCTUnwrap(Model.google("gemini-demo-low Demo (Low)\ngemini-demo-high Demo (High)").first)
        XCTAssertEqual(codex.effortStops, ["", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"])
        XCTAssertEqual(claude.effortStops, ["", "low", "medium", "high", "max"])
        XCTAssertTrue(fixed.effortStops.isEmpty)
        XCTAssertEqual(gemini.effortStops, ["low", "high"])
        XCTAssertEqual(gemini.initialChoice, Choice("gemini-demo", "low"))
        XCTAssertEqual(codex.initialChoice, Choice("astra"))
        for m in [codex, claude, fixed, gemini] {
            XCTAssertNoThrow(try m.resolved(m.initialChoice))
            for option in m.effortStops {
                let result = try m.resolved(Choice(m.id, option))
                XCTAssertEqual(result.effort, option)
            }
        }
    }

    func testEffortAxisUsesDrawnPositionsAndNearestStop() throws {
        let levels = ["low", "medium", "high", "xhigh", "max", "ultra", "persistent"]
        let axis = EffortAxis(stops: levels, width: 230)
        XCTAssertEqual(axis.points.map { $0 + 13 }, [26, 60, 94, 128, 179, 204.5, 230])
        XCTAssertEqual(axis.index(at: -10), 0)
        XCTAssertEqual(axis.index(at: 300), 6)
        XCTAssertNil(EffortAxis(stops: [], width: 230).index(at: 65))
        for stops in [levels, ["", "low", "medium", "high", "max"], ["low", "high"], ["medium"]] {
            for width: CGFloat in [160, 230, 266] {
                let axis = EffortAxis(stops: stops, width: width)
                for (i, x) in axis.points.enumerated() {
                    XCTAssertEqual(axis.index(at: x), i)
                    if i == 0 { continue }
                    let midpoint = (axis.points[i - 1] + x) / 2
                    XCTAssertEqual(axis.index(at: midpoint - 0.01), i - 1)
                    XCTAssertEqual(axis.index(at: midpoint + 0.01), i)
                }
            }
        }
    }

    func testCodexFastIndependentOfEffortAndCompatibleWithSavedChoice() throws {
        let item: Obj = [
            "model": "gpt-test", "defaultReasoningEffort": "medium",
            "supportedReasoningEfforts": [["reasoningEffort": "medium"], ["reasoningEffort": "max"]],
            "serviceTiers": [
                ["id": "ultrafast", "name": "Ultrafast"],
                ["id": "priority", "name": "Fast", "description": "1.5x speed, increased usage"],
            ],
        ]
        let model = try XCTUnwrap(Model.codex(item))
        XCTAssertEqual(model.defaultEffort, "medium")
        XCTAssertEqual(model.effortStops, ["medium", "max"])
        XCTAssertEqual(model.fastTier, "priority")
        XCTAssertEqual(model.speedLabel, "1.5배 속도")
        let inherited = try XCTUnwrap(Model.codex(item, configuredEffort: "max", configuredTier: "fast"))
        XCTAssertEqual(inherited.displayedEffort(for: inherited.initialChoice), "max")
        XCTAssertTrue(inherited.fastEnabled(for: inherited.initialChoice))
        XCTAssertFalse(inherited.fastEnabled(for: Choice("gpt-test", "medium", serviceTier: "default")))
        XCTAssertEqual(inherited.displayedEffort(for: Choice("gpt-test", "medium")), "medium")
        XCTAssertTrue(model.fastEnabled(for: Choice("gpt-test", "max", serviceTier: "priority")))
        XCTAssertFalse(model.fastEnabled(for: model.initialChoice))
        let legacy = Data(#"{"model":"gpt-test","effort":"max"}"#.utf8)
        var choice = try JSONDecoder().decode(Choice.self, from: legacy)
        XCTAssertNil(ProviderClient.turnParameters("id", try model.resolved(choice), "검사")["serviceTierForTurn"])
        for tier in ["priority", "default"] {
            choice.serviceTier = tier
            for level in ["max", "medium", ""] {
                choice.effort = level
                let saved = try JSONDecoder().decode(Choice.self, from: JSONEncoder().encode(choice))
                let params = ProviderClient.turnParameters("id", try model.resolved(saved), "검사")
                XCTAssertEqual(params["serviceTierForTurn"] as? String, tier)
                XCTAssertNil(params["serviceTier"])
                XCTAssertEqual(params["effort"] as? String, level.isEmpty ? nil : level)
            }
        }
    }

    func testFastRequiresGPTAndListedTier() throws {
        let unsupported = try XCTUnwrap(Model.codex(["model": "gpt-test", "serviceTiers": [["id": "ultrafast"]]]))
        let notGPT = try XCTUnwrap(Model.codex(["model": "other", "serviceTiers": [["id": "priority"]]]))
        let google = try XCTUnwrap(Model.google("gemini-demo-low Demo (Low)").first)
        for model in [unsupported, notGPT, google, Model("claude", "Claude", ["high"])] {
            XCTAssertNil(model.fastTier)
            var attempt = model.initialChoice
            attempt.serviceTier = "priority"
            XCTAssertThrowsError(try model.resolved(attempt))
        }
        let older = Model.codex(["model": "gpt-test", "additionalSpeedTiers": ["fast"]])
        XCTAssertEqual(older?.fastTier, "priority")
        XCTAssertNil(Model.codex(["model": "gpt-hidden", "hidden": true]))
    }
}
