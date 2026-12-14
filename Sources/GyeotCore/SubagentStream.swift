import Foundation

enum SubagentTitle {
    static func clean(_ value: String?, limit: Int = 80) -> String? {
        guard let raw = value else { return nil }
        let single = raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !single.isEmpty else { return nil }
        return String(single.prefix(limit))
    }

    static func claude(input: Obj) -> String? {
        let name = clean(input["name"] as? String)
        let desc = clean(input["description"] as? String)
        let kind = clean(input["subagent_type"] as? String)
        if let name, let desc, name.localizedCaseInsensitiveCompare(desc) != .orderedSame {
            return String("\(name) · \(desc)".prefix(80))
        }
        return name ?? desc ?? kind
    }

    static func codex(thread: Obj) -> String? {
        if let name = clean(thread["name"] as? String) { return name }
        let nickname = clean(thread["agentNickname"] as? String)
        let role = clean(thread["agentRole"] as? String)
        if let nickname, let role, nickname.localizedCaseInsensitiveCompare(role) != .orderedSame {
            return String("\(nickname) · \(role)".prefix(80))
        }
        return nickname ?? role ?? clean(thread["preview"] as? String, limit: 60)
    }
}

struct ClaudeStreamParser {
    private struct AgentRecord {
        var answer = ""
        var currentBlock = ""
        var isBackground = false
        var finished = false
        var hasActiveTool = false
        var hasCustomTitle = false
        var hasPrompt = false
        var model = ""
        var effort = ""
    }

    private(set) var answer = ""
    private(set) var lastResult = ""
    private var currentBlock = ""
    private var agents = [String: AgentRecord]()
    private var taskToAgent = [String: String]()
    private var hadBackgroundAgent = false
    private var notificationGeneration = 0
    private var turnStartGeneration = 0
    private var inParentTurn = false

    private var hasActiveBackgroundAgents: Bool {
        agents.values.contains { $0.isBackground && !$0.finished }
    }

    enum Outcome {
        case none
        case result(String)
    }

    private static func isSubagentTool(_ name: String?) -> Bool {
        name == "Agent" || name == "Task"
    }

