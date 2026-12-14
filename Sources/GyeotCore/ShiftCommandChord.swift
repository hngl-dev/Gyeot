import AppKit
import Carbon
import IOKit.hidsystem

/// macOS의 Shift + F13 단축키 이벤트에서 왼쪽 Shift만 허용합니다.
/// F13에는 키보드에 따라 .function 플래그가 함께 옵니다.
public struct ShiftF13HotKey {
    private var down = false

    public init() {}

    public mutating func update(pressed: Bool, flags: NSEvent.ModifierFlags) -> Bool {
        let wasDown = down
        down = pressed
        let shifts = flags.rawValue & UInt(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK)
        return pressed && !wasDown && flags.contains(.shift)
            && shifts == UInt(NX_DEVICELSHIFTKEYMASK)
            && flags.intersection([.command, .control, .option]).isEmpty
    }
}

/// 키보드가 좌우 플래그를 생략하면 flagsChanged에서 받은 키 코드로 방향을 기억합니다.
public struct ShiftCommandChord {
    private var leftShift = false
    private var rightCommand = false
    private var fired = false

    public init() {}

    public mutating func update(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        let key = Int(keyCode)
        let shifts = flags.rawValue & UInt(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK)
        let commands = flags.rawValue & UInt(NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK)

        if !flags.contains(.shift) {
            leftShift = false
        } else if shifts != 0 {
            leftShift = shifts == UInt(NX_DEVICELSHIFTKEYMASK)
        } else if key == kVK_Shift || key == kVK_RightShift {
            leftShift = key == kVK_Shift
        }

        if !flags.contains(.command) {
            rightCommand = false
        } else if commands != 0 {
            rightCommand = commands == UInt(NX_DEVICERCMDKEYMASK)
        } else if key == kVK_RightCommand || key == kVK_Command {
            rightCommand = key == kVK_RightCommand
        }

        if !flags.contains([.shift, .command]) { fired = false }
        guard !fired, leftShift, rightCommand, key == kVK_Shift || key == kVK_RightCommand,
            flags.intersection([.control, .option, .function]).isEmpty
        else { return false }
        fired = true
        return true
    }
}
