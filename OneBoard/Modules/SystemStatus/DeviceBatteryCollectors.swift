import Darwin
import Foundation
import IOKit.ps

// MARK: - Mac 本机电量

enum MacLocalBatteryCollector {
    static func collect(now: Date = Date()) -> [DeviceBatterySnapshot] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let capacity = desc[kIOPSCurrentCapacityKey as String] as? Int else {
                continue
            }
            let maxCapacity = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let level = maxCapacity > 0 ? Int((Double(capacity) / Double(maxCapacity) * 100).rounded()) : capacity
            let charging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let name = Host.current().localizedName ?? "Mac"
            return [
                DeviceBatterySnapshot(
                    id: "local-mac",
                    name: name,
                    kind: .mac,
                    level: level,
                    isCharging: charging,
                    source: .localMac,
                    updatedAt: now
                )
            ]
        }
        return []
    }
}

// MARK: - AirPods 与蓝牙外设电量

enum BluetoothBatteryCollector {
    static func collect(now: Date = Date()) -> [DeviceBatterySnapshot] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        if finished.wait(timeout: .now() + 12) == .timedOut {
            if process.isRunning { process.terminate() }
            return []
        }
        guard process.terminationStatus == 0 else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return parseBluetoothJSON(data, now: now)
    }

    static func parseBluetoothJSON(_ data: Data, now: Date = Date()) -> [DeviceBatterySnapshot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["SPBluetoothDataType"] as? [[String: Any]] else {
            return []
        }

        var results: [DeviceBatterySnapshot] = []
        var seenNames = Set<String>()

        for item in entries {
            for sectionKey in ["device_connected", "device_not_connected"] {
                guard let deviceList = item[sectionKey] as? [[String: Any]] else { continue }
                let isConnected = sectionKey == "device_connected"
                for deviceDict in deviceList {
                    for (rawName, rawValue) in deviceDict {
                        guard let info = rawValue as? [String: Any] else { continue }
                        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmedName.isEmpty else { continue }

                        let left = parsePercent(info["device_batteryLevelLeft"])
                        let right = parsePercent(info["device_batteryLevelRight"])
                        let caseLevel = parsePercent(info["device_batteryLevelCase"])
                        let mainLevel = parsePercent(info["device_batteryLevelMain"])
                            ?? parsePercent(info["device_batteryLevel"])

                        guard left != nil || right != nil || caseLevel != nil || mainLevel != nil else {
                            continue
                        }

                        // 若已从 connected 分组采集到该设备，不重复加入 not_connected 的缓存条。
                        let dedupKey = trimmedName.lowercased()
                        guard seenNames.insert(dedupKey).inserted else { continue }

                        let kind = DeviceBatteryKind.infer(
                            fromRawType: info["device_minorType"] as? String,
                            name: trimmedName
                        )
                        let budLevels = [left, right].compactMap { $0 }
                        let primaryLevel = budLevels.min() ?? caseLevel ?? mainLevel ?? 0
                        let breakdown: AirPodsBatteryBreakdown? = (left != nil || right != nil || caseLevel != nil)
                            ? AirPodsBatteryBreakdown(left: left, right: right, caseLevel: caseLevel)
                            : nil

                        results.append(DeviceBatterySnapshot(
                            id: "bt-\(dedupKey)",
                            name: trimmedName,
                            kind: kind,
                            level: primaryLevel,
                            isCharging: false,
                            source: isConnected ? .bluetooth : .bluetooth,
                            updatedAt: now,
                            airPods: breakdown
                        ))
                    }
                }
            }
        }
        return results
    }

    static func parsePercent(_ value: Any?) -> Int? {
        if let n = value as? NSNumber {
            return max(0, min(100, n.intValue))
        }
        if let s = value as? String {
            let digits = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
            if let parsed = Double(digits) {
                return max(0, min(100, Int(parsed.rounded())))
            }
        }
        return nil
    }
}

// MARK: - USB / 同 Wi-Fi 直连已配对 iPhone & iPad (MobileDevice.framework)

enum MobileDeviceBatteryCollector {
    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias DeviceIntFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias CopyValueFn = @convention(c) (UnsafeMutableRawPointer, CFString?, CFString) -> Unmanaged<CFTypeRef>?

    private struct Symbols {
        let createList: CreateListFn
        let connect: DeviceIntFn
        let isPaired: DeviceIntFn
        let validatePairing: DeviceIntFn
        let startSession: DeviceIntFn
        let stopSession: DeviceIntFn
        let disconnect: DeviceIntFn
        let copyValue: CopyValueFn
        let getInterfaceType: DeviceIntFn
    }

