import Foundation
@testable import ITools

@main struct Idle {
    static func main() {
        let enabled = CommandLine.arguments.last == "on"
        UserDefaults.standard.setVolatileDomain(["monitor.enabled": enabled], forName: UserDefaults.argumentDomain)
        let monitor = MonitorService()
        precondition(monitor.enabled == enabled)
        var updates = 0
        let observer = monitor.$snapshot.dropFirst().sink { _ in updates += 1 }
        Metrics.header()
        let start = Metrics()
        monitor.start()
        for minute in 1...30 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: max(0, Double(minute * 60) - (ProcessInfo.processInfo.systemUptime - start.elapsed))))
            Metrics().report("idle-\(minute)", since: start, samples: updates)
        }
        monitor.stop()
        let stop = Metrics(), count = updates
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 300))
        Metrics().report("after-stop", since: stop, samples: updates - count)
        observer.cancel()
        precondition(enabled ? count > 0 : count == 0)
    }
}
