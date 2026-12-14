import Foundation

/// 프로젝트 폴더는 연결 모드에서 사용자가 선택한 경우에만 작업 경로로 사용합니다.
public struct SessionGroup: Codable, Identifiable, Equatable {
    public var name: String
    public var path: String?
    public var section: Bool
    public var sectionName: String?
    public var pinned: Bool
    public var id: String { name }
    public init(_ name: String, path: String? = nil, section: Bool = false, pinned: Bool = false) {
        self.name = name
        self.path = path
        self.section = section
        self.pinned = pinned
    }
}

public struct SessionIndex {
    public let all: [UUID: Conversation]
    public let children: [UUID: [Conversation]]
    public let roots: [Conversation]

    public init(_ sessions: [Conversation]) {
        let entries = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        all = entries
        var nested = [UUID: [Conversation]]()
        var top = [Conversation]()
        for session in sessions {
            if let parent = session.parentID, entries[parent] != nil, parent != session.id {
                nested[parent, default: []].append(session)
            } else {
                top.append(session)
            }
        }
        children = nested
        roots = top
    }

    public func lineage(_ id: UUID) -> [Conversation] {
        var path = [Conversation]()
        var node = all[id]
        var seen = Set<UUID>()
        while let item = node, seen.insert(item.id).inserted {
            path.append(item)
            node = item.parentID.flatMap { all[$0] }
        }
        return path
    }

    public func branch(_ ids: Set<UUID>) -> Set<UUID> {
        var stack = Array(ids)
        var result = ids
        while let id = stack.popLast() {
            for child in children[id] ?? [] where result.insert(child.id).inserted { stack.append(child.id) }
        }
        return result
    }

    public func archived(_ id: UUID) -> Bool { lineage(id).contains { $0.archived == true } }
    public func project(_ id: UUID) -> String? { lineage(id).last?.project }

    public func search(_ query: String) -> [Conversation] {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        return all.values.filter { item in
            let fields =
                [item.title, project(item.id) ?? "", item.provider.rawValue, item.mode.rawValue]
                + Array(item.drafts.values) + item.turns.flatMap { [$0.question, $0.markdown] }
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }.sorted { $0.changed > $1.changed }
    }
}

extension Conversation {
    public var statusText: String { turns.last?.stage.rawValue ?? (draft.isEmpty ? "대기" : "초안") }

    public func child(title: String, draft: String = "", source: UUID? = nil, key: String? = nil) -> Conversation {
        var child = Conversation(provider, .chat)
        child.parentID = id
        child.sourceID = source
        child.stepKey = key
        child.customTitle = title
        child.project = project
        child.draft = draft
        return child
    }

    public func taskChildren(for turn: Exchange, existing: [Conversation], only: String? = nil) -> [Conversation] {
        guard turn.stage == .done, turn.confirmed, let items = turn.steps else { return [] }
        let assigned = Set(existing.filter { $0.parentID == id && $0.sourceID == turn.id }.compactMap(\.stepKey))
        return items.compactMap { step in
            guard step.done != true, !assigned.contains(step.key), only == nil || only == step.key else { return nil }
            let prior = items.filter { step.requires.contains($0.key) }.map(\.title)
            let text = [
                turn.question, "담당 작업  " + step.title, "산출물  " + step.output, "완료 기준  " + step.criteria,
                prior.isEmpty ? "" : "선행 작업  " + prior.joined(separator: ", "),
            ].filter { !$0.isEmpty }.joined(separator: "\n")
            return child(title: step.title, draft: text, source: turn.id, key: step.key)
        }
    }
}
