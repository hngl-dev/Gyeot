import AppKit
import ApplicationServices
import Carbon
import GyeotCore
import ScreenCaptureKit

private typealias Payload = [String: Any]

// 호스트가 전체 액세스로 시작한 CLI의 자식 프로세스에서만 유효합니다.
// 독립 실행, 부모 종료, 제공자 연결 해제 또는 권한 변경 시에는 매번 다시 확인합니다.
@MainActor func hasHostAccess(_ provider: Provider) -> Bool {
    let args = CommandLine.arguments
    guard args.count == 5, let host = Int32(args[4]), host > 1,
        let app = NSRunningApplication(processIdentifier: host), !app.isTerminated,
        app.executableURL?.resolvingSymlinksInPath() == Bundle.main.executableURL?.resolvingSymlinksInPath(),
        ToolSettings.load(.standard)[provider].access == .full,
        !UserDefaults.standard.bool(forKey: "off." + provider.executable)
    else { return false }
    var pid = getppid()
    for _ in 0..<4 {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else {
            return false
        }
        pid = Int32(info.pbi_ppid)
        if pid == host { return true }
    }
    return false
}

@MainActor final class DesktopAccess {
    let provider: Provider
    let targets: [DesktopTarget]
    private var controls = [String: (Int32, AXUIElement)]()
    private var controlSequence = 0
    private var captured = [Int32: (CGWindowID, CGRect, CGSize)]()
    init(provider: Provider, targets: [DesktopTarget]) {
        self.provider = provider
        self.targets = targets
    }

