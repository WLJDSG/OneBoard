import Foundation

/// 跨平台统一资源管理器（macOS 实现，与 Windows `OneBoard.Runtime.ResourceManager` 对齐）。
/// 覆盖 6 大子系统：CPU 调度、内存压力分级与淘汰、有界任务队列、独立引擎子进程托管、256KB 上限有界缓存、低电量降级策略。
public final class ResourceManager: @unchecked Sendable {
    public static let shared = ResourceManager()

    // MARK: - 1. CPU Scheduler

    public struct CpuScheduler: Sendable {
        public let maxBackgroundConcurrency: Int

        public init(processorCount: Int = ProcessInfo.processInfo.processorCount) {
            self.maxBackgroundConcurrency = min(2, max(1, processorCount / 2))
        }
    }

    // MARK: - 2. Memory Manager

    public enum MemoryPressureLevel: Int, Comparable, Sendable {
        case normal = 0
        case warning = 1
        case critical = 2

        public static func < (lhs: MemoryPressureLevel, rhs: MemoryPressureLevel) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public final class MemoryManager: @unchecked Sendable {
        private let lock = NSLock()
        private var currentLevel: MemoryPressureLevel = .normal
        private var evictionHooks: [String: @Sendable (MemoryPressureLevel) -> Void] = [:]

        public init() {}

        public var pressureLevel: MemoryPressureLevel {
            lock.lock(); defer { lock.unlock() }
            return currentLevel
        }

        public func registerEvictionHook(id: String, handler: @escaping @Sendable (MemoryPressureLevel) -> Void) {
            lock.lock()
            evictionHooks[id] = handler
            lock.unlock()
        }

        public func unregisterEvictionHook(id: String) {
            lock.lock()
            evictionHooks.removeValue(forKey: id)
            lock.unlock()
        }

        public func reportPressure(_ level: MemoryPressureLevel) {
            lock.lock()
            currentLevel = level
            let hooks = Array(evictionHooks.values)
            lock.unlock()
            if level >= .warning {
                for hook in hooks {
                    hook(level)
                }
            }
        }
    }

    // MARK: - 3. Bounded Task Scheduler (Zero Unbounded Queues)

    public final class BoundedTaskScheduler: @unchecked Sendable {
        public let capacity: Int
        private let lock = NSLock()
        private var pendingIds: [String] = []
        private var droppedCount: Int = 0

        public init(capacity: Int = 64) {
            self.capacity = max(1, capacity)
        }

        @discardableResult
        public func tryEnqueue(taskId: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if pendingIds.count >= capacity {
                droppedCount += 1
                return false
            }
            pendingIds.append(taskId)
            return true
        }

        /// 取消指定的排队任务，保留其他任务的顺序并立即释放队列容量。
        @discardableResult
        public func remove(taskId: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard let index = pendingIds.firstIndex(of: taskId) else { return false }
            pendingIds.remove(at: index)
            return true
        }

        public func dequeue() -> String? {
            lock.lock(); defer { lock.unlock() }
            guard !pendingIds.isEmpty else { return nil }
            return pendingIds.removeFirst()
        }

        public var pendingCount: Int {
            lock.lock(); defer { lock.unlock() }
            return pendingIds.count
        }

        public var totalDropped: Int {
            lock.lock(); defer { lock.unlock() }
            return droppedCount
        }
    }

    // MARK: - 4. Engine Process Manager (Idle Timeout Auto-Exit)

    public struct ManagedEngineRecord: Equatable, Sendable {
        public let engineId: String
        public let pid: Int32
        public var lastActivity: Date
        public let idleTimeoutSeconds: TimeInterval

        public init(engineId: String, pid: Int32, lastActivity: Date = Date(), idleTimeoutSeconds: TimeInterval = 300) {
            self.engineId = engineId
            self.pid = pid
            self.lastActivity = lastActivity
            self.idleTimeoutSeconds = max(1, idleTimeoutSeconds)
        }
    }

    public final class EngineProcessManager: @unchecked Sendable {
        private let lock = NSLock()
        private var engines: [String: ManagedEngineRecord] = [:]

        public init() {}

        public func register(engineId: String, pid: Int32, idleTimeoutSeconds: TimeInterval = 300, now: Date = Date()) {
            lock.lock()
            engines[engineId] = ManagedEngineRecord(
                engineId: engineId,
                pid: pid,
                lastActivity: now,
                idleTimeoutSeconds: idleTimeoutSeconds
            )
            lock.unlock()
        }

