import SwiftUI

enum MobileShortcut: String, CaseIterable {
    case undo, copy, paste, selectAll, redo, cut, escape, left, right, down, up, erase
    static let defaults = "undo,copy,paste,selectAll"

    static func list(_ order: String) -> [MobileShortcut] {
        var seen = Set<MobileShortcut>()
        return order.split(separator: ",").compactMap { MobileShortcut(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
    }

    private var model: (LocalizedStringKey, String, [UInt16]) {
        switch self {
        case .undo: return ("撤销", "⌘ Z", [55, 6])
        case .copy: return ("复制", "⌘ C", [55, 8])
        case .paste: return ("粘贴", "⌘ V", [55, 9])
        case .selectAll: return ("全选", "⌘ A", [55, 0])
        case .redo: return ("重做", "⇧⌘ Z", [56, 55, 6])
        case .cut: return ("剪切", "⌘ X", [55, 7])
        case .escape: return ("退出", "Esc", [53])
        case .left: return ("向左", "←", [123])
        case .right: return ("向右", "→", [124])
        case .down: return ("向下", "↓", [125])
        case .up: return ("向上", "↑", [126])
        case .erase: return ("退格", "⌫", [51])
        }
    }

    var action: LocalizedStringKey { model.0 }
    var legend: String { model.1 }
    var keys: [UInt16] { model.2 }

    @MainActor func send(_ session: RemoteSession) {
        guard session.connected, session.controlling else { return }
        let chord = keys
        for code in chord { session.key(code: code, down: true) }
        for code in chord.reversed() { session.key(code: code, down: false) }
    }
}

struct CustomMobileShortcut: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let modifiers: [UInt16]
    let keyCode: UInt16

    static let storageKey = "remote.customShortcuts"
    static let maxCount = 12

    static let modifierOptions: [(code: UInt16, symbol: String, name: String)] = [
        (59, "⌃", "Control"),
        (58, "⌥", "Option"),
        (56, "⇧", "Shift"),
        (55, "⌘", "Command")
    ]

    static let keyOptions: [(code: UInt16, label: String)] = [
        (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
        (0, "A"), (1, "S"), (2, "D"), (3, "F"), (4, "H"), (5, "G"), (6, "Z"), (7, "X"),
        (8, "C"), (9, "V"), (11, "B"), (12, "Q"), (13, "W"), (14, "E"), (15, "R"),
        (16, "Y"), (17, "T"), (31, "O"), (32, "U"), (34, "I"), (35, "P"), (36, "Return"),
        (37, "L"), (38, "J"), (40, "K"), (45, "N"), (46, "M"), (48, "Tab"), (49, "Space"),
        (51, "⌫"), (53, "Esc"), (123, "←"), (124, "→"), (125, "↓"), (126, "↑")
    ]

    var keys: [UInt16] { modifiers + [keyCode] }

    var legend: String {
        let modText = modifiers.compactMap { code in
            Self.modifierOptions.first(where: { $0.code == code })?.symbol
        }.joined()
        let keyText = Self.keyOptions.first(where: { $0.code == keyCode })?.label ?? "?"
        return "\(modText) \(keyText)".trimmingCharacters(in: .whitespaces)
    }

    static func normalizedChord(modifiers: [UInt16], keyCode: UInt16) -> Set<UInt16> {
        Set(modifiers + [keyCode])
    }

    static func validate(title: String,
                         modifiers: [UInt16],
                         keyCode: UInt16,
                         existing: [CustomMobileShortcut]) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "请输入快捷键名称" }
        if existing.count >= maxCount { return "最多添加 \(maxCount) 个自定义快捷键" }
        let chord = normalizedChord(modifiers: modifiers, keyCode: keyCode)
        // Reject system-reserved combinations that should not be triggered blindly.
        let reserved: [Set<UInt16>] = [
            [55, 12],          // ⌘Q
            [55, 58, 53],      // ⌘⌥Esc
            [59, 55, 12],      // ⌃⌘Q
            [55, 48],          // ⌘Tab
            [55, 49]           // ⌘Space
        ]
        if reserved.contains(chord) {
            return "该组合为系统保留快捷键，不支持自定义添加"
        }
        if MobileShortcut.allCases.contains(where: { Set($0.keys) == chord }) {
            return "与内置快捷键冲突，请更换组合"
        }
        if existing.contains(where: { Set($0.keys) == chord }) {
            return "与已有自定义快捷键冲突"
        }
        return nil
    }

