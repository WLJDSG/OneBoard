// Built only in the isolated T11 driver. The shared entry point verifies the signed app path and PID.
import AppKit
import Foundation
import ScreenCaptureKit

private func require(_ condition: @autoclosure () -> Bool, _ field: String) {
    guard condition() else { fail(field) }
}

private func eventually(_ field: String, seconds: TimeInterval = 4, check: () -> Bool) {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        if check() { return }
        nap(0.07)
    } while ProcessInfo.processInfo.systemUptime < deadline
    fail(field)
}

private func settingsWindow() -> AX {
    guard let w = windows().first(where: { str($0, "AXIdentifier") == "SettingsWindow" }),
          pid(w) == pidApp else { fail("settings window") }
    return w
}

private func uniquePanel(_ title: String) -> AX? {
    let found = windows().filter { role($0) == "AXWindow" && str($0, "AXTitle") == title }
    require(found.count <= 1, "duplicate window " + title)
    return found.count == 1 ? found.first : nil
}

private func focusedWindowIs(_ w: AX) -> Bool {
    guard let focused = child(ui, "AXFocusedWindow") else { return false }
    return CFEqual(focused, w)
}

private func button(_ name: String, in w: AX) -> AX? {
    nodes(w, 22).first { element in
        role(element) == "AXButton" && matches(element, name) && pid(element) == pidApp
    }
}

private func pressButton(_ name: String, in w: AX) {
    guard let e = button(name, in: w), action(e) else { fail("press " + name) }
}

private func localClick(_ name: String, in w: AX) {
    // SwiftUI publishes accessibility elements before panel animations settle.
    // Only post a single click after two consecutive hits on the same control.
    var previous: CGRect?
    eventually("click target " + name, seconds: 2) {
        guard current.isActive, pid(w) == pidApp, let e = button(name, in: w),
              let target = hit(center(e)), pid(target) == pidApp,
              lineage(target).contains(where: { CFEqual(e, $0) }) else {
            previous = nil
            return false
        }
        let rect = frame(e)
        defer { previous = rect }
        return !rect.isEmpty && rect == previous
    }
    guard let e = button(name, in: w), frame(e) == previous,
          let target = hit(center(e)), pid(target) == pidApp,
          lineage(target).contains(where: { CFEqual(e, $0) }) else { fail("moved target " + name) }
    click(center(e))
}

private func move(_ point: CGPoint) {
    guard let element = hit(point), pid(element) == pidApp, current.isActive,
          let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                              mouseCursorPosition: point, mouseButton: .left)
    else { fail("pointer outside fixture") }
    event.post(tap: .cghidEventTap)
}

private func away() {
    let frame = frame(settingsWindow())
    move(CGPoint(x: frame.minX + 91, y: frame.minY + 127))
}

private func icon(_ identifier: String) -> AX {
    guard let menu = child(ui, "AXExtrasMenuBar"),
          let item = list(menu).first(where: { str($0, "AXIdentifier") == "OneBoard." + identifier }),
          pid(item) == pidApp else { fail("missing icon " + identifier) }
    return item
}

private func openCard(_ label: String) {
    require(action(icon("Main")), "press status item")
    var target: AX?
    eventually("menu card " + label) {
        target = windows().first(where: { button(label, in: $0) != nil })
        return target != nil
    }
    guard let target else { fail("card") }
    nap(0.2)
    localClick(label, in: target)
}

private func typeText(_ text: String, into field: AX) {
    guard let focused = child(ui, "AXFocusedUIElement"), CFEqual(field, focused), pid(field) == pidApp,
          current.isActive, let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { fail("text focus") }
    cmdkey(0, .maskCommand)
    cmdkey(51)
    guard !text.isEmpty else { return }
    let units = [UniChar](text.utf16)
    down.flags = []
    down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    down.postToPid(pidApp)
    up.postToPid(pidApp)
}