    private static func textContent(from content: Any?) -> String {
        if let text = content as? String { return text }
        if let parts = content as? [Obj] {
            return parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: "\n")
        }
        return ""
    }

    private static func isAsyncLaunchResult(_ text: String) -> Bool {
        text.contains("Async agent launched") || text.contains("working in the background")
    }

    private static func mapStatus(_ status: String?) -> SubagentState {
        switch (status ?? "").lowercased() {
        case "completed", "done", "success": return .done
        case "failed", "error", "errored": return .failed
        case "stopped", "killed", "cancelled", "canceled", "interrupted": return .stopped
        case "running", "pending", "in_progress": return .running
        default: return .done
        }
    }

    private func resolveAgentID(parentToolUseID: String?, agentID: String?) -> String? {
        if let aid = agentID, !aid.isEmpty, let mapped = taskToAgent[aid] {
            return mapped
        }
        if let ptui = parentToolUseID, !ptui.isEmpty {
            return ptui
        }
        if let aid = agentID, !aid.isEmpty {
            return aid
        }
        return nil
    }

    private mutating func ensureAgent(
        _ id: String, parentID: String? = nil, title: String? = nil, prompt: String? = nil, model: String? = nil,
        effort: String? = nil, background: Bool = false, remoteID: String? = nil, reactivate: Bool = false,
        emit: (ProviderEvent) -> Void
    ) {
        let cleanTitle = SubagentTitle.clean(title)
        let cleanPrompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEffort = (effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if var existing = agents[id] {
            let resumed = reactivate && existing.finished
            if resumed { existing.finished = false }
            if background {
                existing.isBackground = true
                hadBackgroundAgent = true
            }
            var nextTitle: String?
            if !existing.hasCustomTitle, let cleanTitle {
                existing.hasCustomTitle = true
                nextTitle = cleanTitle
            }
            var nextPrompt: String?
            if !existing.hasPrompt, !cleanPrompt.isEmpty {
                existing.hasPrompt = true
                nextPrompt = cleanPrompt
            }
            var nextModel: String?
            if !cleanModel.isEmpty && existing.model != cleanModel {
                existing.model = cleanModel
                nextModel = cleanModel
            }
            var nextEffort: String?
            if !cleanEffort.isEmpty && existing.effort != cleanEffort {
                existing.effort = cleanEffort
                nextEffort = cleanEffort
            }
            agents[id] = existing
            if resumed {
                emit(
                    .subagentStarted(
                        SubagentInfo(
                            id: id, parentID: parentID, title: cleanTitle ?? "하위 에이전트", prompt: cleanPrompt,
                            model: cleanModel, effort: cleanEffort)))
            }
            if nextTitle != nil || nextPrompt != nil || nextModel != nil || nextEffort != nil || remoteID != nil {
                emit(
                    .subagentUpdate(
                        id: id, title: nextTitle, prompt: nextPrompt, model: nextModel, effort: nextEffort,
                        remoteID: remoteID))
            }
            return
        }
        var record = AgentRecord()
        record.isBackground = background
        if background { hadBackgroundAgent = true }
        record.hasCustomTitle = cleanTitle != nil
        record.hasPrompt = !cleanPrompt.isEmpty
        record.model = cleanModel
        record.effort = cleanEffort
        agents[id] = record
        emit(
            .subagentStarted(
                SubagentInfo(
                    id: id, parentID: parentID, title: cleanTitle ?? "하위 에이전트", prompt: cleanPrompt,
                    model: cleanModel, effort: cleanEffort)))
        if let remoteID, !remoteID.isEmpty {
            emit(.subagentUpdate(id: id, remoteID: remoteID))
        }
    }

    mutating func consume(_ message: Obj, emit: (ProviderEvent) -> Void) throws -> Outcome {
        let parentToolUseID = message["parent_tool_use_id"] as? String
        let rawAgentID = message["agent_id"] as? String
        let targetAgent = resolveAgentID(parentToolUseID: parentToolUseID, agentID: rawAgentID)

        if targetAgent == nil, let id = message["session_id"] as? String {
            emit(.remote(id))
        }

        switch message["type"] as? String {
        case "system":
            handleSystem(message, emit: emit)
        case "user":
            handleUser(message, targetAgent: targetAgent, emit: emit)
        case "stream_event":
            handleStreamEvent(message, targetAgent: targetAgent, emit: emit)
        case "assistant":
            handleAssistant(message, targetAgent: targetAgent, emit: emit)
        case "result":
            guard targetAgent == nil else { return .none }
            guard message["is_error"] as? Bool != true, message["subtype"] as? String == "success" else {
                throw ConnectionError.classify(String(describing: message))
            }
            let raw = (message["result"] as? String ?? answer).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { lastResult = raw }
            let staleTurn = turnStartGeneration < notificationGeneration
            inParentTurn = false
            if hasActiveBackgroundAgents || staleTurn {
                if !raw.isEmpty { emit(.messageBoundary) }
                answer = ""
                currentBlock = ""
                emit(.waiting)
                return .none
            }
            if raw.isEmpty {
                if hadBackgroundAgent {
                    emit(.waiting)
                    return .none
                }
                throw ConnectionError.failed
            }
            return .result(raw)
        default:
            break
        }
        return .none
    }

    private mutating func handleSystem(_ message: Obj, emit: (ProviderEvent) -> Void) {
        guard let subtype = message["subtype"] as? String else { return }
        switch subtype {
        case "status":
            if message["status"] as? String == "requesting", !inParentTurn {
                inParentTurn = true
                turnStartGeneration = notificationGeneration
            }
        case "task_started":
            let taskType = (message["task_type"] as? String ?? "").lowercased()
            let toolUseID = message["tool_use_id"] as? String
            let taskID = message["task_id"] as? String
            let isKnown = toolUseID.flatMap { agents[$0] } != nil
            let isAgentTask =
                isKnown
                || (taskType != "local_bash" && taskType != "bash" && taskType != "shell"
                    && (taskType.contains("agent") || taskType.contains("teammate")
                        || message["subagent_type"] != nil))
            guard isAgentTask, let id = (toolUseID?.isEmpty == false ? toolUseID : taskID), !id.isEmpty else {
                return
            }
            if let taskID, !taskID.isEmpty { taskToAgent[taskID] = id }
            let bg = message["is_backgrounded"] as? Bool == true
            let title = SubagentTitle.clean(message["description"] as? String)
                ?? SubagentTitle.clean(message["subagent_type"] as? String)
            let prompt = message["prompt"] as? String
            ensureAgent(
                id, title: title, prompt: prompt, background: bg, remoteID: taskID, reactivate: true, emit: emit)

        case "task_progress":
            let toolUseID = message["tool_use_id"] as? String
            let taskID = message["task_id"] as? String
            guard let id = (toolUseID.flatMap { agents[$0] != nil ? $0 : nil } ?? taskID.flatMap { taskToAgent[$0] })
            else { return }
            if let desc = SubagentTitle.clean(message["description"] as? String, limit: 160),
                agents[id]?.hasActiveTool != true
            {
                emit(.subagentEvent(id: id, .summary(desc)))
            }

        case "task_updated":
            let taskID = message["task_id"] as? String
            guard let id = taskID.flatMap({ taskToAgent[$0] }), let patch = message["patch"] as? Obj,
                let status = patch["status"] as? String
            else { return }
            let mapped = Self.mapStatus(status)
            if mapped != .running, agents[id]?.finished != true {
                agents[id]?.finished = true
                agents[id]?.hasActiveTool = false
                emit(.subagentFinished(id: id, state: mapped, summary: nil))
            }

        case "task_notification":
            let toolUseID = message["tool_use_id"] as? String
            let taskID = message["task_id"] as? String
            let resolved =
                (toolUseID.flatMap { agents[$0] != nil ? $0 : nil })
                ?? (taskID.flatMap { taskToAgent[$0] })
            guard let id = resolved else { return }
            let state = Self.mapStatus(message["status"] as? String)
            let summary = (message["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if agents[id]?.isBackground == true { notificationGeneration += 1 }
            agents[id]?.finished = true
            agents[id]?.hasActiveTool = false
            emit(.subagentFinished(id: id, state: state, summary: summary?.isEmpty == true ? nil : summary))

        default:
            break
        }
    }

    private mutating func handleUser(_ message: Obj, targetAgent: String?, emit: (ProviderEvent) -> Void) {
        guard let parts = (message["message"] as? Obj)?["content"] as? [Obj] else { return }
        if let agentID = targetAgent {
            ensureAgent(agentID, emit: emit)
            if parts.contains(where: { $0["type"] as? String == "tool_result" }) {
                agents[agentID]?.hasActiveTool = false
                emit(.subagentEvent(id: agentID, .toolFinished))
            } else if agents[agentID]?.hasPrompt != true {
                let text = Self.textContent(from: parts).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    agents[agentID]?.hasPrompt = true
                    emit(.subagentUpdate(id: agentID, prompt: text))
                }
            }
            return
        }

        var sawToolResult = false
        for part in parts where part["type"] as? String == "tool_result" {
            sawToolResult = true
            guard let toolUseID = part["tool_use_id"] as? String, let record = agents[toolUseID] else { continue }
            let text = Self.textContent(from: part["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if record.isBackground || Self.isAsyncLaunchResult(text) {
                agents[toolUseID]?.isBackground = true
                hadBackgroundAgent = true
                continue
            }
            if !record.finished {
                agents[toolUseID]?.finished = true
                agents[toolUseID]?.hasActiveTool = false
                let state: SubagentState = part["is_error"] as? Bool == true ? .failed : .done
                emit(.subagentFinished(id: toolUseID, state: state, summary: text.isEmpty ? nil : text))
            }
        }
        if sawToolResult {
            emit(.toolFinished)
        }
    }

    private mutating func handleStreamEvent(_ message: Obj, targetAgent: String?, emit: (ProviderEvent) -> Void) {
        guard let event = message["event"] as? Obj else { return }
        if let agentID = targetAgent {
            ensureAgent(agentID, emit: emit)
            if event["type"] as? String == "message_start" {
                emit(.subagentEvent(id: agentID, .messageBoundary))
                agents[agentID]?.currentBlock = ""
            }
            if let delta = event["delta"] as? Obj, let text = delta["text"] as? String {
                let updated = (agents[agentID]?.currentBlock ?? "") + text
                agents[agentID]?.currentBlock = updated
                emit(.subagentEvent(id: agentID, .text(updated)))
            }
            return
        }
        if event["type"] as? String == "message_start" {
            if !inParentTurn {
                inParentTurn = true
                turnStartGeneration = notificationGeneration
            }
            emit(.messageBoundary)
            currentBlock = ""
        }
        if let delta = event["delta"] as? Obj, let text = delta["text"] as? String {
            currentBlock += text
            emit(.text(currentBlock))
        }
    }

    private mutating func handleAssistant(_ message: Obj, targetAgent: String?, emit: (ProviderEvent) -> Void) {
        guard let obj = message["message"] as? Obj, let parts = obj["content"] as? [Obj] else { return }
        let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n")

        if let agentID = targetAgent {
            ensureAgent(agentID, model: obj["model"] as? String, emit: emit)
            if !text.isEmpty {
                agents[agentID]?.answer = text
                emit(.subagentEvent(id: agentID, .text(text)))
            }
            for part in parts where part["type"] as? String == "tool_use" {
                if Self.isSubagentTool(part["name"] as? String), let childID = part["id"] as? String, !childID.isEmpty
                {
                    let input = part["input"] as? Obj ?? [:]
                    let bg = input["run_in_background"] as? Bool == true
                    let effort = input["effort"] as? String ?? input["reasoning_effort"] as? String
                    ensureAgent(
                        childID, parentID: agentID, title: SubagentTitle.claude(input: input),
                        prompt: input["prompt"] as? String, model: input["model"] as? String, effort: effort,
                        background: bg, emit: emit)
                }
                if let name = NativeReply.claudeActivity(part) {
                    let command = part["name"] as? String == "Bash" ? (part["input"] as? Obj)?["command"] : nil
                    agents[agentID]?.hasActiveTool = true
                    emit(.subagentEvent(id: agentID, .tool(name, preview: NativeReply.preview(command))))
                }
                agents[agentID]?.answer = ""
                agents[agentID]?.currentBlock = ""
            }
            return
        }

        if !inParentTurn {
            inParentTurn = true
            turnStartGeneration = notificationGeneration
        }
        if !text.isEmpty {
            answer = text
            emit(.text(answer))
        }
        for part in parts where part["type"] as? String == "tool_use" {
            if Self.isSubagentTool(part["name"] as? String), let childID = part["id"] as? String, !childID.isEmpty {
                let input = part["input"] as? Obj ?? [:]
                let bg = input["run_in_background"] as? Bool == true
                let effort = input["effort"] as? String ?? input["reasoning_effort"] as? String
                ensureAgent(
                    childID, parentID: nil, title: SubagentTitle.claude(input: input),
                    prompt: input["prompt"] as? String, model: input["model"] as? String, effort: effort,
                    background: bg, emit: emit)
            }
            if let name = NativeReply.claudeActivity(part) {
                let command = part["name"] as? String == "Bash" ? (part["input"] as? Obj)?["command"] : nil
                emit(.tool(name, preview: NativeReply.preview(command)))
            }
            answer = ""
            currentBlock = ""
        }
    }
}

struct CodexStreamParser {
    private struct ThreadState {
        var answer = ""
        var summary = ""
        var lastID = ""
        var runningTools = Set<String>()
        var hasCustomTitle = false
        var hasPrompt = false
        var finished = false
    }

    let mainThreadID: String
    private var main = ThreadState()
    private var subagents = [String: ThreadState]()

    init(mainThreadID: String) {
        self.mainThreadID = mainThreadID
    }

    enum Outcome {
        case none
        case completed(String)
    }

    private mutating func ensureSubagent(
        _ id: String, parentID: String? = nil, title: String? = nil, prompt: String? = nil, model: String? = nil,
        effort: String? = nil, emit: (ProviderEvent) -> Void
    ) {
        guard id != mainThreadID, !id.isEmpty else { return }
        let resolvedParent = (parentID == mainThreadID || parentID?.isEmpty == true) ? nil : parentID
        let cleanTitle = SubagentTitle.clean(title)
        let cleanPrompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEffort = (effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if var existing = subagents[id] {
            var nextTitle: String?
            if !existing.hasCustomTitle, let cleanTitle {
                existing.hasCustomTitle = true
                nextTitle = cleanTitle
            }
            var nextPrompt: String?
            if !existing.hasPrompt, !cleanPrompt.isEmpty {
                existing.hasPrompt = true
                nextPrompt = cleanPrompt
            }
            subagents[id] = existing
            if nextTitle != nil || nextPrompt != nil || !cleanModel.isEmpty || !cleanEffort.isEmpty {
                emit(
                    .subagentUpdate(
                        id: id, title: nextTitle, prompt: nextPrompt,
                        model: cleanModel.isEmpty ? nil : cleanModel, effort: cleanEffort.isEmpty ? nil : cleanEffort,
                        remoteID: id))
            }
            return
        }
        var state = ThreadState()
        state.hasCustomTitle = cleanTitle != nil
        state.hasPrompt = !cleanPrompt.isEmpty
        subagents[id] = state
        emit(
            .subagentStarted(
                SubagentInfo(
                    id: id, parentID: resolvedParent, title: cleanTitle ?? "하위 에이전트", prompt: cleanPrompt,
                    model: cleanModel, effort: cleanEffort)))
        emit(.subagentUpdate(id: id, remoteID: id))
    }

    private mutating func handleCollabItem(_ item: Obj, emit: (ProviderEvent) -> Void) {
        let sender = item["senderThreadId"] as? String
        let prompt = item["prompt"] as? String
        let model = item["model"] as? String
        let effort = item["reasoningEffort"] as? String
        let receivers = item["receiverThreadIds"] as? [String] ?? []
        let states = item["agentsStates"] as? [String: Obj] ?? [:]
        var orderedIDs = receivers
        for key in states.keys.sorted() where !orderedIDs.contains(key) {
            orderedIDs.append(key)
        }
        let fallbackTitle = SubagentTitle.clean(prompt, limit: 60)
        for receiverID in orderedIDs where receiverID != mainThreadID {
            ensureSubagent(
                receiverID, parentID: sender, title: fallbackTitle, prompt: prompt, model: model, effort: effort,
                emit: emit)
            guard let info = states[receiverID], let status = info["status"] as? String else { continue }
            let message = (info["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = message?.isEmpty == true ? nil : message
            switch status {
            case "completed":
                subagents[receiverID]?.finished = true
                emit(.subagentFinished(id: receiverID, state: .done, summary: summary))
            case "errored", "notFound":
                subagents[receiverID]?.finished = true
                emit(.subagentFinished(id: receiverID, state: .failed, summary: summary))
            case "interrupted", "shutdown":
                subagents[receiverID]?.finished = true
                emit(.subagentFinished(id: receiverID, state: .stopped, summary: summary))
            case "running", "pendingInit":
                if subagents[receiverID]?.finished == true {
                    subagents[receiverID]?.finished = false
                }
                emit(.subagentEvent(id: receiverID, .waiting))
            default:
                break
            }
        }
    }

    private mutating func emitTo(_ threadID: String?, _ event: ProviderEvent, emit: (ProviderEvent) -> Void) {
        if let threadID, threadID != mainThreadID {
            ensureSubagent(threadID, emit: emit)
            emit(.subagentEvent(id: threadID, event))
        } else {
            emit(event)
        }
    }

    mutating func consume(method: String, params d: Obj, emit: (ProviderEvent) -> Void) throws -> Outcome {
        switch method {
        case "thread/started":
            guard let thread = d["thread"] as? Obj, let threadID = thread["id"] as? String, threadID != mainThreadID
            else { return .none }
            let spawn = ((thread["source"] as? Obj)?["subAgent"] as? Obj)?["thread_spawn"] as? Obj
            let parentID = thread["parentThreadId"] as? String ?? spawn?["parent_thread_id"] as? String
            let title = SubagentTitle.codex(thread: thread)
                ?? SubagentTitle.clean(spawn?["agent_nickname"] as? String)
                ?? SubagentTitle.clean(spawn?["agent_role"] as? String)
            ensureSubagent(
                threadID, parentID: parentID, title: title, prompt: thread["preview"] as? String,
                model: thread["model"] as? String, effort: thread["reasoningEffort"] as? String, emit: emit)
            return .none

        case "thread/status/changed":
            guard let threadID = d["threadId"] as? String, threadID != mainThreadID, subagents[threadID] != nil,
                let status = (d["status"] as? Obj)?["type"] as? String
            else { return .none }
            if status == "systemError" {
                subagents[threadID]?.finished = true
                emit(.subagentFinished(id: threadID, state: .failed, summary: nil))
            }
            return .none

        case "turn/diff/updated":
            let threadID = d["threadId"] as? String
            if let patch = d["diff"] as? String {
                emitTo(threadID, .diff(patch), emit: emit)
            }
            return .none

        case "item/started":
            guard let item = d["item"] as? Obj else { return .none }
            let threadID = d["threadId"] as? String
            let isChild = threadID != nil && threadID != mainThreadID
            if item["type"] as? String == "collabAgentToolCall" {
                handleCollabItem(item, emit: emit)
            }
            if isChild, let cid = threadID { ensureSubagent(cid, emit: emit) }
            if item["type"] as? String == "agentMessage", item["phase"] as? String == "final_answer" {
                emitTo(threadID, .messageBoundary, emit: emit)
                emitTo(threadID, .finalAnswer, emit: emit)
                let itemID = item["id"] as? String ?? ""
                if isChild, let cid = threadID {
                    subagents[cid]?.answer = ""
                    subagents[cid]?.lastID = itemID
                } else {
                    main.answer = ""
                    main.lastID = itemID
                }
            } else if let title = NativeReply.activity(item) {
                if let key = item["id"] as? String {
                    if isChild, let cid = threadID { subagents[cid]?.runningTools.insert(key) }
                    else { main.runningTools.insert(key) }
                }
                let preview =
                    item["type"] as? String == "commandExecution" ? NativeReply.preview(item["command"]) : nil
                emitTo(threadID, .tool(title, preview: preview), emit: emit)
                if isChild, let cid = threadID { subagents[cid]?.answer = "" } else { main.answer = "" }
            }
            return .none

        case "item/agentMessage/delta":
            let threadID = d["threadId"] as? String
            let isChild = threadID != nil && threadID != mainThreadID
            if isChild, let cid = threadID { ensureSubagent(cid, emit: emit) }
            let key = d["itemId"] as? String ?? ""
            let delta = d["delta"] as? String ?? ""
            if isChild, let cid = threadID {
                if key != subagents[cid]?.lastID {
                    emit(.subagentEvent(id: cid, .messageBoundary))
                    subagents[cid]?.answer = ""
                    subagents[cid]?.lastID = key
                }
                let next = (subagents[cid]?.answer ?? "") + delta
                subagents[cid]?.answer = next
                emit(.subagentEvent(id: cid, .text(next)))
            } else {
                if key != main.lastID {
                    emit(.messageBoundary)
                    main.answer = ""
                    main.lastID = key
                }
                main.answer += delta
                emit(.text(main.answer))
            }
            return .none

        case "item/reasoning/summaryTextDelta":
            let threadID = d["threadId"] as? String
            let isChild = threadID != nil && threadID != mainThreadID
            let delta = d["delta"] as? String ?? ""
            if isChild, let cid = threadID {
                ensureSubagent(cid, emit: emit)
                let next = (subagents[cid]?.summary ?? "") + delta
                subagents[cid]?.summary = next
                emit(.subagentEvent(id: cid, .summary(next)))
            } else {
                main.summary += delta
                emit(.summary(main.summary))
            }
            return .none

        case "item/completed":
            guard let item = d["item"] as? Obj else { return .none }
            let threadID = d["threadId"] as? String
            let isChild = threadID != nil && threadID != mainThreadID
            if item["type"] as? String == "collabAgentToolCall" {
                handleCollabItem(item, emit: emit)
            }
            if let key = item["id"] as? String {
                if isChild, let cid = threadID {
                    if subagents[cid]?.runningTools.remove(key) != nil && subagents[cid]?.runningTools.isEmpty == true {
                        emit(.subagentEvent(id: cid, .toolFinished))
                    }
                } else if main.runningTools.remove(key) != nil && main.runningTools.isEmpty {
                    emit(.toolFinished)
                }
            }
            if item["type"] as? String == "agentMessage", let text = item["text"] as? String {
                let key = item["id"] as? String
                if isChild, let cid = threadID {
                    ensureSubagent(cid, emit: emit)
                    if let key, key != subagents[cid]?.lastID {
                        emit(.subagentEvent(id: cid, .messageBoundary))
                        subagents[cid]?.lastID = key
                    }
                    if item["phase"] as? String == "final_answer" {
                        emit(.subagentEvent(id: cid, .finalAnswer))
                    }
                    subagents[cid]?.answer = text
                    emit(.subagentEvent(id: cid, .text(text)))
                    if item["phase"] as? String == "commentary" {
                        emit(.subagentEvent(id: cid, .messageBoundary))
                        subagents[cid]?.answer = ""
                    }
                } else {
                    if let key, key != main.lastID {
                        emit(.messageBoundary)
                        main.lastID = key
                    }
                    if item["phase"] as? String == "final_answer" { emit(.finalAnswer) }
                    main.answer = text
                    emit(.text(main.answer))
                    if item["phase"] as? String == "commentary" {
                        emit(.messageBoundary)
                        main.answer = ""
                    }
                }
            }
            return .none

        case "turn/completed":
            let threadID = d["threadId"] as? String
            let turn = d["turn"] as? Obj
            let status = turn?["status"] as? String
            if let cid = threadID, cid != mainThreadID {
                if subagents[cid] != nil {
                    subagents[cid]?.finished = true
                    let state: SubagentState =
                        status == "completed" ? .done : (status == "interrupted" ? .stopped : .failed)
                    let text = subagents[cid]?.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    emit(.subagentFinished(id: cid, state: state, summary: text?.isEmpty == true ? nil : text))
                }
                return .none
            }
            guard status == "completed" else {
                throw ConnectionError.classify(String(describing: d["turn"]))
            }
            return .completed(main.answer)

        case "error":
            let threadID = d["threadId"] as? String
            if d["willRetry"] as? Bool != true {
                if let cid = threadID, cid != mainThreadID {
                    if subagents[cid] != nil {
                        subagents[cid]?.finished = true
                        emit(.subagentFinished(id: cid, state: .failed, summary: nil))
                    }
                    return .none
                }
                throw ConnectionError.classify(String(describing: d))
            }
            return .none

        default:
            return .none
        }
    }
}
