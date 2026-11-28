import Darwin
import XCTest
@testable import OneBoardKit

final class MacStatusHostPortLifetimeTests: XCTestCase {
    @MainActor
    func testRealSamplesReleaseHostPortReferences() async throws {
        // Warm up system services before observing the port shared by this task.
        _ = MacStatusModel(appUsageProvider: { "" })
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var before: mach_port_urefs_t = 0
        XCTAssertEqual(mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &before), KERN_SUCCESS)

        // Each initializer performs the real CPU, memory and interface sample.
        // No async suspension here: another main-actor sample cannot interleave.
        for _ in 0..<64 {
            let model = MacStatusModel(appUsageProvider: { "" })
            XCTAssertGreaterThan(model.usedMemory, 0)
        }

        var after: mach_port_urefs_t = 0
        XCTAssertEqual(mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &after), KERN_SUCCESS)
        XCTAssertEqual(after, before, "CPU and memory sampling must release the host send rights it acquires")
    }
}
