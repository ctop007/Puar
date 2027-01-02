import AppKit
import Carbon

enum ToolAction: Hashable, CaseIterable, Identifiable {
    case menu, clipboard, capture, regionTranslation, regionOCR, translate, pins, todo, notes, recording, audioRecording, proxy, brightness, transfer
    case selectionTranslation, window(WindowCommand)
    static let tools: [Self] = [.menu, .clipboard, .capture, .regionTranslation, .regionOCR, .selectionTranslation, .translate, .pins, .todo, .notes, .recording, .audioRecording, .proxy, .brightness, .transfer]
    static let allCases = tools + WindowCommand.allCases.map(Self.window)
    var rawValue: String {
        switch self {
        case .menu: return "menu"
        case .clipboard: return "clipboard"
        case .capture: return "capture"
        case .regionTranslation: return "regionTranslation"
        case .selectionTranslation: return "selectionTranslation"
        case .regionOCR: return "regionOCR"
        case .translate: return "translate"
        case .pins: return "pins"
        case .todo: return "todo"
        case .notes: return "notes"
        case .recording: return "recording"
        case .audioRecording: return "audioRecording"
        case .brightness: return "brightness"
        case .proxy: return "proxy"
        case .transfer: return "transfer"
        case .window(let command): return "window." + command.rawValue
        }
    }
    var id: Self { self }
    var title: String {
        switch self {
        case .brightness: return "显示器亮度"
        case .window(let command): return command.title
        case .regionOCR: return "截图取字"
        case .selectionTranslation: return "划词翻译"
        case .menu: return "打开 Puar"; case .clipboard: return "快捷剪贴板"; case .capture: return "区域截图"
        case .regionTranslation: return "截图翻译"; case .translate: return "剪贴板翻译"; case .pins: return "屏幕贴图"
        case .todo: return "待办"; case .notes: return "笔记"; case .recording: return "录屏"; case .audioRecording: return "录音"; case .proxy: return "网络代理"; case .transfer: return "局域网快传"
        }
    }
    var symbol: String {
        switch self {
        case .brightness: return "sun.max"
        case .window: return "rectangle.split.2x1"
        case .menu: return "sidebar.left"; case .clipboard: return "list.clipboard"; case .capture: return "viewfinder"
        case .regionTranslation: return "translate"
        case .selectionTranslation: return "text.cursor"
        case .regionOCR: return "text.viewfinder"
        case .translate: return "character.book.closed"; case .pins: return "pin"
        case .todo: return "checklist"; case .notes: return "note.text"; case .recording: return "video"; case .audioRecording: return "waveform"; case .proxy: return "network"; case .transfer: return "iphone.radiowaves.left.and.right"
        }
    }
    var module: String {
        switch self {
        case .brightness: return "显示器亮度"
        case .window: return "窗口管理"
        case .menu: return "通用"; case .clipboard: return "快捷剪贴板"
        case .capture, .regionOCR, .pins: return "截图与贴图"
        case .regionTranslation, .selectionTranslation, .translate: return "本机翻译"; case .todo,.notes: return "待办与笔记"; case .recording,.audioRecording: return "录屏与录音"; case .proxy: return "网络代理"; case .transfer: return "局域网快传"
        }
    }
    var initial: KeyChord? {
        // 默认仅绑定「区域截图」与「划词翻译」，避免占用过多组合键；其余功能由用户按需配置。
        switch self {
        case .capture:
            return KeyChord(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey), label: "A")
        case .selectionTranslation:
            return KeyChord(code: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey), label: "S")
        default:
            return nil
        }
    }
}
struct KeyChord: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let label: String
    func sameBinding(_ other: KeyChord) -> Bool { code == other.code && modifiers == other.modifiers }
    var display: String {
        [(controlKey,"⌃"),(optionKey,"⌥"),(shiftKey,"⇧"),(cmdKey,"⌘")].filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + label
    }
    init(code: UInt32, modifiers: UInt32, label: String) { self.code = code; self.modifiers = modifiers; self.label = label }
    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        let functionNames: [UInt16:String] = [122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]
        // 功能键允许单独使用；其他按键仍必须搭配 ⌃/⌥/⌘，避免裸键占用全系统输入。
        guard mask != 0 || functionNames[event.keyCode] != nil else { return nil }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        let raw = event.characters(byApplyingModifiers: []) ?? ""
        let names: [UInt16:String] = [49:"空格",36:"↩",48:"⇥",51:"⌫",123:"←",124:"→",125:"↓",126:"↑"]
        guard let text = functionNames[event.keyCode] ?? names[event.keyCode] ?? (raw.isEmpty ? nil : raw.uppercased()) else { return nil }
        self.init(code: UInt32(event.keyCode), modifiers: mask, label: text)
    }
}

