import AppKit
import Combine
import Darwin
import GyeotCore
import SwiftUI

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = Workspace()
    private let panel = ComposerWindow(QuickPanelLayout.compact)
    private var ledger: NSWindow?
    private var preferences: NSWindow?
    private var item: NSStatusItem!
    private var providerSubscription: AnyCancellable?
    private var launcher: Launcher!
    private var shortcuts: Shortcuts!
    private var monitors = [Any]()
    private var previous: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        panel.title = "빠른 입력"
        panel.takesKeys = true
        panel.acceptsMouseMovedEvents = true
        let host = NSHostingView(
            rootView: QuickPanel(state: state) { [weak panel] height in
                panel?.resizeConversation(height)
            })
        host.sizingOptions = []
        panel.contentView = host
        state.onHide = { [weak self] in self?.hide(true) }
        state.onPanel = { [weak self] in self?.show() }
        state.onSession = { [weak self] in self?.sessions() }
        state.onPreferences = { [weak self] in self?.settings() }
        state.onLauncher = { [weak self] in self?.launcher.refresh() }
        state.onShortcut = { [weak self] in self?.installShortcuts() }
        state.onCount = { [weak self] count in self?.item.button?.title = count == 0 ? "" : " \(count)" }
        launcher = Launcher(state: state)
        shortcuts = Shortcuts(state: state) { [weak self] in self?.toggle() }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        providerSubscription = state.$selected.combineLatest(state.$sessions)
            .compactMap { id, sessions in sessions.first { $0.id == id }?.provider }
            .removeDuplicates()
            .sink { [weak self] provider in
                guard let button = self?.item.button else { return }
                button.image =
                    provider.logo ?? NSImage(systemSymbolName: "circle.hexagongrid.fill", accessibilityDescription: nil)
                button.setAccessibilityLabel("AI 작업 패널 · " + provider.rawValue)
            }
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(statusClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        launcher.refresh()
        installShortcuts()
        state.refreshAll()
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
            handler: { [weak self] _ in
                self?.launcher.dismiss()
                if self?.state.visible == true { self?.hide(false) }
            })
        {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] e in
                guard let self else { return e }
                if e.window !== self.launcher.anchor && e.window !== self.launcher.flyout { self.launcher.dismiss() }
                if self.state.visible && (e.window === self.ledger || e.window === self.preferences) && e.window != nil
                {
                    self.hide(false)
                }
                return e
            })
        {
            monitors.append(local)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screens), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        show()
    }
    func installMainMenu() {
        let root = NSMenu()
        func submenu(_ title: String, _ definitions: [(String, Selector, String)]) {
            let group = NSMenuItem()
            root.addItem(group)
            let menu = NSMenu(title: title)
            group.submenu = menu
            for (name, action, key) in definitions {
                let it = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
                if responds(to: action) { it.target = self }
            }
        }
        submenu("AI 작업 패널", [("설정…", #selector(settings), ","), ("종료", #selector(exitApp), "q")])
        submenu(
            "파일",
            [
                ("새 대화", #selector(newSession), "n"), ("세션 열기", #selector(sessions), "j"),
                ("창 닫기", #selector(closeFocused), "w"),
            ])
        submenu(
            "편집",
            [
                ("실행 취소", Selector(("undo:")), "z"), ("다시 실행", Selector(("redo:")), "Z"),
                ("잘라내기", #selector(NSText.cut(_:)), "x"), ("복사", #selector(NSText.copy(_:)), "c"),
                ("붙여넣기", #selector(NSText.paste(_:)), "v"), ("전체 선택", #selector(NSText.selectAll(_:)), "a"),
            ])
        NSApp.mainMenu = root
    }
    @objc private func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            for (label, selector) in [
                (
                    state.shortcut == .none || !state.shortcutMessage.isEmpty
                        ? "입력창 열기" : "입력창 열기 · " + state.shortcutLabel, #selector(show)
                ), ("새 대화", #selector(newSession)),
                ("세션 열기", #selector(sessions)), ("설정…", #selector(settings)), ("종료", #selector(exitApp)),
            ] {
                menu.addItem(withTitle: label, action: selector, keyEquivalent: "").target = self
            }
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            toggle()
        }
    }
    @objc private func closeFocused() { if state.visible { hide(true) } else { NSApp.keyWindow?.performClose(nil) } }
    @objc private func screens() {
        launcher.refresh()
        if state.visible { show() }
    }
    @objc private func newSession() {
        state.new()
        if ledger?.isKeyWindow != true { show() }
    }
    @objc private func exitApp() { NSApp.terminate(nil) }
    func toggle() { if state.visible { hide(true) } else { show() } }
    private func installShortcuts() {
        shortcuts.install()
        let active = state.shortcut != .none && state.shortcutMessage.isEmpty
        item.button?.toolTip = (active ? "입력창 열기 · " + state.shortcutLabel : "입력창 열기") + " · 오른쪽 클릭으로 메뉴 보기"
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if state.shortcut == .chord && state.fallbackActive && Shortcuts.canListen { installShortcuts() }
    }
    @objc func show() {
        launcher.dismiss()
        if state.index.archived(state.selected) { state.new() }
        if !state.visible { previous = NSWorkspace.shared.frontmostApplication }
        panel.prepareToShow()
        panel.place(on: launcher.screen)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !state.visible && !reduce { panel.alphaValue = 0.05 } else { panel.alphaValue = 1 }
        state.visible = true
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        panel.makeKey()
        state.focusID += 1
        if !reduce {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                panel.animator().alphaValue = 1
            }
        }
    }
    func hide(_ restore: Bool) {
        guard state.visible else { return }
        state.visible = false
        panel.dismissSoftly()
        if restore, let previous, previous.processIdentifier != getpid(),
            NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        {
            previous.activate(options: [])
        }
        previous = nil
    }
    private func window<V: View>(_ title: String, size: NSSize, resizable: Bool = true, view: V) -> NSWindow {
        var flags: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { flags.insert(.resizable) }
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: flags, backing: .buffered, defer: false)
        w.title = title
        w.contentView = NSHostingView(rootView: view)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setContentSize(size)
        w.center()
        w.setFrameAutosaveName(title)
        return w
    }
    @objc func sessions() {
        hide(false)
        if ledger == nil {
            let session = window("세션", size: NSSize(width: 1160, height: 780), view: SessionsView(state: state))
            session.styleMask.insert(.fullSizeContentView)
            session.titlebarAppearsTransparent = true
            session.titleVisibility = .hidden
            session.appearance = NSAppearance(named: .darkAqua)
            session.backgroundColor = NSColor(white: 0.096, alpha: 1)
            session.minSize = NSSize(width: 960, height: 600)
            ledger = session
        }
        NSApp.activate()
        ledger?.makeKeyAndOrderFront(nil)
        state.focusID += 1
    }
    @objc func settings() {
        hide(false)
        if preferences == nil {
            preferences = window(
                "설정", size: NSSize(width: 656, height: 687), resizable: false, view: PreferencesView(state: state))
        }
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        state.shutdown()
        shortcuts.release()
        monitors.forEach { NSEvent.removeMonitor($0) }
    }
}
MainActor.assumeIsolated {
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    if CommandLine.arguments.dropFirst().first == "--panel-mac" {
        guard (4...5).contains(CommandLine.arguments.count),
            let p = Provider.allCases.first(where: { $0.executable == CommandLine.arguments[2] }),
            let data = Data(base64Encoded: CommandLine.arguments[3]),
            let targets = try? JSONDecoder().decode([DesktopTarget].self, from: data),
            !targets.isEmpty
        else { exit(2) }
        app.setActivationPolicy(.accessory)
        DesktopAccess(provider: p, targets: targets).serve()
        exit(0)
    }
    if CommandLine.arguments.dropFirst().first == "--panel-mcp" {
        guard (4...5).contains(CommandLine.arguments.count), let id = UUID(uuidString: CommandLine.arguments[2]),
            let target = Provider.allCases.first(where: { $0.executable == CommandLine.arguments[3] }),
            let server = SharedServer(id: id, target: target)
        else { exit(2) }
        app.setActivationPolicy(.accessory)
        server.serve { question in
            if hasHostAccess(target), !question.input && question.choices.isEmpty { return .allow("") }
            return Consent.ask(question, source: "공용 연결 · " + target.rawValue)
        }
        exit(0)
    }
    let controller = AppController()
    app.setActivationPolicy(.accessory)
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
}