        public func touch(engineId: String, now: Date = Date()) {
            lock.lock()
            if var record = engines[engineId] {
                record.lastActivity = now
                engines[engineId] = record
            }
            lock.unlock()
        }

        public func unregister(engineId: String) {
            lock.lock()
            engines.removeValue(forKey: engineId)
            lock.unlock()
        }

        /// 返回已超过空闲阈值的引擎 ID 列表并从活跃表移除，交由调用方终止进程实现 OS 级物理内存归零。
        public func collectIdleExpired(now: Date = Date()) -> [ManagedEngineRecord] {
            lock.lock(); defer { lock.unlock() }
            var expired: [ManagedEngineRecord] = []
            for (id, record) in engines {
                if now.timeIntervalSince(record.lastActivity) >= record.idleTimeoutSeconds {
                    expired.append(record)
                    engines.removeValue(forKey: id)
                }
            }
            return expired
        }

        public var activeCount: Int {
            lock.lock(); defer { lock.unlock() }
            return engines.count
        }
    }

    // MARK: - 5. Bounded Cache Manager (Strict 256 KB Object Ceiling)

    public final class BoundedCacheManager: @unchecked Sendable {
        public static let maxSingleObjectBytes = 256 * 1024

        public let maxEntries: Int
        public let maxTotalBytes: Int
        private let lock = NSLock()
        private var entries: [String: Data] = [:]
        private var lruOrder: [String] = []
        private var totalBytes: Int = 0

        public init(maxEntries: Int = 256, maxTotalBytes: Int = 8 * 1024 * 1024) {
            self.maxEntries = max(1, maxEntries)
            self.maxTotalBytes = max(Self.maxSingleObjectBytes, maxTotalBytes)
        }

        /// 返回 false 表示对象超过 256 KB 铁律上限，必须落盘至 BlobStorage 或走共享内存。
        @discardableResult
        public func set(_ data: Data, forKey key: String) -> Bool {
            guard data.count <= Self.maxSingleObjectBytes else { return false }
            lock.lock(); defer { lock.unlock() }

            if let existing = entries[key] {
                totalBytes -= existing.count
                lruOrder.removeAll { $0 == key }
            }

            entries[key] = data
            lruOrder.append(key)
            totalBytes += data.count

            while (entries.count > maxEntries || totalBytes > maxTotalBytes), !lruOrder.isEmpty {
                let oldest = lruOrder.removeFirst()
                if let removed = entries.removeValue(forKey: oldest) {
                    totalBytes -= removed.count
                }
            }
            return true
        }

        public func get(forKey key: String) -> Data? {
            lock.lock(); defer { lock.unlock() }
            guard let data = entries[key] else { return nil }
            lruOrder.removeAll { $0 == key }
            lruOrder.append(key)
            return data
        }

        public func clear() {
            lock.lock()
            entries.removeAll()
            lruOrder.removeAll()
            totalBytes = 0
            lock.unlock()
        }

        public var currentBytes: Int {
            lock.lock(); defer { lock.unlock() }
            return totalBytes
        }

        public var count: Int {
            lock.lock(); defer { lock.unlock() }
            return entries.count
        }
    }

    // MARK: - 6. Power Manager (Low Power Mode Degradation)

    public struct PowerManager: Sendable {
        public var isLowPowerMode: Bool {
            ProcessInfo.processInfo.isLowPowerModeEnabled
        }

        public func recommendedBackgroundIntervalSeconds(baseSeconds: TimeInterval, lowPowerOverride: Bool? = nil) -> TimeInterval {
            let lowPower = lowPowerOverride ?? isLowPowerMode
            return lowPower ? baseSeconds * 3.0 : baseSeconds
        }

        public init() {}
    }

    public let cpu: CpuScheduler
    public let memory: MemoryManager
    public let taskScheduler: BoundedTaskScheduler
    public let engineProcesses: EngineProcessManager
    public let cache: BoundedCacheManager
    public let power: PowerManager

    public init(
        cpu: CpuScheduler = CpuScheduler(),
        memory: MemoryManager = MemoryManager(),
        taskScheduler: BoundedTaskScheduler = BoundedTaskScheduler(),
        engineProcesses: EngineProcessManager = EngineProcessManager(),
        cache: BoundedCacheManager = BoundedCacheManager(),
        power: PowerManager = PowerManager()
    ) {
        self.cpu = cpu
        self.memory = memory
        self.taskScheduler = taskScheduler
        self.engineProcesses = engineProcesses
        self.cache = cache
        self.power = power

        memory.registerEvictionHook(id: "core.bounded_cache") { [weak cache] level in
            if level >= .warning {
                cache?.clear()
            }
        }
    }
}
