import Foundation

public struct ProgressEntry: Codable, Sendable, Equatable {
    public enum Kind: String, Sendable, Codable { case message, tool }
    public let kind: Kind
    public let text: String
    public let seconds: Int?
    public private(set) var preview: String?
    enum CodingKeys: String, CodingKey { case kind, text, seconds }
    init(kind: Kind, text: String, seconds: Int?, preview: String? = nil) {
        self.kind = kind
        self.text = text
        self.seconds = seconds
        self.preview = preview
    }
}

extension Exchange {
    public var history: [ProgressEntry] {
        timeline ?? (activities ?? []).map { ProgressEntry(kind: .tool, text: $0, seconds: nil) }
    }
    public var live: Bool { stage.active && !(presentingFinal == true && !reply.isEmpty) }
    public var currentActivity: String {
        if stage == .cancelling { return "중지 요청 중" }
        if stage == .sending { return "요청 보내는 중" }
        if stage == .writing { return "작성 중" }
        if let runningActivity { return timeline?.last?.preview ?? runningActivity }
        return "생각 중"
    }
    public var elapsed: Int? { completedAt.map { max(0, Int($0.timeIntervalSince(started))) } }
    public static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)초" }
        let h = seconds / 3600
        return (h > 0 ? "\(h)시간 " : "") + "\(seconds / 60 % 60)분 \(seconds % 60)초"
    }

    private mutating func append(_ kind: ProgressEntry.Kind, _ text: String, preview: String? = nil) {
        if timeline == nil { timeline = history }
        timeline?.append(
            ProgressEntry(
                kind: kind, text: text, seconds: max(0, Int(Date().timeIntervalSince(started))), preview: preview))
    }

    mutating func closeMessage() {
        let message = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { append(.message, message) }
        reply = ""
        stage = .waiting
    }

    public mutating func receive(_ event: ProviderEvent) {
        guard stage.active, stage != .cancelling else { return }
        switch event {
        case .waiting: stage = .waiting
        case .messageBoundary: closeMessage()
        case .finalAnswer:
            presentingFinal = true
            runningActivity = nil
        case .tool(let name, let preview):
            presentingFinal = nil
            closeMessage()
            let label = String(name.filter { !$0.isNewline }.prefix(160))
            let title = label.isEmpty ? "도구 호출" : label
            runningActivity = title
            append(.tool, title, preview: preview)
        case .toolFinished: runningActivity = nil
        case .remote(let id): remoteID = id
        case .text(let message):
            runningActivity = nil
            reply = message
            stage = .writing
        case .summary(let summary): reasoningSummary = summary
        case .diff(let diff): changes = TurnChanges(patch: diff)
        case .subagentStarted, .subagentUpdate, .subagentEvent, .subagentFinished: break
        }
    }
}

extension Conversation {
    public func branch(through turn: UUID) -> Conversation? {
        guard let end = turns.firstIndex(where: { $0.id == turn && !$0.stage.active }) else { return nil }
        var copy = Conversation(provider, turns[end].mode)
        copy.project = project
        copy.customTitle = title + " · 이어가기"
        copy.turns = Array(turns[...end])
        // 복제된 대화에서 원래 작업 폴더의 변경을 취소하지 않도록 합니다.
        for i in copy.turns.indices { copy.turns[i].changes?.canUndo = false }
        return copy
    }
}

// 같은 설명 문장 뒤에서 연속으로 실행한 도구는 한 줄로 묶습니다.
public struct ProgressSection: Identifiable {
    public let id: Int
    public let entries: ArraySlice<ProgressEntry>
    public var message: String? {
        guard let first = entries.first, first.kind == .message else { return nil }
        return first.text
    }
}

extension Exchange {
    public var liveSections: [ProgressSection] {
        let entries = history
        let end = entries.count - ((runningActivity != nil && entries.last?.kind == .tool) ? 1 : 0)
        var result = [ProgressSection]()
        var start = 0
        while start < end {
            var next = start + 1
            if entries[start].kind == .tool {
                while next < end && entries[next].kind == .tool { next += 1 }
            }
            result.append(ProgressSection(id: start, entries: entries[start..<next]))
            start = next
        }
        return result
    }
}
