import Foundation
import os

/// 统一应用日志入口，按功能模块划分 os.Logger category，便于在 Console.app 与 log stream 中过滤排查。
public enum AppLogger {
    private static let subsystem = "com.oneboard.mac"

    public static let app = Logger(subsystem: subsystem, category: "App")
    public static let database = Logger(subsystem: subsystem, category: "Database")
    public static let clipboard = Logger(subsystem: subsystem, category: "Clipboard")
    public static let fileStaging = Logger(subsystem: subsystem, category: "FileStaging")
    public static let menuBar = Logger(subsystem: subsystem, category: "MenuBar")
    public static let launcher = Logger(subsystem: subsystem, category: "Launcher")
    public static let aiModels = Logger(subsystem: subsystem, category: "AIModels")
    public static let accounts = Logger(subsystem: subsystem, category: "Accounts")
    public static let networkCapture = Logger(subsystem: subsystem, category: "NetworkCapture")
    public static let updates = Logger(subsystem: subsystem, category: "Updates")
    public static let screenshot = Logger(subsystem: subsystem, category: "Screenshot")
    public static let screenRecording = Logger(subsystem: subsystem, category: "ScreenRecording")
    public static let todo = Logger(subsystem: subsystem, category: "Todo")
    public static let systemStatus = Logger(subsystem: subsystem, category: "SystemStatus")
    public static let appUninstaller = Logger(subsystem: subsystem, category: "AppUninstaller")
    public static let shared = Logger(subsystem: subsystem, category: "Shared")
}