    private static let loadedSymbols: Symbols? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_LAZY) else {
            return nil
        }
        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }
        guard let createList = sym("AMDCreateDeviceList", as: CreateListFn.self),
              let connect = sym("AMDeviceConnect", as: DeviceIntFn.self),
              let isPaired = sym("AMDeviceIsPaired", as: DeviceIntFn.self),
              let validatePairing = sym("AMDeviceValidatePairing", as: DeviceIntFn.self),
              let startSession = sym("AMDeviceStartSession", as: DeviceIntFn.self),
              let stopSession = sym("AMDeviceStopSession", as: DeviceIntFn.self),
              let disconnect = sym("AMDeviceDisconnect", as: DeviceIntFn.self),
              let copyValue = sym("AMDeviceCopyValue", as: CopyValueFn.self),
              let getInterfaceType = sym("AMDeviceGetInterfaceType", as: DeviceIntFn.self) else {
            return nil
        }
        return Symbols(
            createList: createList,
            connect: connect,
            isPaired: isPaired,
            validatePairing: validatePairing,
            startSession: startSession,
            stopSession: stopSession,
            disconnect: disconnect,
            copyValue: copyValue,
            getInterfaceType: getInterfaceType
        )
    }()

    static func collect(now: Date = Date()) -> [DeviceBatterySnapshot] {
        guard let syms = loadedSymbols,
              let listUnmanaged = syms.createList() else {
            return []
        }
        let array = listUnmanaged.takeRetainedValue()
        let count = CFArrayGetCount(array)
        var snapshots: [DeviceBatterySnapshot] = []

        for index in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(array, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: rawPtr)

            guard syms.connect(device) == 0 else { continue }
            defer { _ = syms.disconnect(device) }

            guard syms.isPaired(device) == 1 else {
                continue
            }
            _ = syms.validatePairing(device)
            guard syms.startSession(device) == 0 else {
                continue
            }
            defer { _ = syms.stopSession(device) }

            let deviceName = (syms.copyValue(device, nil, "DeviceName" as CFString)?.takeRetainedValue() as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "iOS Device"
            let deviceClass = syms.copyValue(device, nil, "DeviceClass" as CFString)?.takeRetainedValue() as? String
            let batteryDomain = "com.apple.mobile.battery" as CFString

            guard let capacityRef = syms.copyValue(device, batteryDomain, "BatteryCurrentCapacity" as CFString)?.takeRetainedValue(),
                  let capacity = (capacityRef as? NSNumber)?.intValue else {
                continue
            }
            let chargingRef = syms.copyValue(device, batteryDomain, "BatteryIsCharging" as CFString)?.takeRetainedValue()
            let isCharging = (chargingRef as? NSNumber)?.boolValue ?? false

            let interfaceType = syms.getInterfaceType(device)
            let source: DeviceBatterySource = interfaceType == 2 ? .wifi : .usb
            let kind = DeviceBatteryKind.infer(fromRawType: deviceClass, name: deviceName)

            snapshots.append(DeviceBatterySnapshot(
                id: "mobile-\(deviceName.lowercased())",
                name: deviceName,
                kind: kind,
                level: capacity,
                isCharging: isCharging,
                source: source,
                updatedAt: now
            ))
        }
        return snapshots
    }
}

// MARK: - iCloud Drive devices/*.json (快捷指令与跨 Mac 同步)

enum ICloudDeviceBatteryCollector {
    static func devicesDirectory(from backupRoot: URL) -> URL {
        backupRoot.appendingPathComponent("devices", isDirectory: true)
    }