private func settings() {
    let w = settingsWindow()
    require(focusedWindowIs(w) && size(w).width >= 900, "settings focus")
    func item(_ name: String) -> AX {
        guard let row = button(name, in: w) else { fail("missing page " + name) }
        return row
    }
    let point = CGPoint(x: pos(w).x + 118, y: pos(w).y + 354)
    func scroll(_ amount: Int32) {
        move(point)
        nap(0.1)
        for _ in 0..<3 {
            guard let el = hit(point), pid(el) == pidApp, current.isActive,
                  let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: amount,
                                      wheel2: 0, wheel3: 0) else { fail("sidebar scroll") }
            event.location = point
            event.post(tap: .cghidEventTap)
            nap(0.16)
        }
        nap(0.3)
    }
    scroll(180)
    let original = pos(item("日历与待办")).y
    scroll(-180)
    eventually("sidebar did not scroll") { pos(item("日历与待办")).y < original - 15 }
    scroll(180)
    eventually("sidebar did not return") { abs(pos(item("日历与待办")).y - original) < 2 }
    guard let field = nodes(w, 16).first(where: { matches($0, "settings.sidebar.search") }),
          role(field) == "AXTextField" else { fail("search") }
    require(AXUIElementSetAttributeValue(field, "AXFocused" as CFString, kCFBooleanTrue) == .success, "search focus")
    nap(0.25)
    typeText("日历", into: field)
    eventually("keyword filtering") {
        str(field, "AXValue") == "日历" && button("日历与待办", in: w) != nil && button("通用", in: w) == nil
    }
    typeText("", into: field)
    eventually("clear search") { button("通用", in: w) != nil }
    print("PASS sidebar scroll return, keyboard filter and clear")
    let probes = [
        ("剪贴板", "剪贴板历史"),
        ("截图与录屏", "保留时长"), ("翻译与识图", "翻译源语言"), ("日历与待办", "同步系统提醒事项"),
        ("文件与访达", "自定义访达右键菜单"), ("启动与交互", "启用快捷搜索"), ("Mac 状态", "菜单栏监控"),
        ("网络与连接", "当前网络"), ("远程桌面", "连接另一台"), ("应用管理", "应用卸载残留清理"), ("AI 中心", "ChatGPT 官方账号"),
        ("本地知识库", "索引"), ("屏幕记忆", "摘要保留"), ("通用", "界面语言"),
        ("菜单栏", "恢复默认布局"), ("快捷键", "触发修饰键"), ("授权", "AI 工具访问"),
        ("数据与备份", "本机数据"), ("外观与主题", "跟随系统"), ("插件市场", "已安装 19 个 · 已启用 19 个")
    ]
    let contentStart = pos(w).x + 218
    func verify(_ name: String, _ indicator: String) {
        eventually("settings content " + name + " " + indicator, seconds: 7) {
            let content = nodes(w, 23).filter { pos($0).x > contentStart }
            return content.contains { role($0) == "AXStaticText" && matches($0, name) }
                && content.contains { label($0).contains(indicator) && !matches($0, name) }
        }
    }
    for (name, indicator) in probes {
        let entry = item(name)
        require(action(entry), "choose " + name)
        verify(name, indicator)
        if name == "AI 中心" {
            localClick("供应商", in: w)
            verify(name, "账号与供应商")
            require(button("新增供应商", in: w) != nil, "supplier controls")
        } else if name == "文件与访达" {
            for (tab, result) in [("文件夹", "访达扩展  /  文件夹"), ("压缩包", "解压到同名文件夹"),
                                  ("空白处", "访达扩展  /  空白处"), ("文件工具", "启用局域网扫码互传")] {
                localClick(tab, in: w)
                verify(name, result)
            }
        } else if name == "网络与连接" {
            require(button("新增网关", in: w) != nil, "gateway controls")
        }
        print("PASS settings " + name)
    }
    require(windows().filter { str($0, "AXIdentifier") == "SettingsWindow" }.count == 1, "duplicate window")
}

// Capture just this synthetic settings window in memory. No desktop frames, files or permission prompts.
private func brightness(_ w: AX) -> Int {
    require(CGPreflightScreenCaptureAccess() && focusedWindowIs(w), "window sampling unavailable")
    let process = pidApp
    let rect = frame(w)
    let expectedTitle = title(w)
    var result: Int?
    SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, _ in
        guard let window = content?.windows.first(where: {
            $0.owningApplication?.processID == process && $0.title == expectedTitle && $0.frame == rect
        }) else { return }
        let config = SCStreamConfiguration()
        config.width = 128
        config.height = 92
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in
            guard let image,
                  let gray = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = gray.data else { return }
            gray.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 48))
            let values = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 64 * 48)
            let average = values.reduce(0) { $0 + Int($1) } / values.count
            DispatchQueue.main.async { result = average }
        }
    }
    let limit = ProcessInfo.processInfo.systemUptime + 7
    while result == nil && ProcessInfo.processInfo.systemUptime < limit {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    }
    guard let result else { fail("could not sample the isolated window") }
    return result
}