    static func load(defaults: UserDefaults = .standard) -> [CustomMobileShortcut] {
        guard let data = defaults.data(forKey: storageKey),
              let items = try? JSONDecoder().decode([CustomMobileShortcut].self, from: data) else {
            return []
        }
        return Array(items.prefix(maxCount))
    }

    static func save(_ items: [CustomMobileShortcut], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Array(items.prefix(maxCount))) {
            defaults.set(data, forKey: storageKey)
        }
    }

    @MainActor func send(_ session: RemoteSession) {
        guard session.connected, session.controlling else { return }
        let chord = keys
        for code in chord { session.key(code: code, down: true) }
        for code in chord.reversed() { session.key(code: code, down: false) }
    }
}

@MainActor
struct BoardPin: View {
    let item: RemoteBoardKey
    @Binding var pins: String

    static func contains(_ key: RemoteBoardKey, in value: String) -> Bool {
        value.split(separator: ",").contains(Substring(key.id))
    }

    static func toggle(_ item: RemoteBoardKey, pins: inout String) {
        var ids = pins.split(separator: ",").map(String.init)
        if ids.contains(item.id) { ids.removeAll { $0 == item.id } }
        else if ids.count < 49 { ids.append(item.id) }
        pins = ids.joined(separator: ",")
    }

    var body: some View {
        let pinned = Self.contains(item, in: pins)
        Button {
            Self.toggle(item, pins: &pins)
        } label: {
            Image(systemName: pinned ? "checkmark.circle.fill" : "plus.circle")
                .font(.title3).frame(width: 44, height: 44)
        }.buttonStyle(.borderless)
            .accessibilityLabel((pinned ? "取消固定" : "固定") + item.title)
    }
}

@MainActor
struct MobileShortcutEditor: View {
    @Binding var pins: String
    let boardKeys: [RemoteBoardKey]
    @Binding var order: String
    @Binding var customShortcuts: [CustomMobileShortcut]
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var newModifiers: Set<UInt16> = [55]
    @State private var newKeyCode: UInt16 = 40
    @State private var errorText: String?
    private var visible: [MobileShortcut] { MobileShortcut.list(order) }

