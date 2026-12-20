import AppKit
import IToolsCore
import SwiftUI

enum MenuBarRenderingSmokeChecks {
    static func verifyMetricReordering(destination: URL) throws {
        let suite = "itools.monitor.order." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarPreferences(defaults: defaults)
        let monitor = MonitorService(defaults: defaults)
        for metric in [MenuBarMetric.cpu, .memory, .network] { preferences.set(metric, enabled: true) }
        var announcements = [String]()
        let preview = MenuBarMetricPreview(preferences: preferences, metric: .network,
            reading: .make(.network, snapshot: monitor.snapshot, running: true),
            announce: { announcements.append($0) })
        preview.moveCommand(.right)
        preview.moveCommand(.left)
        preview.moveCommand(.left)
        preview.moveCommand(.left)
        let wanted: [MenuBarMetric] = [.network, .cpu, .memory]
        guard preferences.visibleMetrics == wanted,
              announcements == ["网速，第 2 项，共 3 项", "网速，第 1 项，共 3 项"] else {
            throw UserFacingError("Smoke: keyboard movement did not skip hidden metrics, announce positions or stop at boundaries")
        }
        preview.adjust(.increment)
        guard preferences.visibleMetrics == [.cpu, .network, .memory], announcements.last == "网速，第 2 项，共 3 项" else {
            throw UserFacingError("Smoke: accessibility increment did not move the metric later")
        }
        preview.adjust(.decrement)
        preferences.set(.network, enabled: false)
        preview.adjust(.increment)
        let restarted = MenuBarPreferences(defaults: defaults)
        guard restarted.visibleMetrics == [.cpu, .memory], announcements.count == 4 else {
            throw UserFacingError("Smoke: hidden metric was movable or its setting failed to reload")
        }
        restarted.set(.network, enabled: true)
        guard restarted.visibleMetrics == wanted, MenuBarPreferences(defaults: defaults).visibleMetrics == wanted else {
            throw UserFacingError("Smoke: toggling or relaunch changed the adjusted metric order")
        }
        try ShortcutSmokeChecks.export(MenuBarSettingsView(preferences: restarted, monitor: monitor),
                                       size: NSSize(width: 670, height: 640), name: "menu-metric-order", destination: destination)
        print("PASS: keyboard and accessibility move visible metrics, announce positions, respect edges and retain order across toggles and reload")
    }