private func appearance() {
    let w = settingsWindow()
    pressButton("外观与主题", in: w)
    eventually("appearance controls") { button("跟随系统", in: w) != nil }
    func select(_ name: String) {
        localClick(name, in: w)
        eventually("appearance " + name) {
            ["浅色", "深色", "跟随系统"].allSatisfy { key in
                guard let choice = button(key, in: w) else { return false }
                return flag(choice, "AXSelected") == (key == name)
            }
        }
        nap(0.45)
    }
    select("浅色")
    let light = brightness(w)
    select("深色")
    let dark = brightness(w)
    select("跟随系统")
    require(light > dark + 65, "unchanged rendered appearance")
    print("PASS window luminance light", light, "dark", dark, "and restore system selection")
}

private func hover() {
    let w = settingsWindow()
    for (name, title, width, height) in [("Calendar", "日程", 960.0, 590.0), ("MacStatus", "Mac 状态", 400.0, 660.0)] {
        away()
        nap(0.6)
        require(uniquePanel(title) == nil, "already open")
        var target = icon(name)
        move(center(target))
        nap(0.32)
        require(uniquePanel(title) == nil, "transient hover opened")
        away()
        nap(0.52)
        require(uniquePanel(title) == nil, "abandoned hover opened")
        // Status items can move while the cold host finishes loading other plugins.
        target = icon(name)
        let settled = frame(target)
        nap(0.18)
        target = icon(name)
        require(frame(target) == settled, "unstable status item")
        let start = ProcessInfo.processInfo.systemUptime
        let origin = frame(target)
        let point = center(target)
        move(point)
        var visited = false
        while uniquePanel(title) == nil && ProcessInfo.processInfo.systemUptime - start < 4 {
            if let el = hit(point), pid(el) == pidApp, lineage(el).contains(where: { CFEqual(target, $0) }) {
                visited = true
            }
            nap(0.065)
        }
        guard uniquePanel(title) != nil else {
            let fresh = icon(name)
            let under = hit(point)
            print("TIME hover target", name, "visited", visited, "active", current.isActive,
                  "same", CFEqual(target, fresh), "moved", origin != frame(fresh),
                  "owner", under.map { pid($0) == pidApp } ?? false, "focus", focusedWindowIs(w))
            fail("hover " + name)
        }
        let delay = ProcessInfo.processInfo.systemUptime - start
        guard let panel = uniquePanel(title) else { fail("panel") }
        require(delay >= 0.66 && focusedWindowIs(w), "hover delay or focus")
        require(size(panel) == CGSize(width: width, height: height), "panel size")
        print("TIME hover \(name) \(Int(delay * 1000)) ms")
        require(action(target), "toggle close")
        nap(1.0)
        require(uniquePanel(title) == nil, "hover reopened without exit")
        away()
        nap(0.2)
        move(center(target))
        require(action(target), "toggle open")
        eventually("click focus " + name) {
            guard let card = uniquePanel(title) else { return false }
            return focusedWindowIs(card)
        }
        away()
        nap(0.16)
        require(uniquePanel(title) != nil, "premature dismissal")
        eventually("not dismissed " + name) { uniquePanel(title) == nil }
        print("PASS click, focus, dismiss, suppress reopen " + name)
    }
}


