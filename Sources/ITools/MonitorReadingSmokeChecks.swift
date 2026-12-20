import AppKit
import SwiftUI
import IToolsCore

enum MonitorReadingSmokeChecks {
    static func run(destination: URL) throws {
        let suite = "itools.monitor.readings." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = MonitorService(defaults: defaults)
        let page = MonitorPage(service: monitor, menuPreferences: MenuBarPreferences(defaults: defaults, persistChanges: false))
        let cards = QuickStatusCards(monitor: monitor, navigate: { _ in })
        func reading(_ metric: MenuBarMetric) -> String {
            MenuBarReading.make(metric, snapshot: monitor.snapshot, running: monitor.enabled).top
        }
        for sample in [MonitorSnapshot(), MonitorSnapshot(memoryTotal: 100, diskTotal: 100),
                       MonitorSnapshot(memoryAvailable: true, diskFree: 0)] {
            monitor.snapshot = sample
            guard [page.memoryValue, cards.memoryValue, reading(.memory),
                   page.diskValue, cards.diskValue, reading(.disk)].allSatisfy({ $0 == "不可用" }) else {
                throw UserFacingError("Smoke: unavailable memory or disk reported as zero")
            }
        }
        monitor.snapshot = MonitorSnapshot(memoryTotal: 100, memoryAvailable: true, diskFree: 0, diskTotal: 100, fan: 0)
        guard page.memoryValue == "0.0%", cards.memoryValue == "0%", reading(.memory) == "0%",
              page.diskValue == "0 B", cards.diskValue == "100%", reading(.disk) == "100%", reading(.fan) == "0" else {
            throw UserFacingError("Smoke: full disk or valid zero memory / fan lost")
        }
        print("PASS: memory and disk distinguish unavailable readings from zero across monitor page, menu and quick cards")

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func copy(_ text: String) -> Bool {
            board.clearContents()
            return board.setString(text, forType: .string)
        }
        let first = MonitorSnapshot.LocalAddress(interface: "en0", ip: "192.0.2.6")
        let second = MonitorSnapshot.LocalAddress(interface: "en5", ip: "198.51.100.8")
        monitor.snapshot.localAddresses = [first, second]
        guard cards.addresses.map(\.label) == ["en0 · 192.0.2.6", "en5 · 198.51.100.8"] else {
            throw UserFacingError("Smoke: IP menu lacks interface labels")
        }
        for address in cards.addresses {
            guard cards.copyAddress(address, using: copy), board.string(forType: .string) == address.ip else {
                throw UserFacingError("Smoke: wrong IP copied for selected interface")
            }
        }
        try ShortcutSmokeChecks.export(cards.padding(12), size: NSSize(width: 390, height: 380),
                                       name: "monitor-multiple-ip", destination: destination)
        let version = board.changeCount
        monitor.snapshot.localAddresses = [first]
        guard cards.addresses == [first], !cards.copyAddress(second, using: copy), board.changeCount == version,
              cards.copyAddress(first, using: copy), board.string(forType: .string) == first.ip else {
            throw UserFacingError("Smoke: disconnected IP remained selectable or single IP stopped copying")
        }
        monitor.enabled = false
        guard cards.addresses.isEmpty, !cards.copyAddress(first, using: copy) else {
            throw UserFacingError("Smoke: paused monitor copied old IP")
        }
        print("PASS: two interface labels, individual IP copy, stale rejection and single-address copy on a private pasteboard")
    }
}
