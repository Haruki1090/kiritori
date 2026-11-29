import AppKit
import Carbon.HIToolbox
import KiritoriCore

/// グローバルショートカットの登録。Carbon の RegisterEventHotKey を使う
/// （アクセシビリティの許可が要らず、他のアプリが前面でも届く）。
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var settingIDs: Set<UInt32> = []
    private var nextID: UInt32 = 1
    private var installed = false
    private static let signature: OSType = 0x4B_52_54_52  // 'KRTR'

    /// 登録に成功したら true。他のアプリやシステムが同じ組み合わせを持っていると失敗する。
    @discardableResult
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) -> Bool {
        guard combo.hasModifier else { return false }
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            combo.keyCode, combo.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        handlers[id] = handler
        settingIDs.insert(id)
        return true
    }

    /// 修飾キーなしでも登録できる版。範囲選択の間だけ Esc を取る、といった一時的な用途に使う。
    /// 戻り値は `unregister` に渡す番号。
    func registerRaw(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: id)
    }

    /// 設定で割り当てたショートカットだけを外す（一時的な登録は残す）。
    func unregisterAll() {
        for id in settingIDs { unregister(id) }
        settingIDs.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                if status == noErr {
                    let id = hotKeyID.id
                    DispatchQueue.main.async { HotKeyCenter.shared.fire(id) }
                }
                return noErr
            }, 1, &spec, nil, nil)
    }
}

extension KeyCombo {
    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if command { m |= UInt32(cmdKey) }
        if shift { m |= UInt32(shiftKey) }
        if option { m |= UInt32(optionKey) }
        if control { m |= UInt32(controlKey) }
        return m
    }

    /// メニュー項目に表示するための変換。
    var menuModifierMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        return m
    }

    /// キー入力イベントから作る（設定画面の録り直し用）。
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        self.init(
            keyCode: UInt32(event.keyCode),
            command: flags.contains(.command), shift: flags.contains(.shift),
            option: flags.contains(.option), control: flags.contains(.control))
        guard hasModifier else { return nil }
    }
}
