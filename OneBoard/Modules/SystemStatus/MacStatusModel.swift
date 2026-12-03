import AppKit
import IOKit.ps
import Darwin
import SystemConfiguration

struct AppNetworkUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let appURL: URL?
    let received: UInt64
    let sent: UInt64
    let downloadRate: Double
    let uploadRate: Double
    let isSystemService: Bool

    var total: UInt64 { received + sent }
    var totalRate: Double { downloadRate + uploadRate }

    init(
        id: String,
        name: String,
        appURL: URL? = nil,
        received: UInt64,
        sent: UInt64,
        downloadRate: Double = 0,
        uploadRate: Double = 0,
        isSystemService: Bool = false
    ) {
        self.id = id
        self.name = name
        self.appURL = appURL
        self.received = received
        self.sent = sent
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.isSystemService = isSystemService
    }
}

struct ResolvedNetworkApp: Sendable, Equatable {
    let id: String
    let name: String
    let appURL: URL?
    let isSystemService: Bool
}

/// 可用容量包含系统预计可回收的空间；无可靠估算时保留真实空闲口径。
struct DiskCapacity {
    let total: Int64
    let bytes: Int64
    let includesReclaimable: Bool
    var label: String { includesReclaimable ? "可用" : "空闲" }

    init(total: Int64, free: Int64, important: Int64?) {
        self.total = max(0, total)
        let safeFree = min(max(0, free), self.total)
        if let important, important > 0, important >= safeFree, important <= self.total {
            bytes = important
            includesReclaimable = true
        } else {
            bytes = safeFree
            includesReclaimable = false
        }
    }

    static func read() -> DiskCapacity? {
        let url = URL(fileURLWithPath: "/")
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let total = (attributes[.systemSize] as? NSNumber)?.int64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value else { return nil }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return DiskCapacity(total: total, free: free, important: values?.volumeAvailableCapacityForImportantUsage)
    }
}

/// 近 24 小时滚动窗口的应用网络流量累计器（按 5 分钟分桶，支持进程退出后保留 24h 内流量）。
struct Rolling24HourTrafficTracker: Sendable {
    static let windowSeconds: TimeInterval = 24 * 3600
    static let bucketSeconds: TimeInterval = 300

    private struct AppBucketEntry: Sendable {
        var resolved: ResolvedNetworkApp
        var received: UInt64
        var sent: UInt64
    }

    private var lastRawCounters: [String: (received: UInt64, sent: UInt64)] = [:]
    private var buckets: [Int64: [String: AppBucketEntry]] = [:]

    mutating func recordSample(
        rawRows: [(rawID: String, received: UInt64, sent: UInt64, resolved: ResolvedNetworkApp)],
        at now: Date
    ) -> [String: (resolved: ResolvedNetworkApp, received: UInt64, sent: UInt64, deltaReceived: UInt64, deltaSent: UInt64)] {
        let bucketKey = Int64(floor(now.timeIntervalSince1970 / Self.bucketSeconds))
        let cutoffKey = Int64(floor(now.addingTimeInterval(-Self.windowSeconds).timeIntervalSince1970 / Self.bucketSeconds))

        var currentDeltas: [String: (resolved: ResolvedNetworkApp, deltaReceived: UInt64, deltaSent: UInt64)] = [:]
        var seenRawIDs = Set<String>()

        for row in rawRows {
            seenRawIDs.insert(row.rawID)
            let deltaRx: UInt64
            let deltaTx: UInt64
            if let prev = lastRawCounters[row.rawID] {
                deltaRx = row.received >= prev.received ? (row.received - prev.received) : row.received
                deltaTx = row.sent >= prev.sent ? (row.sent - prev.sent) : row.sent
            } else {
                // 首次观测到该进程，仅建立基线不计入历史累计值
                deltaRx = 0
                deltaTx = 0
            }
            lastRawCounters[row.rawID] = (row.received, row.sent)

            var appDelta = currentDeltas[row.resolved.id] ?? (row.resolved, 0, 0)
            appDelta.deltaReceived &+= deltaRx
            appDelta.deltaSent &+= deltaTx
            currentDeltas[row.resolved.id] = appDelta

            if deltaRx > 0 || deltaTx > 0 {
                var bucket = buckets[bucketKey] ?? [:]
                var entry = bucket[row.resolved.id] ?? AppBucketEntry(resolved: row.resolved, received: 0, sent: 0)
                entry.resolved = row.resolved
                entry.received &+= deltaRx
                entry.sent &+= deltaTx
                bucket[row.resolved.id] = entry
                buckets[bucketKey] = bucket
            }
        }

        // 清理已退出进程的原始计数器（不影响 24h 分桶中的累计流量）
        if lastRawCounters.count > seenRawIDs.count + 64 {
            lastRawCounters = lastRawCounters.filter { seenRawIDs.contains($0.key) }
        }

        // 淘汰超过 24 小时的旧分桶
        buckets = buckets.filter { $0.key >= cutoffKey }

        // 汇总 24 小时内各应用累计流量
        var totals: [String: (resolved: ResolvedNetworkApp, received: UInt64, sent: UInt64, deltaReceived: UInt64, deltaSent: UInt64)] = [:]
        for bucket in buckets.values {
            for (appID, entry) in bucket {
                var agg = totals[appID] ?? (entry.resolved, 0, 0, 0, 0)
                agg.received &+= entry.received
                agg.sent &+= entry.sent
                totals[appID] = agg
            }
        }
        for (appID, delta) in currentDeltas {
            var agg = totals[appID] ?? (delta.resolved, 0, 0, 0, 0)
            agg.deltaReceived = delta.deltaReceived
            agg.deltaSent = delta.deltaSent
            totals[appID] = agg
        }
        return totals
    }
}

