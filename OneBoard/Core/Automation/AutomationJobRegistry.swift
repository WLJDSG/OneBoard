import Foundation

/// 绑定主体、数据域与会话代次的有界异步任务注册表。
/// 仅用于确实需要跨请求轮询的长任务，撤权、停用或到期后自动取消并清理临时目录。
@MainActor
final class AutomationJobRegistry {
    enum State: String, Sendable {
        case queued, running, waitingForUser, succeeded, failed, cancelled, expired
    }

    struct JobRecord: Sendable {
        let ref: String
        let subject: UUID
        let domain: UUID
        let kind: String
        var state: State
        var progress: Int
        var message: String
        var expiresAt: Date
        var tempDirectory: URL?
        var task: Task<Void, Never>?
    }

    static let shared = AutomationJobRegistry()
    private var jobs: [String: JobRecord] = [:]
    private let maxJobs = 64
    private let defaultTTL: TimeInterval = 600

    func create(subject: UUID, domain: UUID, kind: String, state: State = .queued,
                message: String = "", tempDirectory: URL? = nil, ttl: TimeInterval? = nil) -> String? {
        prune(now: .now)
        guard jobs.count < maxJobs else { return nil }
        let ref = "job_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        jobs[ref] = JobRecord(
            ref: ref,
            subject: subject,
            domain: domain,
            kind: kind,
            state: state,
            progress: 0,
            message: String(message.prefix(256)),
            expiresAt: Date().addingTimeInterval(ttl ?? defaultTTL),
            tempDirectory: tempDirectory,
            task: nil
        )
        return ref
    }

    func update(ref: String, state: State, progress: Int? = nil, message: String? = nil) {
        guard var job = jobs[ref] else { return }
        job.state = state
        if let progress { job.progress = max(0, min(100, progress)) }
        if let message { job.message = String(message.prefix(256)) }
        jobs[ref] = job
    }

    func status(ref: String, subject: UUID, domain: UUID) -> [String: Any]? {
        prune(now: .now)
        guard let job = jobs[ref], job.subject == subject, job.domain == domain else { return nil }
        return [
            "jobRef": job.ref,
            "kind": job.kind,
            "state": job.state.rawValue,
            "progress": job.progress,
            "message": job.message,
        ]
    }

    func cancel(ref: String, subject: UUID, domain: UUID) -> Bool {
        prune(now: .now)
        guard var job = jobs[ref], job.subject == subject, job.domain == domain else { return false }
        job.task?.cancel()
        if let dir = job.tempDirectory {
            try? FileManager.default.removeItem(at: dir)
            job.tempDirectory = nil
        }
        job.state = .cancelled
        jobs[ref] = job
        return true
    }

    func revoke(subject: UUID) {
        for (ref, var job) in jobs where job.subject == subject {
            job.task?.cancel()
            if let dir = job.tempDirectory {
                try? FileManager.default.removeItem(at: dir)
                job.tempDirectory = nil
            }
            job.state = .cancelled
            jobs[ref] = job
        }
    }

    func prune(now: Date) {
        for (ref, job) in jobs where job.expiresAt <= now {
            job.task?.cancel()
            if let dir = job.tempDirectory {
                try? FileManager.default.removeItem(at: dir)
            }
            jobs.removeValue(forKey: ref)
        }
    }
}
