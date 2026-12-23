import AppKit

/// Keys are Finder command categories, independent of the current display language.
enum FinderMenuSymbols {
    static func symbol(_ key: String) -> String {
        switch key {
        case "打开": "arrow.up.forward.square"
        case "打开方式": "macwindow.on.rectangle"
        case "在新标签页中打开": "plus.rectangle.on.rectangle"
        case "在新窗口中打开": "macwindow.badge.plus"
        case "新建文件夹": "folder.badge.plus"
        case "剪切": "scissors"
        case "粘贴", "精确粘贴", "粘贴项目", "精确粘贴项目": "doc.on.clipboard"
        case "显示简介", "显示检查器": "info.circle"
        case "名称": "textformat"
        case "种类": "square.stack"
        case "上次打开日期": "clock"
        case "添加日期": "calendar.badge.plus"
        case "修改日期": "calendar.badge.clock"
        case "创建日期": "calendar"
        case "大小": "ruler"
        case "无": "nosign"
        case "吸附到网格": "grid"
        case "列表视图": "list.bullet"
        case "分栏视图": "rectangle.split.3x1"
        case "画廊视图": "rectangle.stack"
        case "显示", "图标视图": "square.grid.2x2"
        case "使用群组", "分组方式": "rectangle.3.group"
        case "排序方式": "arrow.up.arrow.down"
        case "整理": "square.grid.3x3"
        case "整理方式": "list.bullet"
        case "查看显示选项": "slider.horizontal.3"
        case "从 iPhone 或 iPad 导入": "iphone.and.arrow.forward"
        case "移到废纸篓": "trash"
        case "推出": "eject"
        case "重新命名", "重命名": "pencil"
        case "压缩": "doc.zipper"
        case "制作副本", "精确复制": "plus.square.on.square"
        case "制作替身": "arrow.turn.up.right"
        case "快速查看": "eye"
        case "幻灯片放映": "play.rectangle"
        case "拷贝": "doc.on.doc"
        case "拷贝为路径名称": "link"
        case "标签": "tag"
        case "服务": "gearshape.2"
        case "共享": "square.and.arrow.up"
        case "快速操作": "bolt"
        case "现在下载": "icloud.and.arrow.down"
        case "移除下载项": "icloud.slash"
        case "保留下载": "checkmark.icloud"
        case "更多访达操作": "ellipsis.circle"
        case "第三方应用": "square.grid.2x2"
        case "访达原菜单…": "menubar.rectangle"
        default: "puzzlepiece.extension"
        }
    }

    static func image(_ key: String) -> NSImage? {
        NSImage(systemSymbolName: symbol(key), accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "square.dashed", accessibilityDescription: nil)
    }
}