    static func target(_ app: NSRunningApplication) -> DesktopTarget? {
        guard app.processIdentifier > 0, app.processIdentifier != getpid(), !app.isTerminated,
            let name = app.localizedName, !name.isEmpty, let bundle = app.bundleIdentifier,
            bundle != Bundle.main.bundleIdentifier
        else { return nil }
        // 로그인 때 실행한 Finder 등은 launchDate가 없으므로 실제 프로세스의 시작 시각으로 재실행을 구분합니다.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let launch: Double
        if proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size {
            launch = Double(info.pbi_start_tvsec) * 1_000_000 + Double(info.pbi_start_tvusec)
        } else if let date = app.launchDate {
            launch = (date.timeIntervalSince1970 * 1_000_000).rounded()
        } else {
            return nil
        }
        return DesktopTarget(pid: app.processIdentifier, name: name, bundle: bundle, launched: launch)
    }
    static func application(_ target: DesktopTarget) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: target.pid), Self.target(app) == target else {
            return nil
        }
        return app
    }

    private static func tool(_ key: String, _ summary: String, _ extra: [String: String] = [:], required: [String] = [])
        -> Payload
    {
        var props: Payload = ["app_id": ["type": "string", "description": "Selected application ID"]]
        for (name, type) in extra { props[name] = ["type": type] }
        return [
            "name": key, "description": summary,
            "inputSchema": [
                "type": "object", "properties": props, "required": ["app_id"] + required, "additionalProperties": false,
            ] as Payload,
        ]
    }
    private static var definitions: [Payload] {
        [
            [
                "name": "selected_apps", "description": "List only apps explicitly selected with @ for this request.",
                "inputSchema": ["type": "object", "properties": Payload()] as Payload,
            ],
            tool(
                "inspect",
                "Read the visible accessibility tree of a selected Mac app. Returns window text and control IDs."),
            tool(
                "capture", "Capture only the selected app window. Optional window index starts at zero.",
                ["window": "integer"]),
            tool(
                "press", "Press a control ID returned by the last inspect.", ["control": "string"],
                required: ["control"]),
            tool(
                "set_value", "Set a non-secure editable control's text by ID.",
                ["control": "string", "text": "string"], required: ["control", "text"]),
            tool(
                "click", "Click in the last captured image. x and y are pixels from its upper left.",
                ["x": "integer", "y": "integer"], required: ["x", "y"]),
            tool(
                "scroll", "Scroll vertically in the last captured image. A positive amount scrolls up.",
                ["x": "integer", "y": "integer", "amount": "integer"], required: ["x", "y", "amount"]),
            tool(
                "type_text", "Type into the selected app's focused non-secure text field.", ["text": "string"],
                required: ["text"]),
            tool(
                "key", "Press one key: return, tab, escape, up, down, left, right, delete or space.", ["key": "string"],
                required: ["key"]),
        ]
    }
    private enum Failure: String, Error {
        case gone = "선택한 앱이 닫혔거나 다시 실행됐습니다. @로 다시 선택해 주세요."
        case permission = "시스템 설정에서 손쉬운 사용 권한을 허용한 후 다시 시도하세요."
        case capture = "선택한 창을 캡처하지 못했습니다. 창 표시 상태와 화면 기록 권한을 확인하세요."
        case focus = "대상 앱이나 창이 앞에 있지 않습니다. 창을 표시하고 다시 확인하세요."
        case unavailable = "요소가 바뀌었거나 지원하지 않는 동작입니다. 창을 다시 확인하세요."
        case denied = "사용자가 거절했습니다. 이 동작을 재시도하지 마세요."
        case protected = "보호된 입력란은 직접 조작할 수 없습니다."
    }

    private func attr<T>(_ element: AXUIElement, _ name: String) -> T? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success else { return nil }
        return ref as? T
    }
    private func protected(_ el: AXUIElement) -> Bool {
        let role: String = attr(el, kAXSubroleAttribute) ?? ""
        return role.localizedCaseInsensitiveContains("secure") || (attr(el, "AXProtectedContent") as Bool? == true)
    }
    private func verify(_ element: AXUIElement, _ target: DesktopTarget) throws {
        var pid: pid_t = 0
        guard Self.application(target) != nil else { throw Failure.gone }
        guard AXUIElementGetPid(element, &pid) == .success, pid == target.pid else { throw Failure.focus }
        if protected(element) { throw Failure.protected }
    }
    private func inspect(_ root: AXUIElement, _ target: DesktopTarget) throws -> String {
        controls.removeAll()
        var lines = [String]()
        var visited = Set<AXUIElement>()
        let deadline = Date().addingTimeInterval(8)
        func walk(_ el: AXUIElement, _ depth: Int) {
            guard depth < 20, lines.count < 300, visited.count < 600, Date() < deadline,
                visited.insert(el).inserted, (try? verify(el, target)) != nil
            else { return }
            let role: String = attr(el, kAXRoleAttribute) ?? "AXElement"
            let values = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute].compactMap {
                key -> String? in
                if let text: String = attr(el, key), !text.isEmpty {
                    return String(text.prefix(260)).replacingOccurrences(of: "\n", with: " ")
                }
                return nil
            }
            if !values.isEmpty || !["AXGroup", "AXLayoutArea", "AXSplitGroup"].contains(role) {
                controlSequence += 1
                let id = String(controlSequence)
                controls[id] = (target.pid, el)
                lines.append("[\(id)] \(role) " + values.joined(separator: " · "))
            }
            let children: [AXUIElement] = attr(el, kAXVisibleChildrenAttribute) ?? attr(el, kAXChildrenAttribute) ?? []
            for c in children.prefix(300) { walk(c, depth + 1) }
        }
        let windows: [AXUIElement] = attr(root, kAXWindowsAttribute) ?? []
        for w in windows.prefix(12) where attr(w, kAXMinimizedAttribute) as Bool? != true { walk(w, 0) }
        guard !lines.isEmpty else { throw Failure.unavailable }
        return String(lines.joined(separator: "\n").prefix(38000))
    }

    private func capture(_ t: DesktopTarget, _ index: Int) async throws -> Payload {
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw Failure.capture
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let windows = content.windows.filter {
            $0.owningApplication?.processID == t.pid && $0.windowLayer == 0 && $0.frame.width > 8 && $0.frame.height > 8
        }
        guard windows.indices.contains(index), Self.application(t) != nil else { throw Failure.capture }
        let window = windows[index]
        let scale = min(1.0, 1440 / max(window.frame.width, window.frame.height))
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
        guard Self.application(t) != nil,
            let data = NSBitmapImageRep(cgImage: image).representation(
                using: .jpeg, properties: [.compressionFactor: 0.83])
        else { throw Failure.capture }
        captured[t.pid] = (window.windowID, window.frame, CGSize(width: image.width, height: image.height))
        return [
            "content": [
                ["type": "text", "text": "window \(index) of \(windows.count), \(image.width) × \(image.height)"],
                ["type": "image", "mimeType": "image/jpeg", "data": data.base64EncodedString()],
            ]
        ]
    }
    private func point(_ params: Payload, _ t: DesktopTarget) throws -> CGPoint {
        guard let (id, frame, size) = captured[t.pid], let x = params["x"] as? Int, let y = params["y"] as? Int,
            x >= 0, y >= 0, CGFloat(x) < size.width, CGFloat(y) < size.height,
            let windows = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [Payload],
            let first = windows.first,
            first[kCGWindowOwnerPID as String] as? Int32 == t.pid,
            let bounds = first[kCGWindowBounds as String] as? [String: Any],
            CGRect(dictionaryRepresentation: bounds as CFDictionary) == frame
        else { throw Failure.unavailable }
        let p = CGPoint(
            x: frame.minX + CGFloat(x) * frame.width / size.width,
            y: frame.minY + CGFloat(y) * frame.height / size.height)
        var ref: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &ref) == .success,
            let ref
        else { throw Failure.unavailable }
        try verify(ref, t)
        return p
    }
    private func textResult(_ s: String, failed: Bool = false) -> Payload {
        ["content": [["type": "text", "text": s]], "isError": failed]
    }

    private func execute(_ method: String, _ params: Payload) async throws -> Payload {
        if method == "selected_apps" {
            return textResult(targets.map { "\($0.id) · \($0.name)" }.joined(separator: "\n"))
        }
        guard let id = params["app_id"] as? String, let t = targets.first(where: { $0.id == id }),
            Self.application(t) != nil
        else { throw Failure.gone }
        let verbs = [
            "inspect": "창의 텍스트와 컨트롤 읽기", "capture": "이 앱의 창 한 개 캡처", "press": "컨트롤 누르기", "set_value": "입력란 변경",
            "click": "화면 위치 클릭", "key": "키 누르기", "type_text": "텍스트 입력", "scroll": "화면 스크롤",
        ]
        guard let verb = verbs[method] else { throw Failure.unavailable }
        var info = "대상   \(t.name) · \(t.bundle)\n"
        if ["inspect", "capture"].contains(method) { info += "창에 보이는 개인 정보가 \(provider.rawValue)에 전달될 수 있습니다.\n" }
        if let key = params["control"] as? String, let (pid, control) = controls[key], pid == t.pid {
            let title: String =
                attr(control, kAXTitleAttribute) ?? attr(control, kAXDescriptionAttribute) ?? attr(
                    control, kAXRoleAttribute) ?? ""
            info += "요소   \(title)\n"
        }
        let details = try JSONSerialization.data(
            withJSONObject: params, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        info += String(decoding: details, as: UTF8.self)
        let focus = ["inspect", "capture"].contains(method) ? nil : Self.application(t)
        if hasHostAccess(provider) {
            focus?.activate(options: [])
        } else {
            guard
                case .allow = Consent.ask(
                    ToolQuestion(t.name + " · " + verb, info), source: provider.rawValue + " · Mac 제어",
                    focusOnApproval: focus)
            else { throw Failure.denied }
        }
        guard let app = Self.application(t) else { throw Failure.gone }
        if method == "capture" { return try await capture(t, params["window"] as? Int ?? 0) }
        guard AXIsProcessTrusted() else {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            throw Failure.permission
        }
        let root = AXUIElementCreateApplication(t.pid)
        AXUIElementSetMessagingTimeout(root, 0.8)
        if method == "inspect" { return textResult(try inspect(root, t)) }
        for _ in 0..<20 where !app.isActive { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 100_000_000)
        guard Self.application(t) != nil else { throw Failure.gone }
        guard app.isActive else { throw Failure.focus }
        switch method {
        case "press", "set_value":
            guard let key = params["control"] as? String, let (pid, el) = controls[key], pid == t.pid else {
                throw Failure.unavailable
            }
            try verify(el, t)
            if method == "press" {
                guard AXUIElementPerformAction(el, kAXPressAction as CFString) == .success else {
                    throw Failure.unavailable
                }
            } else {
                guard let text = params["text"] as? String,
                    AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, text as CFString) == .success
                else { throw Failure.unavailable }
            }
        case "click", "scroll":
            let location = try point(params, t)
            guard let primary = NSScreen.screens.first, let (window, frame, _) = captured[t.pid] else {
                throw Failure.unavailable
            }
            // 다른 프로세스의 창에 직접 보낼 때 AppKit이 기준 화면의 높이로 Y축을 뒤집습니다.
            // 전역 좌표를 다시 대입하면 전달할 창의 로컬 위치가 사라집니다.
            let local = CGPoint(x: location.x - frame.minX, y: primary.frame.height - (location.y - frame.minY))
            func pointer(_ kind: NSEvent.EventType) throws -> CGEvent {
                guard
                    let mouse = NSEvent.mouseEvent(
                        with: kind, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: Int(window), context: nil, eventNumber: 0, clickCount: 1,
                        pressure: kind == .leftMouseDown ? 1 : 0),
                    let event = mouse.cgEvent
                else { throw Failure.unavailable }
                event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
                event.setIntegerValueField(
                    .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
                return event
            }
            if method == "scroll" {
                guard let amount = params["amount"] as? Int, (-50...50).contains(amount), amount != 0 else {
                    throw Failure.unavailable
                }
                let event = try pointer(.mouseMoved)
                event.type = .scrollWheel
                event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(amount))
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(amount))
                event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(amount * 10))
                event.postToPid(t.pid)
            } else {
                let down = try pointer(.leftMouseDown)
                let up = try pointer(.leftMouseUp)
                down.postToPid(t.pid)
                up.postToPid(t.pid)
            }
        case "key", "type_text":
            guard let focused: AXUIElement = attr(root, kAXFocusedUIElementAttribute) else { throw Failure.unavailable }
            try verify(focused, t)
            if method == "type_text" {
                guard let text = params["text"] as? String,
                    AXUIElementSetAttributeValue(focused, kAXSelectedTextAttribute as CFString, text as CFString)
                        == .success
                else { throw Failure.unavailable }
            } else {
                let codes = [
                    "return": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape, "up": kVK_UpArrow,
                    "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "delete": kVK_Delete,
                    "space": kVK_Space,
                ]
                guard let key = params["key"] as? String, let code = codes[key] else { throw Failure.unavailable }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
                    else { throw Failure.unavailable }
                    event.flags = []
                    event.postToPid(t.pid)
                }
            }
        default: throw Failure.unavailable
        }
        controls.removeAll()
        captured[t.pid] = nil
        return textResult("동작을 전달했습니다. 같은 앱의 화면이나 요소를 다시 확인하세요.")
    }

    private func handle(_ data: Data) async {
        guard let input = try? JSONSerialization.jsonObject(with: data) as? Payload,
            let id = input["id"], let method = input["method"] as? String
        else { return }
        let params = input["params"] as? Payload ?? [:]
        var output: Payload = ["id": id, "jsonrpc": "2.0"]
        switch method {
        case "initialize":
            output["result"] =
                [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2025-03-26",
                    "capabilities": ["tools": Payload()], "serverInfo": ["name": "panel_mac", "version": "1.0"],
                ] as Payload
        case "tools/list": output["result"] = ["tools": Self.definitions]
        case "ping": output["result"] = Payload()
        case "tools/call":
            do {
                output["result"] = try await execute(
                    params["name"] as? String ?? "", params["arguments"] as? Payload ?? [:])
            } catch {
                output["result"] = textResult((error as? Failure)?.rawValue ?? Failure.capture.rawValue, failed: true)
            }
        default: output["error"] = ["code": -32601, "message": "Unknown method"] as Payload
        }
        guard var response = try? JSONSerialization.data(withJSONObject: output) else { return }
        response.append(10)
        try? FileHandle.standardOutput.write(contentsOf: response)
    }
    func serve() {
        DispatchQueue.global().async {
            while let line = readLine() {
                let done = DispatchSemaphore(value: 0)
                Task { @MainActor in
                    await self.handle(Data(line.utf8))
                    done.signal()
                }
                done.wait()
            }
            exit(0)
        }
        NSApp.run()
    }
}
