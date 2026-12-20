import Foundation
import IToolsCore
import SystemBridge

enum MonitorLifecycleSmokeChecks {
    static func run() throws {
        let suite = "itools.monitor.smoke." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw UserFacingError("Smoke: no monitor defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = MonitorService(defaults: defaults)
        defer { monitor.stop() }
        monitor.start()
        guard let first = monitor.activeSession else { throw UserFacingError("Smoke: no monitor session") }
        var peak = MonitorSnapshot()
        peak.cpu = 99; peak.gpu = 97
        peak.memoryAvailable = true; peak.memoryTotal = 100; peak.memoryUsed = 90
        peak.download = 8_000_000; peak.networkAvailable = true
        monitor.publish(MonitorSnapshot(memoryUsed: 75, memoryTotal: 100, memoryAvailable: true), from: first)
        monitor.publish(MonitorSnapshot(memoryTotal: 100, memoryAvailable: false), from: first)
        monitor.publish(MonitorSnapshot(memoryAvailable: true), from: first)
        monitor.publish(peak, from: first)
        guard monitor.memoryHistory == [75, 90] else {
            throw UserFacingError("Smoke: missing memory readings inserted a false low before recovery")
        }
        monitor.enabled = false
        monitor.publish(MonitorSnapshot(), from: first)
        guard monitor.snapshot.cpu == 99, monitor.memoryHistory == [75, 90], monitor.cpuHistory == [99],
              monitor.gpuHistory == [97] else { throw UserFacingError("Smoke: pause lost last reading") }
        monitor.enabled = true
        monitor.publish(peak, from: first)
        guard monitor.activeSession !== first, monitor.snapshot.cpuSampling, monitor.snapshot.networkSampling,
              !monitor.snapshot.networkAvailable, monitor.cpuHistory.isEmpty, monitor.gpuHistory.isEmpty,
              monitor.memoryHistory.isEmpty else { throw UserFacingError("Smoke: stale sample delivered after restart") }

        // Feed independent sessions so the live sampler can continue on its own queue.
        let before = MonitorService.SamplingSession(), after = MonitorService.SamplingSession()
        _ = before.network.update(["en0": (received: 0, sent: 0)], at: 0)
        var ticks = ITSystemSample()
        ticks.cpu_valid = 1
        var snapshot = MonitorSnapshot()
        before.updateCPU(ticks, &snapshot)
        ticks.idle_ticks = 1000
        snapshot = MonitorSnapshot()
        after.updateCPU(ticks, &snapshot)
        guard snapshot.cpuSampling, snapshot.cpu == nil,
              after.network.update(["en0": (received: 1_000_000_000, sent: 100)], at: 600) == nil else {
            throw UserFacingError("Smoke: traffic or CPU crossed pause")
        }
        ticks.user_ticks += 2; ticks.idle_ticks += 6
        snapshot = MonitorSnapshot()
        after.updateCPU(ticks, &snapshot)
        var reads = 0
        func sensor() -> ITSensorSample { reads += 1; return ITSensorSample() }
        _ = before.sensorReading(sensor); _ = before.sensorReading(sensor); _ = after.sensorReading(sensor)
        let speeds = after.network.update(["en0": (received: 1_002_000_000, sent: 120)], at: 602)
        guard reads == 2, snapshot.cpu == 25, !snapshot.cpuSampling, speeds?.download == 1_000_000,
              speeds?.upload == 10 else { throw UserFacingError("Smoke: fresh sensor or second sample unavailable") }
        print("PASS: 600 s pause, retained last reading, stale delivery ignored, fresh sensors, no old peak, second sample CPU 25% and download 1 MB/s")

        let end = Date().addingTimeInterval(12)
        while monitor.cpuHistory.isEmpty && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        guard monitor.snapshot.cpu != nil, monitor.snapshot.memoryAvailable, !monitor.memoryHistory.isEmpty else {
            throw UserFacingError("Smoke: live monitor did not publish after resume")
        }
        print("PASS: live process monitor resumes and publishes CPU and memory to new chart histories")
    }
}