@MainActor
final class Shortcuts: ObservableObject {
    @Published private(set) var chords: [ToolAction:KeyChord] = [:]
    @Published var errors: [ToolAction:String] = [:]
    var invoke: ((ToolAction) -> Void)?
    var recordBinding: ((KeyChord) -> Void)?
    func pressed(_ action: ToolAction) {
        if let recordBinding, let chord = chords[action] { recordBinding(chord) }
        else { invoke?(action) }
    }
    private var pressedToggleActions = Set<ToolAction>()
    private(set) weak var trackingMenu: NSMenu?
    private var trackingTimer: Timer?
    private var trackingObservers: [NSObjectProtocol] = []

    // AppKit 跟踪菜单时会延后分派 Carbon 快捷键。只在此期间取出热键事件，
    // 交回原注册目标处理，普通输入、菜单导航和快捷键录制仍沿用原路径。
    func observeMenus() {
        guard trackingObservers.isEmpty else { return }
        let center = NotificationCenter.default
        trackingObservers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let menu = note.object as? NSMenu, self.trackingMenu == nil else { return }
                self.trackingMenu = menu
                self.trackingTimer?.invalidate()
                let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.drainMenuHotKeys() }
                }
                self.trackingTimer = timer
                RunLoop.main.add(timer, forMode: .eventTracking)
            }
        })
        trackingObservers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let menu = note.object as? NSMenu, menu === self.trackingMenu else { return }
                self.endTracking()
            }
        })
    }

    private func endTracking() {
        trackingMenu = nil
        trackingTimer?.invalidate()
        trackingTimer = nil
    }

    private func drainMenuHotKeys() {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        var event: EventRef?
        guard ReceiveNextEvent(2, &types, 0, true, &event) == noErr, let event else { return }
        defer { ReleaseEvent(event) }
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    private var events: EventHandlerRef?
    private var refs: [ToolAction:EventHotKeyRef] = [:]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var spec = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            guard let ctx, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),nil,
                                    MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr, id.signature == 0x53424b59,
                  let action = ToolAction.allCases.enumerated().first(where: { $0.offset + 1 == Int(id.id) })?.element else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<Shortcuts>.fromOpaque(ctx).takeUnretainedValue()
            let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { manager.handle(action, isDown: isDown) }
            return noErr
        },2,&spec,Unmanaged.passUnretained(self).toOpaque(),&events)
        // 升级时优先沿用用户保存的快捷键，包括主动清空的绑定。
        for action in ToolAction.allCases {
            if let data = defaults.data(forKey: "key." + action.rawValue) {
                chords[action] = try? JSONDecoder().decode(KeyChord.self, from: data)
            }
        }
        for action in ToolAction.allCases where defaults.data(forKey: "key." + action.rawValue) == nil {
            guard let chord = action.initial else { continue }
            if chords.values.contains(where: { $0.sameBinding(chord) }) {
                errors[action] = "默认组合键已被其他命令使用"
            } else { chords[action] = chord }
        }
    }
    func handle(_ action: ToolAction, isDown: Bool) {
        if action == .clipboard || action == .recording || action == .audioRecording {
            if isDown {
                guard pressedToggleActions.insert(action).inserted else { return }
            } else {
                pressedToggleActions.remove(action)
                return
            }
        }
        if isDown { pressed(action) }
    }
    func sync(_ enabled: (ToolAction) -> Bool) {
        for a in ToolAction.allCases {
            if !enabled(a) { unregister(a) }
            else if refs[a] == nil, let chord = chords[a] { _ = set(a, chord, persist: false) }
        }
    }
    static func systemBindings() -> [KeyChord] {
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr, let raw,
              let rows = raw.takeRetainedValue() as? [[String:Any]] else { return [] }
        return rows.compactMap { row in
            guard row[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = row[kHISymbolicHotKeyCode as String] as? NSNumber,
                  let modifiers = row[kHISymbolicHotKeyModifiers as String] as? NSNumber else { return nil }
            return KeyChord(code:code.uint32Value,modifiers:modifiers.uint32Value,label:"")
        }
    }
    func isRegistered(_ action: ToolAction) -> Bool { refs[action] != nil }
    func unregister(_ a: ToolAction) {
        pressedToggleActions.remove(a)
        if let ref = refs.removeValue(forKey: a) { UnregisterEventHotKey(ref) }
    }
    @discardableResult func set(_ action: ToolAction, _ chord: KeyChord?, persist: Bool = true) -> Bool {
        // 相同键位可沿用已有注册，显示名称和保存的偏好仍要同步。
        if let chord, refs[action] == nil || chords[action]?.sameBinding(chord) != true {
            guard events != nil else { errors[action] = "快捷键监听未启动，请重新打开 Puar"; return false }
            if chords.contains(where: { $0.key != action && $0.value.sameBinding(chord) }) {
                errors[action] = "已被 Puar 中的其他命令使用"; return false
            }
            if Self.systemBindings().contains(where: { $0.sameBinding(chord) }) {
                errors[action] = "此组合键已用于系统快捷键"; return false
            }
            guard let index = ToolAction.allCases.firstIndex(of: action) else {
                errors[action] = "无法识别快捷键命令"; return false
            }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x53424b59, id: UInt32(index + 1))
            guard RegisterEventHotKey(chord.code,chord.modifiers,id,GetApplicationEventTarget(),OptionBits(kEventHotKeyExclusive),&ref) == noErr, let ref else {
                errors[action] = "系统或其他应用已使用此组合键"; return false
            }
            unregister(action)
            refs[action] = ref
        } else if chord == nil { unregister(action) }
        chords[action] = chord
        errors[action] = nil
        if persist { defaults.set(chord.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "key." + action.rawValue) }
        return true
    }
    func usesDefault(for action: ToolAction) -> Bool {
        guard let initial = action.initial else { return chords[action] == nil }
        return chords[action]?.sameBinding(initial) == true
    }

    @discardableResult
    func restoreDefault(for action: ToolAction) -> Bool {
        guard set(action, action.initial, persist: false) else { return false }
        // 移除这项自定义记录，让以后的键位升级仍能采用产品默认值。
        defaults.removeObject(forKey: "key." + action.rawValue)
        return true
    }

    func restoreDefaults() -> Bool {
        let previous = chords
        let previouslyActive = Set(refs.keys)
        for action in ToolAction.allCases { unregister(action) }
        chords = [:]; errors = [:]
        for action in ToolAction.allCases {
            guard set(action,action.initial,persist:false) else {
                let conflicts = errors
                for registered in ToolAction.allCases { unregister(registered) }
                chords = previous; errors = conflicts
                for registered in previouslyActive { _ = set(registered,previous[registered],persist:false) }
                errors.merge(conflicts) { _, reason in reason }
                return false
            }
        }
        for action in ToolAction.allCases { defaults.removeObject(forKey:"key." + action.rawValue) }
        return true
    }
    func shutdown() {
        endTracking()
        trackingObservers.forEach { NotificationCenter.default.removeObserver($0) }
        trackingObservers.removeAll()
        for a in ToolAction.allCases { unregister(a) }
        if let events { RemoveEventHandler(events) }
        events = nil
    }
}
