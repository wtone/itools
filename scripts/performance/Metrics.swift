import Foundation
import Darwin

/// Counters for this probe process only. Never write the monitor's snapshot.
struct Metrics {
    let elapsed: TimeInterval
    let cpu: Double
    let footprint: UInt64
    let peak: UInt64
    let energy: UInt64

    init() {
        elapsed = ProcessInfo.processInfo.systemUptime
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        let user = usage.ru_utime, system = usage.ru_stime
        cpu = Double(user.tv_sec + system.tv_sec) + Double(user.tv_usec + system.tv_usec) / 1e6
        var info = rusage_info_v6()
        let hasEnergy = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { buffer in
                if proc_pid_rusage(getpid(), RUSAGE_INFO_V6, buffer) == 0 { return true }
                precondition(proc_pid_rusage(getpid(), RUSAGE_INFO_V4, buffer) == 0)
                return false
            }
        }
        footprint = info.ri_phys_footprint
        peak = info.ri_lifetime_max_phys_footprint
        energy = hasEnergy ? info.ri_energy_nj : 0
    }

    static func header() {
        print("phase,seconds,cpu_seconds,cpu_percent,footprint_mib,peak_mib,energy_mj,average_mw,samples")
    }

    func report(_ phase: String, since start: Metrics, samples: Int = 0) {
        let seconds = elapsed - start.elapsed, cpuTime = cpu - start.cpu
        let mj = energy > start.energy ? Double(energy - start.energy) / 1e6 : Double.nan
        print(phase + "," + String(format: "%.6f,%.6f,%.5f,%.3f,%.3f,%.6f,%.6f,%d",
              seconds, cpuTime, 100 * cpuTime / seconds, Double(footprint) / 1048576,
              Double(peak) / 1048576, mj, mj / seconds, samples))
        fflush(stdout)
    }
}
