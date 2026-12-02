import Foundation
import os

/// 统一应用日志入口，按功能模块划分 os.Logger category，便于在 Console.app 与 log stream 中过滤排查。
enum AppLogger {
    private static let subsystem = "com.oneboard.mac"

    static let app = Logger(subsystem: subsystem, category: "App")
    static let database = Logger(subsystem: subsystem, category: "Database")
    static let clipboard = Logger(subsystem: subsystem, category: "Clipboard")
    static let fileStaging = Logger(subsystem: subsystem, category: "FileStaging")
    static let menuBar = Logger(subsystem: subsystem, category: "MenuBar")
    static let launcher = Logger(subsystem: subsystem, category: "Launcher")
    static let aiModels = Logger(subsystem: subsystem, category: "AIModels")
    static let accounts = Logger(subsystem: subsystem, category: "Accounts")
    static let networkCapture = Logger(subsystem: subsystem, category: "NetworkCapture")
    static let updates = Logger(subsystem: subsystem, category: "Updates")
    static let screenshot = Logger(subsystem: subsystem, category: "Screenshot")
    static let screenRecording = Logger(subsystem: subsystem, category: "ScreenRecording")
    static let todo = Logger(subsystem: subsystem, category: "Todo")
    static let systemStatus = Logger(subsystem: subsystem, category: "SystemStatus")
    static let shared = Logger(subsystem: subsystem, category: "Shared")
}