@MainActor
final class MacStatusModel: ObservableObject {
    static let shared = MacStatusModel()
    @Published var cpu = 0.0
    @Published var memory = 0.0
    @Published var usedMemory: UInt64 = 0
    @Published var upload = 0.0
    @Published var download = 0.0
    @Published var history: [(Double, Double)] = []
    @Published var apps: [AppNetworkUsage] = []
    @Published var networkStatus = "正在采样"
    @Published var networkInterfaceLabel = ""
    @Published var localIPAddress: String?
    @Published var freeDisk: Int64 = 0
    @Published var totalDisk: Int64 = 0
    @Published var diskLabel = "空闲"
    @Published var battery = "无电池信息"
    private var ticks: [UInt64]?
    private var network: (UInt64, UInt64, Date)?
    private var trafficTracker = Rolling24HourTrafficTracker()
    private var lastAppSampleDate: Date?
    private var pidAppCache: [Int32: ResolvedNetworkApp] = [:]
    private var interfaceTypeCache: [String: String] = [:]
    private var task: Task<Void, Never>?
    private var appUsageTask: Task<Void, Never>?
    private var samplingGeneration: UInt64 = 0
    private(set) var periodicObservations = 0
    var isSamplingAppUsage: Bool { appUsageTask != nil }
    private let appUsageProvider: @Sendable () async -> String
    private let pidResolver: @Sendable (Int32) -> ResolvedNetworkApp
    private let samplingInterval: UInt64
    private let appSamplingEvery: Int
    init(appUsageProvider: @escaping @Sendable () async -> String = { await MacStatusModel.readAppUsage() },
         pidResolver: @escaping @Sendable (Int32) -> ResolvedNetworkApp = { MacStatusModel.resolveApp(forPID: $0) },
         samplingInterval: TimeInterval = 1, appSamplingEvery: Int = 5) {
        self.appUsageProvider = appUsageProvider
        self.pidResolver = pidResolver
        self.samplingInterval = UInt64(max(0.01, samplingInterval) * 1_000_000_000)
        self.appSamplingEvery = max(1, appSamplingEvery)
        sample()
    }
    static func uptimeText(_ seconds: TimeInterval) -> String {
        let hours = max(0, Int(seconds / 3600))
        return hours >= 24 ? "\(hours / 24) 天 \(hours % 24) 小时" : "\(hours) 小时"
    }
    var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "温热"
        case .serious: return "较热"
        case .critical: return "过热"
        @unknown default: return "未知"
        }
    }
    func start() {
        guard task == nil else { return }
        samplingGeneration &+= 1
        task = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                guard let self else { return }
                if self.sample() { self.periodicObservations += 1 }
                if count % self.appSamplingEvery == 0 {
                    await self.sampleDisk()
                    guard !Task.isCancelled else { return }
                    self.startAppUsageSample()
                }
                count += 1
                try? await Task.sleep(nanoseconds: self.samplingInterval)
            }
        }
    }
    func stop() {
        samplingGeneration &+= 1
        task?.cancel()
        task = nil
        // 旧 producer 完成清理前保留槽位，快速重开不能启动重叠查询。
        appUsageTask?.cancel()
    }
    func stopAndDrain() async {
        let periodicTask = task
        let usageTask = appUsageTask
        stop()
        await periodicTask?.value
        await usageTask?.value
    }
    @discardableResult
    private func sample() -> Bool {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cpuInfo = host_cpu_load_info()
        var cpuCount = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &cpuInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(cpuCount)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &cpuCount) }
        }
        if result == KERN_SUCCESS {
            let current = [cpuInfo.cpu_ticks.0, cpuInfo.cpu_ticks.1, cpuInfo.cpu_ticks.2, cpuInfo.cpu_ticks.3].map(UInt64.init)
            if let old = ticks {
                let delta = zip(current, old).map { $0 >= $1 ? $0 - $1 : 0 }
                let total = delta.reduce(0, +)
                if total > 0 { cpu = 1 - Double(delta[2]) / Double(total) }
            }
            ticks = current
        }
        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let vmResult = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { host_statistics64(host, HOST_VM_INFO64, $0, &vmCount) }
        }
        if vmResult == KERN_SUCCESS {
            usedMemory = (UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * UInt64(vm_kernel_page_size)
            memory = min(1, Double(usedMemory) / Double(ProcessInfo.processInfo.physicalMemory))
        }
        var addresses: UnsafeMutablePointer<ifaddrs>?
        let networkResult = getifaddrs(&addresses)
        if networkResult == 0 {
            var incoming: UInt64 = 0; var outgoing: UInt64 = 0
            var activeIPv4: (name: String, ip: String)?
            var pointer = addresses
            while let item = pointer {
                let value = item.pointee
                let ifName = String(cString: value.ifa_name)
                if value.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), ifName.hasPrefix("en"), let data = value.ifa_data {
                    let counters = data.assumingMemoryBound(to: if_data.self).pointee
                    incoming += UInt64(counters.ifi_ibytes); outgoing += UInt64(counters.ifi_obytes)
                } else if value.ifa_addr?.pointee.sa_family == UInt8(AF_INET),
                          ifName.hasPrefix("en"),
                          (Int32(value.ifa_flags) & IFF_UP) != 0,
                          (Int32(value.ifa_flags) & IFF_LOOPBACK) == 0,
                          let addr = value.ifa_addr {
                    var addrIn = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addrIn, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: buffer)
                        if activeIPv4 == nil || ifName == "en0" {
                            activeIPv4 = (ifName, ip)
                        }
                    }
                }
                pointer = value.ifa_next
            }
            freeifaddrs(addresses)
            if let activeIPv4 {
                networkInterfaceLabel = interfaceDisplayLabel(forBSDName: activeIPv4.name)
                localIPAddress = activeIPv4.ip
            } else {
                networkInterfaceLabel = ""
                localIPAddress = nil
            }
            let now = Date()
            if let (oldIn, oldOut, date) = network {
                let elapsed = max(0.1, now.timeIntervalSince(date))
                download = Double(incoming >= oldIn ? incoming - oldIn : 0) / elapsed
                upload = Double(outgoing >= oldOut ? outgoing - oldOut : 0) / elapsed
                history.append((upload, download)); if history.count > 60 { history.removeFirst() }
            }
            network = (incoming, outgoing, now)
        }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let value = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      let current = value[kIOPSCurrentCapacityKey] as? Int, let maximum = value[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
                battery = "电池 \(current * 100 / maximum)% · \((value[kIOPSIsChargingKey] as? Bool) == true ? "正在充电" : "未充电")"
            }
        }
        return result == KERN_SUCCESS && vmResult == KERN_SUCCESS && networkResult == 0
    }
    func sampleDisk() async {
        let generation = samplingGeneration
        // 容量估算可能涉及系统服务，不阻塞主线程，也不读取受保护的用户文件。
        let disk = await Task.detached(priority: .utility) { DiskCapacity.read() }.value
        guard !Task.isCancelled, generation == samplingGeneration, let disk else { return }
        totalDisk = disk.total
        freeDisk = disk.bytes
        diskLabel = disk.label
    }

    nonisolated private static func readAppUsage() async -> String {
        await MacStatusAppUsageSampler().sample().output
    }
    private func startAppUsageSample() {
        guard appUsageTask == nil else { return }
        let generation = samplingGeneration
        let provider = appUsageProvider
        appUsageTask = Task { [weak self] in
            let output = await provider()
            guard let self else { return }
            defer { self.appUsageTask = nil }
            guard !Task.isCancelled, self.samplingGeneration == generation else { return }
            self.publishAppUsage(output)
        }
    }
    private func publishAppUsage(_ output: String) {
        let now = Date()
        let elapsed = lastAppSampleDate.map { max(0.5, now.timeIntervalSince($0)) }

        var rawRows: [(rawID: String, received: UInt64, sent: UInt64, resolved: ResolvedNetworkApp)] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let received = UInt64(fields[1]), let sent = UInt64(fields[2]) else { continue }
            let rawID = String(fields[0])
            let resolved: ResolvedNetworkApp
            if let pid = rawID.split(separator: ".").last.flatMap({ Int32($0) }) {
                if let cached = pidAppCache[pid] {
                    resolved = cached
                } else {
                    let computed = pidResolver(pid)
                    if pidAppCache.count > 512 { pidAppCache.removeAll(keepingCapacity: true) }
                    pidAppCache[pid] = computed
                    resolved = computed
                }
            } else {
                let name = rawID.split(separator: ".").dropLast().joined(separator: ".")
                resolved = ResolvedNetworkApp(id: rawID, name: name.isEmpty ? rawID : name, appURL: nil, isSystemService: true)
            }
            rawRows.append((rawID: rawID, received: received, sent: sent, resolved: resolved))
        }

        let aggregated = trafficTracker.recordSample(rawRows: rawRows, at: now)
        var values: [AppNetworkUsage] = []
        for (id, item) in aggregated {
            let dlRate = elapsed.map { Double(item.deltaReceived) / $0 } ?? 0
            let ulRate = elapsed.map { Double(item.deltaSent) / $0 } ?? 0
            values.append(AppNetworkUsage(
                id: id,
                name: item.resolved.name,
                appURL: item.resolved.appURL,
                received: item.received,
                sent: item.sent,
                downloadRate: dlRate,
                uploadRate: ulRate,
                isSystemService: item.resolved.isSystemService
            ))
        }
        lastAppSampleDate = now
        apps = values.filter { $0.total > 0 || $0.totalRate > 0 }
            .sorted { $0.total > $1.total }
        networkStatus = output.isEmpty ? "应用用量暂不可用" : L10n.tr("近 24 小时 · 按应用归并 · 每 5 秒更新")
    }

    private func interfaceDisplayLabel(forBSDName bsdName: String) -> String {
        if let cached = interfaceTypeCache[bsdName] { return cached }
        if interfaceTypeCache.isEmpty,
           let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for iface in interfaces {
                if let name = SCNetworkInterfaceGetBSDName(iface) as String?,
                   let type = SCNetworkInterfaceGetInterfaceType(iface) as String? {
                    if type == (kSCNetworkInterfaceTypeIEEE80211 as String) {
                        interfaceTypeCache[name] = "Wi-Fi"
                    } else if type == (kSCNetworkInterfaceTypeEthernet as String) {
                        interfaceTypeCache[name] = "有线"
                    }
                }
            }
        }
        return interfaceTypeCache[bsdName] ?? (bsdName == "en0" ? "Wi-Fi" : "有线")
    }

    nonisolated static func resolveApp(forPID pid: Int32) -> ResolvedNetworkApp {
        var current = pid
        for _ in 0..<6 {
            guard current > 1 else { break }
            if let path = executablePath(forPID: current),
               let appURL = enclosingAppBundleURL(fromExecutablePath: path) {
                return resolvedApp(fromAppURL: appURL)
            }
            var bsdInfo = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
            let read = proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &bsdInfo, size)
            guard read == size, Int32(bsdInfo.pbi_ppid) != current else { break }
            current = Int32(bsdInfo.pbi_ppid)
        }
        return ResolvedNetworkApp(id: "system.services", name: "系统服务", appURL: nil, isSystemService: true)
    }

    nonisolated static func enclosingAppBundleURL(fromExecutablePath path: String) -> URL? {
        let components = (path as NSString).pathComponents
        for idx in components.indices {
            if components[idx].hasSuffix(".app") {
                let appPath = NSString.path(withComponents: Array(components[...idx]))
                return URL(fileURLWithPath: appPath)
            }
        }
        return nil
    }

    nonisolated private static func executablePath(forPID pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    nonisolated private static func resolvedApp(fromAppURL appURL: URL) -> ResolvedNetworkApp {
        let bundle = Bundle(url: appURL)
        let id = bundle?.bundleIdentifier ?? appURL.path
        let rawName = FileManager.default.displayName(atPath: appURL.path)
        let name = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
        return ResolvedNetworkApp(id: id, name: name, appURL: appURL, isSystemService: false)
    }
}
