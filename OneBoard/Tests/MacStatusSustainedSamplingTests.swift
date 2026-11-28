import XCTest
import Darwin
@testable import OneBoardKit

private actor StatusSamplingJournal {
    private var outcomes: [String: Int] = [:]
    private var exitStatuses: [String: Int] = [:]
    private var fieldCounts: [String: Int] = [:]
    private var validAppRows = 0
    private var successfulNonempty = 0
    private var reaped = 0
    private var unreaped = 0

    func record(_ sample: MacStatusAppUsageSampler.Sample) {
        outcomes[sample.outcome.rawValue, default: 0] += 1
        if let status = sample.exitStatus { exitStatuses[String(status), default: 0] += 1 }
        if let identifier = sample.processIdentifier {
            if Darwin.kill(identifier, 0) == -1 && errno == ESRCH { reaped += 1 }
            else { unreaped += 1 }
        }
        if sample.outcome == .success && !sample.output.isEmpty { successfulNonempty += 1 }
        for row in sample.output.split(separator: "\n") {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            fieldCounts[String(fields.count), default: 0] += 1
            if fields.count >= 3, UInt64(fields[1]) != nil, UInt64(fields[2]) != nil { validAppRows += 1 }
        }
    }
    func summary() -> [String: Any] {
        ["outcomes": outcomes, "exitStatuses": exitStatuses, "fieldCounts": fieldCounts,
         "validAppRows": validAppRows, "successfulNonempty": successfulNonempty,
         "reapedChildren": reaped, "unreapedChildren": unreaped]
    }
}

final class MacStatusSustainedSamplingTests: XCTestCase {
    @MainActor
    func testRealProvidersSustain65ObservationsAndDrain() async throws {
        guard ProcessInfo.processInfo.environment["ONEBOARD_RUN_LIVE_STATUS_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Opt-in sustained real-provider acceptance")
        }
        let journal = StatusSamplingJournal()
        let model = MacStatusModel(appUsageProvider: {
            let sample = await MacStatusAppUsageSampler().sample()
            await journal.record(sample)
            return sample.output
        })
        let began = ProcessInfo.processInfo.systemUptime
        var observed = 0
        var times: [Double] = []
        var maximumHistory = 0
        model.start()
        while observed < 65 && ProcessInfo.processInfo.systemUptime - began < 85 {
            if model.periodicObservations != observed {
                XCTAssertEqual(model.periodicObservations, observed + 1, "Observation polling must not skip fast samples")
                observed = model.periodicObservations
                times.append(ProcessInfo.processInfo.systemUptime - began)
                XCTAssertTrue(model.cpu.isFinite && (0...1).contains(model.cpu))
                XCTAssertTrue(model.memory.isFinite && (0...1).contains(model.memory))
                XCTAssertGreaterThan(model.usedMemory, 0)
                XCTAssertTrue(model.upload.isFinite && model.upload >= 0)
                XCTAssertTrue(model.download.isFinite && model.download >= 0)
                XCTAssertLessThanOrEqual(model.history.count, 60)
                XCTAssertTrue(model.history.allSatisfy { $0.0.isFinite && $0.1.isFinite && $0.0 >= 0 && $0.1 >= 0 })
                maximumHistory = max(maximumHistory, model.history.count)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let stopping = ProcessInfo.processInfo.systemUptime
        await model.stopAndDrain()
        let stopped = model.periodicObservations
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(model.periodicObservations, stopped)
        XCTAssertFalse(model.isSamplingAppUsage)
        XCTAssertGreaterThanOrEqual(observed, 65)
        XCTAssertEqual(maximumHistory, 60)
        XCTAssertGreaterThan(model.totalDisk, 0)
        XCTAssertGreaterThan(model.freeDisk, 0)
        XCTAssertLessThanOrEqual(model.freeDisk, model.totalDisk)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - began, 90)
        let summary = await journal.summary()
        XCTAssertEqual(summary["unreapedChildren"] as? Int, 0)
        let nonempty = summary["successfulNonempty"] as? Int ?? 0
        let validRows = summary["validAppRows"] as? Int ?? 0
        if nonempty > 0 {
            XCTAssertGreaterThan(validRows, 0, "Successful nonempty nettop output must yield numeric app rows")
        } else {
            XCTAssertEqual(model.networkStatus, "应用用量暂不可用")
        }
        var report = summary
        let gaps = zip(times.dropFirst(), times).map(-)
        report["successfulPeriodicObservations"] = observed
        report["elapsedSeconds"] = ProcessInfo.processInfo.systemUptime - began
        report["stopDrainSeconds"] = ProcessInfo.processInfo.systemUptime - stopping
        report["maximumHistory"] = maximumHistory
        report["minimumGapSeconds"] = gaps.min() ?? 0
        report["maximumGapSeconds"] = gaps.max() ?? 0
        report["realAppUsageStatus"] = validRows > 0 ? "numeric rows observed" : "unavailable or unparsed; not accepted"
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("SYSTEM_STATUS_SUSTAINED_RESULT \(String(decoding: data, as: UTF8.self))")
    }
}