    static func encodeSnapshot(_ snapshot: DeviceBatterySnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    /// 兼容 OneBoard 完整结构以及 iOS 快捷指令写入的简化 JSON（如 {"name":"iPhone","kind":"iphone","level":"85%","isCharging":true}）。
    static func parseSnapshot(from data: Data, fileName: String, fallbackDate: Date = Date()) -> DeviceBatterySnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let direct = try? decoder.decode(DeviceBatterySnapshot.self, from: data),
           !direct.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return direct
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rawName = (obj["name"] as? String)
            ?? (obj["device"] as? String)
            ?? (obj["deviceName"] as? String)
            ?? fileName.replacingOccurrences(of: ".json", with: "", options: .caseInsensitive)
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let rawLevel = obj["level"] ?? obj["battery"] ?? obj["batteryLevel"]
        guard let level = BluetoothBatteryCollector.parsePercent(rawLevel) else { return nil }

        let rawCharging = obj["isCharging"] ?? obj["charging"]
        let isCharging = parseBool(rawCharging) ?? false

        let rawKind = (obj["kind"] as? String) ?? (obj["type"] as? String)
        let kind = DeviceBatteryKind.infer(fromRawType: rawKind, name: name)

        let updatedAt: Date
        if let dateStr = obj["updatedAt"] as? String ?? obj["timestamp"] as? String,
           let parsed = parseISO8601(dateStr) {
            updatedAt = parsed
        } else {
            updatedAt = fallbackDate
        }

        let rawID = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = (rawID?.isEmpty == false ? rawID! : "icloud-\(name.lowercased())")

        return DeviceBatterySnapshot(
            id: identifier,
            name: name,
            kind: kind,
            level: level,
            isCharging: isCharging,
            source: .iCloud,
            updatedAt: updatedAt
        )
    }

    private struct PublishedMacState {
        let level: Int
        let isCharging: Bool
        let publishedAt: Date
    }

    private static let publishLock = NSLock()
    private static var lastPublishedStates: [String: PublishedMacState] = [:]

    static func resetPublishThrottleCacheForTesting() {
        publishLock.lock()
        lastPublishedStates.removeAll()
        publishLock.unlock()
    }

    static func publishLocalMac(
        _ snapshot: DeviceBatterySnapshot,
        to backupRoot: URL,
        minHeartbeatInterval: TimeInterval = 600,
        fileManager: FileManager = .default
    ) {
        let dir = devicesDirectory(from: backupRoot)
        let safeFile = safeDeviceFileName(snapshot.name) + ".json"
        let url = dir.appendingPathComponent(safeFile)
        let cacheKey = url.standardizedFileURL.path

        let shouldSkip: Bool = publishLock.withLock {
            guard let previous = lastPublishedStates[cacheKey],
                  previous.level == snapshot.level,
                  previous.isCharging == snapshot.isCharging else {
                return false
            }
            let elapsed = snapshot.updatedAt.timeIntervalSince(previous.publishedAt)
            return elapsed >= 0 && elapsed < minHeartbeatInterval
        }
        if shouldSkip { return }

        let payloadSnapshot = DeviceBatterySnapshot(
            id: snapshot.id,
            name: snapshot.name,
            kind: snapshot.kind,
            level: snapshot.level,
            isCharging: snapshot.isCharging,
            source: .iCloud,
            updatedAt: snapshot.updatedAt
        )
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try encodeSnapshot(payloadSnapshot)
            try data.write(to: url, options: .atomic)
            publishLock.withLock {
                lastPublishedStates[cacheKey] = PublishedMacState(
                    level: snapshot.level,
                    isCharging: snapshot.isCharging,
                    publishedAt: snapshot.updatedAt
                )
            }
        } catch {
            AppLogger.systemStatus.error("[ICloudDeviceBatteryCollector] 上传本机电量快照失败: \(error)")
        }
    }

    static func loadRemoteDevices(
        from backupRoot: URL,
        localMacName: String?,
        fileManager: FileManager = .default
    ) -> [DeviceBatterySnapshot] {
        let dir = devicesDirectory(from: backupRoot)
        guard fileManager.fileExists(atPath: dir.path),
              let files = try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let localKey = localMacName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var results: [DeviceBatterySnapshot] = []

        for file in files where file.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: file) else { continue }
            let modDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if var snapshot = parseSnapshot(from: data, fileName: file.lastPathComponent, fallbackDate: modDate) {
                if let localKey,
                   snapshot.kind == .mac,
                   snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == localKey {
                    continue
                }
                snapshot = DeviceBatterySnapshot(
                    id: snapshot.id,
                    name: snapshot.name,
                    kind: snapshot.kind,
                    level: snapshot.level,
                    isCharging: snapshot.isCharging,
                    source: .iCloud,
                    updatedAt: snapshot.updatedAt,
                    airPods: snapshot.airPods
                )
                results.append(snapshot)
            }
        }
        return results
    }

    static func safeDeviceFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let parts = name.components(separatedBy: invalid).filter { !$0.isEmpty }
        let joined = parts.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "mac" : joined
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes", "是", "充电中": return true
            case "false", "0", "no", "否": return false
            default: return nil
            }
        }
        return nil
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }
}