private func schedule() {
    let w = settingsWindow()
    openCard("待办列表、快速查看")
    eventually("schedule focus from main menu") {
        guard let card = uniquePanel("日程") else { return false }
        return focusedWindowIs(card) && button("添加日程", in: card) != nil
    }
    guard let card = uniquePanel("日程") else { fail("schedule") }
    let frame = frame(card)
    let displays = NSScreen.screens
    let desktopHeight = displays.first?.frame.maxY ?? 0
    let window = CGRect(x: frame.minX, y: desktopHeight - frame.maxY, width: frame.width, height: frame.height)
    require(displays.contains { $0.frame.contains(window) }, "schedule clipped")
    localClick("置顶", in: card)
    eventually("pin") { button("取消置顶", in: card) != nil }
    away()
    nap(0.75)
    require(uniquePanel("日程") != nil, "lost pin")
    localClick("取消置顶", in: card)
    away()
    eventually("unpin and leave") { uniquePanel("日程") == nil }
    require(focusedWindowIs(w), "schedule restore focus")
    openCard("待办列表、快速查看")
    eventually("reopen schedule") { uniquePanel("日程") != nil }
    guard let reopened = uniquePanel("日程") else { fail("reopened") }
    nap(0.3)
    localClick("添加日程", in: reopened)
    eventually("schedule input") {
        guard let field = child(ui, "AXFocusedUIElement") else { return false }
        return role(field) == "AXTextField" && matches(field, "名称")
    }
    away()
    nap(0.8)
    guard let sheet = child(ui, "AXFocusedWindow"), role(sheet) == "AXSheet" else { fail("editing lost") }
    cmdkey(53)
    eventually("dismiss after edit") { uniquePanel("日程") == nil && focusedWindowIs(w) }
    print("PASS menu schedule, bounds, pin, editing, cancel and restore")
}

private func closeWindow(_ window: AX, title: String) {
    require(focusedWindowIs(window), "wrong front window")
    cmdkey(13, .maskCommand)
    eventually("close " + title) { uniquePanel(title) == nil && focusedWindowIs(settingsWindow()) }
}

