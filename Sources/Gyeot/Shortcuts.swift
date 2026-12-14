import AppKit
import Carbon
import GyeotCore

@MainActor final class Shortcuts {
    private var ref: EventHotKeyRef?
    private var listener: EventHandlerRef?
    private var global: Any?, local: Any?
    private var chord = ShiftCommandChord()
    private var f13 = ShiftF13HotKey()
    static var canListen: Bool { CGPreflightListenEventAccess() || AXIsProcessTrusted() }
    private let state: Workspace
    let toggle: () -> Void
    init(state: Workspace, toggle: @escaping () -> Void) {
        self.state = state
        self.toggle = toggle
    }
    func install() {
        release()
        state.shortcutMessage = ""
        state.fallbackActive = false
        guard state.shortcut != .none else { return }
        if state.shortcut == .chord {
            local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.process(event)
                return event
            }
            if Self.canListen {
                global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                    self?.process(event)
                }
            }
            if global != nil { return }
            state.fallbackActive = true
        }
        register(state.fallbackActive ? .gyeot : state.shortcut)
    }

    private func register(_ shortcut: Shortcut) {
        let key: Int
        let mods: Int
        switch shortcut {
        case .shiftF13: (key, mods) = (kVK_F13, shiftKey)
        case .alternate: (key, mods) = (kVK_ANSI_G, optionKey | shiftKey)
        case .control: (key, mods) = (kVK_Space, controlKey | optionKey)
        case .gyeot: (key, mods) = (kVK_ANSI_G, controlKey | optionKey)
        case .none, .chord: return
        }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        ]
        if shortcut == .shiftF13 {
            specs.append(
                EventTypeSpec(
                    eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, pointer in
                guard let pointer, let event else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x4759_4F54
                else { return OSStatus(eventNotHandledErr) }
                let instance = Unmanaged<Shortcuts>.fromOpaque(pointer).takeUnretainedValue()
                if instance.state.shortcut == .shiftF13 {
                    let flags =
                        NSApp.currentEvent?.modifierFlags
                        ?? NSEvent.ModifierFlags(
                            rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
                    guard
                        instance.f13.update(
                            pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed), flags: flags)
                    else { return noErr }
                }
                DispatchQueue.main.async { instance.toggle() }
                return noErr
            }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), &listener)
        let result = RegisterEventHotKey(
            UInt32(key), UInt32(mods), EventHotKeyID(signature: 0x4759_4F54, id: 1),
            GetApplicationEventTarget(), 0,
            &ref)
        if result != noErr || listener == nil {
            release()
            state.fallbackActive = false
            state.shortcutMessage = "\(shortcut.rawValue) 등록에 실패했습니다. 다른 키를 선택해 주세요."
        }
    }
    private func process(_ event: NSEvent) {
        if chord.update(keyCode: event.keyCode, flags: event.modifierFlags) { toggle() }
    }
    func release() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        if let listener {
            RemoveEventHandler(listener)
            self.listener = nil
        }
        if let global {
            NSEvent.removeMonitor(global)
            self.global = nil
        }
        if let local {
            NSEvent.removeMonitor(local)
            self.local = nil
        }
        chord = ShiftCommandChord()
        f13 = ShiftF13HotKey()
    }
}