    static func verifySampling(destination: URL) throws {
        let suite = "itools.monitor.display." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = MonitorService(defaults: defaults)
        let preferences = MenuBarPreferences(defaults: defaults, persistChanges: false)
        let page = MonitorPage(service: monitor, menuPreferences: preferences)
        func check(_ expected: String) throws {
            let snapshot = monitor.snapshot
            for metric in [MenuBarMetric.cpu, .network] {
                let reading = MenuBarReading.make(metric, snapshot: snapshot, running: monitor.enabled)
                let width = MenuBarMonitor.imageWidth(for: metric)
                let image = MenuBarMonitor.image(for: reading, width: width, metric: metric)
                guard reading.top == expected, reading.bottom == metric.label,
                      reading.tooltip.contains(monitor.enabled ? expected : "监控已暂停"),
                      image.size.width == width, image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil else {
                    throw UserFacingError("Smoke: wrong \(metric.title) menu bar state for \(expected)")
                }
            }
        }
        for sampling in [true, false] {
            let expected = sampling ? "采样中" : "不可用"
            monitor.snapshot = MonitorSnapshot(cpuSampling: sampling, networkSampling: sampling)
            try check(expected)
            guard page.cpuValue == expected, page.rate(0) == expected,
                  monitor.snapshot.cpuReading == expected, monitor.snapshot.networkStatus == expected else {
                throw UserFacingError("Smoke: CPU and network waiting or unavailable states diverged")
            }
            let host = NSHostingView(rootView: QuickStatusCards(monitor: monitor, navigate: { _ in })
                .padding(12).frame(width: 390, height: 380).background(InterfaceStyle.canvas))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 390, height: 380),
                                  styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw UserFacingError("Smoke: monitor cards did not render") }
            host.cacheDisplay(in: host.bounds, to: rep)
            let name = sampling ? "monitor-sampling.png" : "monitor-unavailable.png"
            try rep.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
        }
        var valid = MonitorSnapshot()
        valid.cpu = 25; valid.networkAvailable = true; valid.download = 1_000_000
        monitor.snapshot = valid
        let network = MenuBarReading.make(.network, snapshot: valid, running: true)
        guard network.top == "↑ 0 B/s", network.bottom == "↓ 1.0 MB/s", valid.networkStatus == nil,
              MenuBarReading.make(.cpu, snapshot: valid, running: true).top == "25%" else {
            throw UserFacingError("Smoke: valid CPU, zero upload or live download mislabeled")
        }
        monitor.enabled = false
        try check("—")
        guard page.cpuValue == "25.0%", page.rate(valid.download) == "1.0 MB/s" else {
            throw UserFacingError("Smoke: paused monitor page lost its last readings")
        }
        monitor.snapshot = MonitorSnapshot(cpuSampling: true, networkSampling: true)
        guard page.cpuValue == "—", page.rate(0) == "—" else {
            throw UserFacingError("Smoke: paused monitor still reported sampling")
        }
        print("PASS: monitor page, quick cards and menu bar distinguish sampling, unavailable, zero traffic and paused last readings")
    }

    static func run(destination: URL) throws {
        func firstInk(_ bitmap: NSBitmapImageRep, rows: Range<Int>) -> Int? {
            for x in 0..<bitmap.pixelsWide {
                if rows.contains(where: { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.3 }) { return x }
            }
            return nil
        }
        let centered = MenuBarMonitor.image(for: MenuBarReading(top: "↑ 0 B/s", bottom: "↓ 999 MB/s", tooltip: ""), width: MenuBarMonitor.imageWidth(for: .network), metric: .network, leftAligned: false)
        guard let cg = centered.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw UserFacingError("Smoke: centered comparison missing") }
        let comparison = NSBitmapImageRep(cgImage: cg)
        guard let a = firstInk(comparison, rows: 0..<(cg.height / 2)), let b = firstInk(comparison, rows: (cg.height / 2)..<cg.height), abs(a - b) > 1 else {
            throw UserFacingError("Smoke: pixel regression does not distinguish centered from left-aligned rows")
        }
        for (index, pair) in [("↑ 0 B/s", "↓ 999 MB/s"), ("↑ 7.1 KB/s", "↓ 18 KB/s"), ("↑ 999 GB/s", "↓ 1.0 KB/s")].enumerated() {
            let reading = MenuBarReading(top: pair.0, bottom: pair.1, tooltip: "")
            let image = MenuBarMonitor.image(for: reading, width: MenuBarMonitor.imageWidth(for: .network), metric: .network)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw UserFacingError("Smoke: network render missing") }
            let bitmap = NSBitmapImageRep(cgImage: cg), middle = cg.height / 2
            guard let first = firstInk(bitmap, rows: 0..<middle), let second = firstInk(bitmap, rows: middle..<cg.height),
                  abs(first - second) <= 1, first <= 3 else {
                throw UserFacingError("Smoke: upload/download are not left aligned at a stable origin")
            }
            if index == 1, let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: destination.appendingPathComponent("network-left-aligned.png"))
            }
        }
        var snapshot = MonitorSnapshot(); snapshot.cpu = 13; snapshot.memoryAvailable = true
        snapshot.memoryUsed = 79; snapshot.memoryTotal = 100; snapshot.gpu = 2
        snapshot.diskFree = 82; snapshot.diskTotal = 100; snapshot.networkAvailable = true
        snapshot.upload = 7100; snapshot.download = 18000; snapshot.cpuTemperature = 48.7
        snapshot.cpuTemperatureIsCoreMaximum = true; snapshot.fan = 0; snapshot.fan2 = 0
        let metrics: [MenuBarMetric] = [.cpu, .memory, .gpu, .disk, .network]
        let width = metrics.reduce(CGFloat(0)) { $0 + MenuBarMonitor.imageWidth(for: $1) } + CGFloat(metrics.count - 1) * MenuBarMonitor.metricGap
        guard width + 16 <= 202 else { throw UserFacingError("Smoke: common menu-bar metrics exceed compact width budget") }
        let preview = NSImage(size: NSSize(width: width + 16, height: 34))
        preview.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width + 16, height: 34).fill()
        var x: CGFloat = 8
        for metric in metrics {
            let image = MenuBarMonitor.image(for: .make(metric, snapshot: snapshot, running: true), width: MenuBarMonitor.imageWidth(for: metric), metric: metric)
            image.draw(in: NSRect(x: x, y: 6, width: image.size.width, height: 22)); x += image.size.width + MenuBarMonitor.metricGap
        }
        preview.unlockFocus()
        guard let png = preview.png else { throw UserFacingError("Smoke: compact preview missing") }
        try png.write(to: destination.appendingPathComponent("menu-bar-compact.png"))
        guard MenuBarReading.make(.fan, snapshot: snapshot, running: true).top == "0",
              MenuBarReading.make(.temperature, snapshot: snapshot, running: true).top == "49°" else {
            throw UserFacingError("Smoke: real zero RPM or temperature incorrectly shown as unavailable")
        }
        print("PASS: compact grouped column gaps, no toolbox with enabled readings; network rows share a left origin across rate widths; real zero RPM and temperature rendered")
    }
}