private func tools() {
    let title = "OneBoard 工具箱"
    let labelText = "工具箱、文本与加密"
    openCard(labelText)
    eventually("toolbox focus") {
        guard let window = uniquePanel(title), let input = child(ui, "AXFocusedUIElement") else { return false }
        return focusedWindowIs(window) && role(input) == "AXTextArea"
    }
    guard let window = uniquePanel(title), let input = child(ui, "AXFocusedUIElement") else { fail("json") }
    let fixture = #"{"sample":[1,2],"text":"中"}"#
    typeText(fixture, into: input)
    eventually("json input") { str(input, "AXValue") == fixture }
    localClick("格式化", in: window)
    eventually("format and tree output") {
        let items = nodes(window, 18).filter { role($0) == "AXStaticText" }.map { label($0) }
        return items.contains("7 行") && items.contains { $0.contains(#""text": "中""#) }
            && items.contains { $0.contains(#""sample": ["#) }
    }
    openCard(labelText)
    eventually("tool window reuse") {
        guard let same = uniquePanel(title) else { return false }
        return CFEqual(window, same) && focusedWindowIs(same) && str(input, "AXValue") == fixture
    }
    closeWindow(window, title: title)
    print("PASS JSON typed in original window, seven lines, reuse, command W")
}

private func fileDrop() {
    openCard("文件处理、压缩与转换")
    eventually("file processing focus") {
        guard let panel = uniquePanel("文件处理") else { return false }
        return focusedWindowIs(panel) && button("添加文件…", in: panel) != nil
    }
    guard let panel = uniquePanel("文件处理") else { fail("missing file window") }
    let file = expected.deletingLastPathComponent().appendingPathComponent("tmp/临时样本.txt")
    func entries() -> [String] { nodes(panel, 20).map { label($0) } }
    require(!entries().contains(where: { $0.contains(file.lastPathComponent) }), "stale input")
    dragFixture(onto: panel, file: file)
    eventually("dropped file name") { entries().contains { $0.contains(file.lastPathComponent) } }
    eventually("one selected file") { entries().contains { $0.contains("1/1") } }
    localClick("清空列表", in: panel)
    eventually("clear disposable selection") { !entries().contains { $0.contains(file.lastPathComponent) } }
    localClick("收起", in: panel)
    eventually("closed processing") { uniquePanel("文件处理") == nil }
    print("PASS native drag, one selected file, clear and close")
}

private func workspaces() {
    for (row, title) in [("文件处理、压缩与转换", "文件处理"),
                         ("网络抓包、工作台", "网络抓包"), ("应用管理、卸载与清理", "应用管理")] {
        openCard(row)
        eventually("open " + title, seconds: 7) {
            guard let panel = uniquePanel(title) else { return false }
            return focusedWindowIs(panel) && nodes(panel, 16).contains { role($0) == "AXButton" }
        }
        guard let window = uniquePanel(title) else { fail("front " + title) }
        closeWindow(window, title: title)
        print("PASS menu " + title + " focus and close")
    }
}

private func menuItem(_ text: String, more: Bool = false) {
    require(action(icon("Main")), "open main")
    func find(_ name: String) -> AX? {
        for w in windows() where pid(w) == pidApp && !CFEqual(w, settingsWindow()) {
            if let e = nodes(w, 18).first(where: { pid($0) == pidApp && (matches($0, name) ||
                  str($0, "AXDescription").hasPrefix(name + "、") || str($0, "AXTitle").hasPrefix(name + "、")) }) { return e }
        }
        return nil
    }
    if more {
        eventually("more tools menu") { find("更多工具") != nil }
        guard let e = find("更多工具") else { fail("missing more tools") }
        move(center(e))
    }
    eventually("find " + text) { find(text) != nil }
    nap(0.35)
    guard let item = find(text), let under = hit(center(item)), pid(under) == pidApp,
          let w = child(item, "AXWindow"), let target = child(under, "AXWindow"), CFEqual(w, target),
          lineage(under).contains(where: { CFEqual(item, $0) })
          else { fail("wrong menu target " + text) }
    click(center(item))
}
private func entryChecks() {
    let original = settingsWindow()
    menuItem("网关切换")
    func gateway() -> AX? {
        windows().first { w in pid(w) == pidApp && !CFEqual(w, original) &&
            button("关闭", in: w) != nil && nodes(w, 15).contains { matches($0, "网关切换") } }
    }
    eventually("gateway panel") { gateway() != nil }
    guard let panel = gateway() else { fail("gateway disappeared") }
    localClick("关闭", in: panel)
    eventually("gateway close") { gateway() == nil }
    print("PASS gateway panel open and close without selecting a route")
    menuItem("快捷搜索")
    func palette() -> AX? {
        windows().first { w in pid(w) == pidApp && size(w) == CGSize(width: 640, height: 420) }
    }
    eventually("launcher keyboard focus") {
        guard let field = child(ui, "AXFocusedUIElement"), let window = palette() else { return false }
        return focusedWindowIs(window) && role(field) == "AXTextField" && pid(field) == pidApp
    }
    nap(0.55)
    guard current.isActive, let field = child(ui, "AXFocusedUIElement"), let parent = child(field, "AXWindow"),
          let searchWindow = palette(), CFEqual(parent, searchWindow), pid(field) == pidApp, role(field) == "AXTextField"
        else { fail("launcher input") }
    typeText("OBFixture837246", into: field)
    eventually("launcher typed") { str(field, "AXValue") == "OBFixture837246" }
    guard let currentField = child(ui, "AXFocusedUIElement"), pid(currentField) == pidApp, role(currentField) == "AXTextField", str(currentField, "AXValue") == "OBFixture837246" else { fail("launcher refocus") }
    typeText("", into: currentField)
    eventually("launcher clear") { str(currentField, "AXValue").isEmpty }
    cmdkey(53)
    eventually("launcher escape") { palette() == nil && focusedWindowIs(original) }
    print("PASS launcher open, type, clear, escape and focus restore")
}

private func shelfCheck() {
    menuItem("文件暂存", more: true)
    func shelf() -> AX? { windows().first { pid($0) == pidApp && size($0) == CGSize(width: 640, height: 228) } }
    eventually("staging shelf") { shelf() != nil }
    guard let panel = shelf() else { fail("shelf unavailable") }
    move(center(panel))
    nap(0.45)
    require(shelf() != nil, "shelf dismissed")
    let file = expected.deletingLastPathComponent().appendingPathComponent("tmp/临时样本.txt")
    func hasSample() -> Bool { nodes(panel, 18).contains { label($0).contains(file.lastPathComponent) } }
    require(!hasSample(), "stale staging sample")
    dragFixture(onto: panel, file: file, staging: true)
    eventually("shelf accepted file") { hasSample() }
    print("PASS native file staging drag and file name")
}

func runInteraction(_ group: String) {
    eventually("settings active") { current.isActive && focusedWindowIs(settingsWindow()) }
    switch group {
    case "settings": settings()
    case "appearance": appearance()
    case "hover": hover()
    case "schedule": schedule()
    case "tools": tools()
    case "workspaces": workspaces()
    case "drag": fileDrop()
    case "entries": entryChecks()
    case "shelf": shelfCheck()
    default: fail("unknown group")
    }
    print("PASS " + group + " complete")
}