    var body: some View {
        NavigationStack {
            List {
                Section("快捷键栏") {
                    ForEach(visible, id: \.self) { shortcut in
                        HStack {
                            Text(shortcut.action)
                            Spacer()
                            Text(verbatim: shortcut.legend).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        var items = visible
                        items.remove(atOffsets: offsets)
                        save(items)
                    }
                    .onMove { offsets, index in
                        var items = visible
                        items.move(fromOffsets: offsets, toOffset: index)
                        save(items)
                    }
                }
                Section("添加快捷键") {
                    ForEach(MobileShortcut.allCases.filter { !visible.contains($0) }, id: \.self) { shortcut in
                        Button { save(visible + [shortcut]) } label: {
                            Label(shortcut.action, systemImage: "plus.circle")
                        }.buttonStyle(.borderless)
                    }
                }
                if !customShortcuts.isEmpty {
                    Section("自定义快捷键") {
                        ForEach(customShortcuts) { item in
                            HStack {
                                Text(item.title)
                                Spacer()
                                Text(verbatim: item.legend).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            customShortcuts.remove(atOffsets: offsets)
                            CustomMobileShortcut.save(customShortcuts)
                        }
                    }
                }
                Section("新增自定义组合键") {
                    TextField("名称（如 查找）", text: $newTitle)
                        .onChange(of: newTitle) { _, _ in errorText = nil }
                    HStack(spacing: 8) {
                        ForEach(CustomMobileShortcut.modifierOptions, id: \.code) { option in
                            let selected = newModifiers.contains(option.code)
                            Button {
                                if selected { newModifiers.remove(option.code) }
                                else { newModifiers.insert(option.code) }
                                errorText = nil
                            } label: {
                                Text(option.symbol)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.name)
                        }
                    }
                    Picker("主键", selection: $newKeyCode) {
                        ForEach(CustomMobileShortcut.keyOptions, id: \.code) { option in
                            Text(option.label).tag(option.code)
                        }
                    }
                    .onChange(of: newKeyCode) { _, _ in errorText = nil }
                    if let errorText {
                        Text(errorText).font(.caption).foregroundStyle(.red)
                    }
                    Button("添加自定义快捷键") {
                        let orderedMods = CustomMobileShortcut.modifierOptions
                            .map(\.code)
                            .filter { newModifiers.contains($0) }
                        if let issue = CustomMobileShortcut.validate(title: newTitle,
                                                                     modifiers: orderedMods,
                                                                     keyCode: newKeyCode,
                                                                     existing: customShortcuts) {
                            errorText = issue
                            return
                        }
                        let item = CustomMobileShortcut(id: UUID().uuidString,
                                                        title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                                        modifiers: orderedMods,
                                                        keyCode: newKeyCode)
                        customShortcuts.append(item)
                        CustomMobileShortcut.save(customShortcuts)
                        newTitle = ""
                        errorText = nil
                    }
                }
                if !boardKeys.isEmpty {
                    Section("速启面板") {
                        ForEach(boardKeys) { key in
                            HStack {
                                Text(verbatim: key.title)
                                Spacer()
                                Text(verbatim: key.legend).foregroundStyle(.secondary)
                                BoardPin(item: key, pins: $pins)
                            }
                        }
                    }
                }
                Button("恢复默认") {
                    pins = ""
                    order = MobileShortcut.defaults
                    customShortcuts = []
                    CustomMobileShortcut.save([])
                }
            }
            .scrollIndicators(.never)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("编辑快捷键")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }

    private func save(_ items: [MobileShortcut]) { order = items.map(\.rawValue).joined(separator: ",") }
}

@MainActor
struct MobileKeyboard: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var attachments: MobileAttachments
    @State private var locking = false
    @State private var upper = false
    @State private var latched = Set<UInt16>()
    @State private var held = Set<UInt16>()
    @State private var used = Set<UInt16>()
    @Environment(\.scenePhase) private var phase
    private var chord: Set<UInt16> { latched.union(held) }
    private let rows: [[UInt16]] = [
        [53,122,120,99,118,96,97,98,100,101,109,103,111],
        [50,18,19,20,21,23,22,26,28,25,29,27,24,51],
        [48,12,13,14,15,17,16,32,34,31,35,33,30,42],
        [57,0,1,2,3,5,4,38,40,37,41,39,36],
        [56,6,7,8,9,11,45,46,43,47,44,56],
        [63,59,58,55,49,55,58,123,126,124]
    ]
    private let normal: [[String]] = [
        ["esc", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12"],
        ["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "⌫"],
        ["⇥", "q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "[", "]", "\\"],
        ["⇪", "a", "s", "d", "f", "g", "h", "j", "k", "l", ";", "'", "↵"],
        ["⇧", "z", "x", "c", "v", "b", "n", "m", ",", ".", "/", "⇧"],
        ["fn", "⌃", "⌥", "⌘", "空格", "⌘", "⌥", "←", "↑", "→"]
    ]
    private let shifted = [50:"~",18:"!",19:"@",20:"#",21:"$",23:"%",22:"^",26:"&",28:"*",25:"(",29:")",
                           27:"_",24:"+",33:"{",30:"}",42:"|",41:":",39:"\"",43:"<",47:">",44:"?"] as [UInt16:String]

    var body: some View {
        GeometryReader { proxy in
            let width = max(361, proxy.size.width)
            let height = max(31, min(48, (proxy.size.height - 72) / 6))
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    HStack {
                        Button {
                            locking.toggle()
                            latched.removeAll()
                        } label: {
                            Label("组合键", systemImage: locking ? "lock.fill" : "lock.open")
                                .font(.subheadline.weight(.medium)).padding(.horizontal, 10).frame(height: 40)
                                .background(locking ? Color.accentColor.opacity(0.18) : Color.clear, in: Capsule())
                        }.accessibilityAddTraits(locking ? .isSelected : [])
                        Text(verbatim: CustomMobileShortcut.modifierOptions.filter { chord.contains($0.code) }.map(\.symbol).joined())
                        Spacer()
                        AttachmentPicker(session: session, attachments: attachments)
                    }
                    StagedAttachment(session: session, attachments: attachments)
                    if !session.transferStatus.isEmpty {
                        Text(session.transferStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(rows.indices, id: \.self) { row in
                                keyRow(row, width: width, height: height)
                            }
                        }.frame(width: width)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityIdentifier("remote.macKeyboard")
        .onChange(of: phase) { _, phase in if phase != .active { cancelKeys() } }
        .onDisappear { cancelKeys() }
    }

    private func units(_ row: Int, _ index: Int) -> CGFloat {
        switch (row, index) {
        case (1,13): return 2
        case (2,0),(2,13): return 1.5
        case (3,0): return 1.75
        case (3,12): return 2.25
        case (4,0),(4,11): return 2.5
        case (5,3),(5,5): return 1.25
        case (5,4): return 5.5
        default: return 1
        }
    }

    private func keyRow(_ row: Int, width: CGFloat, height: CGFloat) -> some View {
        let count = rows[row].count
        let unit = (width - CGFloat(count - 1) * 3) / (row == 0 ? 13 : 15)
        return HStack(spacing: 3) {
            ForEach(rows[row].indices, id: \.self) { index in
                let code = rows[row][index]
                let label = normal[row][index]
                cap(code, label, row: row, right: index > 4)
                    .frame(width: unit * units(row,index), height: height)
            }
        }
    }

    @ViewBuilder private func cap(_ code: UInt16, _ base: String, row: Int, right: Bool) -> some View {
        if [55,56,58,59,63].contains(code) {
            modifier(base, code: code).accessibilityLabel((right ? "右" : "") + base)
        } else if code == 57 {
            Button { upper.toggle() } label: {
                Text("⇪").frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(upper ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }.accessibilityLabel("切换大小写").buttonStyle(.plain)
        } else if code == 126 {
            VStack(spacing: 2) {
                keyButton("↑", code: 126, letter: false, small: true)
                keyButton("↓", code: 125, letter: false, small: true)
            }
        } else {
            let letter = base.count == 1 && base.first?.isASCII == true && base.first?.isLetter == true
            let label = letter ? (upper != chord.contains(56) ? base.uppercased() : base) :
                (chord.contains(56) ? shifted[code] ?? base : base)
            keyButton(label, code: code, letter: letter, small: row == 0)
        }
    }

    private func keyButton(_ label: String, code: UInt16, letter: Bool, small: Bool) -> some View {
        Button { tap(code, letter: letter) } label: {
            Text(verbatim: label).font(.system(size: small ? 11 : 15, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
        .disabled(chord.contains(55) && ([12,48,49].contains(code) || code == 53 && chord.contains(58)))
    }

    private func modifier(_ label: String, code: UInt16) -> some View {
        MobileModifier(symbol: label, selected: chord.contains(code), press: {
            held.insert(code)
        }, lift: { completed in
            guard held.remove(code) != nil else { return }
            guard used.remove(code) == nil, completed else { return }
            if !latched.insert(code).inserted { latched.remove(code) }
        })
    }

    private func cancelKeys() {
        locking = false
        held.removeAll()
        latched.removeAll()
        used.removeAll()
        session.releaseAll()
    }

    private func tap(_ code: UInt16, letter: Bool = true) {
        guard session.connected, session.controlling, !(chord.contains(55) && code == 12)
        else { return }
        var modifiers = chord
        let fn = modifiers.remove(63) != nil
        let fnMap: [UInt16:UInt16] = [51:117,123:115,124:119,126:116,125:121]
        if upper && letter && !modifiers.contains(55) {
            if !modifiers.insert(56).inserted { modifiers.remove(56) }
        }
        let keys = modifiers.sorted() + [fn ? fnMap[code] ?? code : code]
        for value in keys { session.key(code: value, down: true) }
        for value in keys.reversed() { session.key(code: value, down: false) }
        used.formUnion(held)
        if !locking { latched.removeAll() }
    }
}

/// Touch-down tracks held modifiers locally. A tap latches one chord. Only a complete
/// allowed chord is transmitted, so cancellation cannot strand a remote modifier.
@MainActor
private struct MobileModifier: UIViewRepresentable {
    let symbol: String
    let selected: Bool
    let press: () -> Void
    let lift: (Bool) -> Void

    final class Button: UIButton {
        var press: (() -> Void)?
        var lift: ((Bool) -> Void)?
        @objc func down() { press?() }
        @objc func up() { lift?(true) }
        @objc func cancel() { lift?(false) }
        override func accessibilityActivate() -> Bool { down(); up(); return true }
    }

    func makeUIView(context: Context) -> Button {
        let button = Button(frame: .zero)
        button.addTarget(button, action: #selector(Button.down), for: .touchDown)
        button.addTarget(button, action: #selector(Button.up), for: .touchUpInside)
        button.addTarget(button, action: #selector(Button.cancel), for: [.touchUpOutside, .touchCancel])
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.layer.cornerRadius = 8
        return button
    }

    func updateUIView(_ button: Button, context: Context) {
        button.press = press
        button.lift = lift
        button.setTitle(symbol, for: .normal)
        button.setTitleColor(selected ? .systemBlue : .label, for: .normal)
        button.backgroundColor = selected ? UIColor.systemBlue.withAlphaComponent(0.16) : .tertiarySystemFill
        button.accessibilityTraits = selected ? [.button, .selected] : [.button]
    }
}
