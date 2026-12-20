import Foundation
import Darwin
import Combine
import IOKit.ps
import SystemBridge
import IToolsCore

struct MonitorSnapshot {
    struct LocalAddress: Hashable {
        let interface: String
        let ip: String
        var label: String { "\(interface) · \(ip)" }
    }
    var cpuSampling = false
    var networkSampling = false
    var cpu: Double?
    var cpuUser: Double?
    var cpuSystem: Double?
    var cpuIdle: Double?
    var localAddresses: [LocalAddress] = []
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = 0
    var memoryAvailable = false
    var networkAvailable = false
    var gpu: Double?
    var gpuDevices: [String] = []
    var swap: UInt64 = 0
    var diskFree: UInt64?
    var diskTotal: UInt64 = 0
    var download: Double = 0
    var upload: Double = 0
    var uptime: TimeInterval = 0
    var cpuTemperature: Double?
    var cpuTemperatureIsCoreMaximum = false
    var batteryTemperature: Double?
    var fan: Double?
    var fan2: Double?
    var battery: Double?
    var charging = false
    var batteryCycles: Int?
    var batteryHealth: Double?
    var memoryPercent: Double? {
        guard memoryAvailable, memoryTotal > 0, memoryUsed <= memoryTotal else { return nil }
        return Double(memoryUsed) / Double(memoryTotal) * 100
    }
    var diskPercent: Double? {
        diskFree.flatMap { MetricFormatting.diskPercent(free: $0, total: diskTotal) }
    }
}
final class MonitorService: ObservableObject {
    @Published var snapshot = MonitorSnapshot()
    @Published var cpuHistory: [Double] = []
    @Published var memoryHistory: [Double] = []
    @Published var gpuHistory: [Double] = []
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "monitor.enabled")
            configure()
        }
    }
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "itools.monitor", qos: .utility)
    private var timer: DispatchSourceTimer?

    // Only the serial sampling queue mutates these counters. Main-thread delivery checks session identity.
    final class SamplingSession {
        var network = NetworkBaseline()
        private var previous: ITSystemSample?
        private var tick = 0
        private var sensors = ITSensorSample()

        func updateCPU(_ sample: ITSystemSample, _ result: inout MonitorSnapshot) {
            defer { previous = sample }
            guard sample.cpu_valid == 1 else { return }
            guard let old = previous, old.cpu_valid == 1 else { result.cpuSampling = true; return }
            let user = Double(sample.user_ticks &- old.user_ticks)
            let system = Double(sample.system_ticks &- old.system_ticks)
            let nice = Double(sample.nice_ticks &- old.nice_ticks)
            let idle = Double(sample.idle_ticks &- old.idle_ticks)
            let total = user + system + nice + idle
            guard total > 0 else { result.cpuSampling = true; return }
            result.cpu = (user + system + nice) / total * 100
            result.cpuUser = (user + nice) / total * 100
            result.cpuSystem = system / total * 100
            result.cpuIdle = idle / total * 100
        }

        func sensorReading(_ read: () -> ITSensorSample) -> ITSensorSample {
            if tick % 5 == 0 { sensors = read() }
            tick += 1
            return sensors
        }
    }
    private(set) var activeSession: SamplingSession?
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "monitor.enabled") as? Bool ?? true
    }
    func start() { if timer == nil { configure() } }
    func stop() {
        activeSession = nil
        timer?.cancel()
        timer = nil
    }
    private func configure() {
        stop()
        guard enabled else { return }
        let session = SamplingSession()
        activeSession = session
        cpuHistory = []
        memoryHistory = []
        gpuHistory = []
        snapshot = MonitorSnapshot(cpuSampling: true, networkSampling: true)
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: 2, leeway: .milliseconds(300))
        source.setEventHandler { [weak self] in self?.sample(session) }
        timer = source; source.resume()
    }
    private func sample(_ session: SamplingSession) {
        let sample = it_system_sample()
        let now = ProcessInfo.processInfo.systemUptime
        var result = MonitorSnapshot()
        session.updateCPU(sample, &result)
        result.memoryUsed = sample.memory_used; result.memoryTotal = sample.memory_total; result.swap = sample.swap_used
        result.memoryAvailable = sample.memory_valid == 1 && sample.memory_total > 0
        let graphics = GPUReader.read()
        result.gpu = graphics.map(\.value).max()
        result.gpuDevices = graphics.map { "\($0.name)：\(MetricFormatting.percent($0.value))" }
        if let disk = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            result.diskFree = (disk[.systemFreeSize] as? NSNumber)?.uint64Value
            result.diskTotal = (disk[.systemSize] as? NSNumber)?.uint64Value ?? 0
        }
        result.uptime = now
        let network = Self.networkInterfaces()
        result.localAddresses = network.addresses
        if let rates = session.network.update(network.counters, at: now) {
            result.networkAvailable = true
            result.download = rates.download
            result.upload = rates.upload
        } else {
            result.networkSampling = !network.counters.isEmpty
        }
        let sensors = session.sensorReading(it_sensor_sample)
        result.cpuTemperature = sensors.cpu_temperature.isFinite ? sensors.cpu_temperature : nil
        result.cpuTemperatureIsCoreMaximum = sensors.cpu_core_max == 1
        result.batteryTemperature = sensors.battery_temperature.isFinite ? sensors.battery_temperature : nil
        result.fan = sensors.fan_rpm.isFinite && sensors.fan_rpm >= 0 ? sensors.fan_rpm : nil
        result.fan2 = sensors.second_fan_rpm.isFinite && sensors.second_fan_rpm >= 0 ? sensors.second_fan_rpm : nil
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                if let current = description[kIOPSCurrentCapacityKey] as? Double, let max = description[kIOPSMaxCapacityKey] as? Double, max > 0 {
                    result.battery = current / max * 100
                }
                result.charging = description[kIOPSIsChargingKey] as? Bool ?? false
            }
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Double? { (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue }
            if let cycles = value("CycleCount") { result.batteryCycles = Int(cycles) }
            if let maximum = value("AppleRawMaxCapacity") ?? value("MaxCapacity"), let design = value("DesignCapacity"), maximum > 100, design > 100 {
                result.batteryHealth = min(100, maximum / design * 100)
            }
        }
        DispatchQueue.main.async { [weak self] in self?.publish(result, from: session) }
    }
    func publish(_ result: MonitorSnapshot, from session: SamplingSession) {
        guard activeSession === session, enabled else { return }
        snapshot = result
        if let cpu = result.cpu { cpuHistory.append(cpu); cpuHistory = Array(cpuHistory.suffix(60)) }
        if let memory = result.memoryPercent { memoryHistory.append(memory); memoryHistory = Array(memoryHistory.suffix(60)) }
        if let gpu = result.gpu { gpuHistory.append(gpu); gpuHistory = Array(gpuHistory.suffix(60)) }
    }
    private static func networkInterfaces() -> (addresses: [MonitorSnapshot.LocalAddress], counters: [String: NetworkBaseline.Counters]) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return ([], [:]) }
        defer { freeifaddrs(list) }
        var counters: [String: NetworkBaseline.Counters] = [:]
        var addresses = Set<MonitorSnapshot.LocalAddress>()
        var next = list
        while let item = next {
            let entry = item.pointee; next = entry.ifa_next
            guard let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            if address.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data {
                let stats = data.assumingMemoryBound(to: if_data.self).pointee
                counters[name] = (UInt64(stats.ifi_ibytes), UInt64(stats.ifi_obytes))
            }
            guard address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                addresses.insert(.init(interface: name, ip: String(cString: buffer)))
            }
        }
        return (addresses.sorted { ($0.interface, $0.ip) < ($1.interface, $1.ip) }, counters)
    }
}

private enum GPUReader {
    struct Reading { let name: String; let value: Double }
    static func read() -> [Reading] {
        // IORegistry reads only: no Metal device creation or driver/control requests.
        // These PerformanceStatistics keys depend on the GPU driver, and may be absent.
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var readings: [Reading] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let stats = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let value = GPUStatistics.utilization(stats.compactMapValues { ($0 as? NSNumber)?.doubleValue }) else { continue }
            let driver = IORegistryEntryCreateCFProperty(entry, "IOClass" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String ?? ""
            let name = driver.localizedCaseInsensitiveContains("intel") ? "Intel GPU"
                : driver.localizedCaseInsensitiveContains("amd") ? "AMD GPU"
                : driver.localizedCaseInsensitiveContains("nv") ? "NVIDIA GPU" : "GPU"
            readings.append(Reading(name: name, value: value))
        }
        return readings
    }
}
