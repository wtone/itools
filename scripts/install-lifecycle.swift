import AppKit

func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

guard CommandLine.arguments.count == 3 else { fail("需要指定操作及 iTools 应用路径。") }
let path = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true).standardizedFileURL
let identifier = "app.itools.mac"

func copies() -> [NSRunningApplication] {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    guard running.allSatisfy({ $0.bundleURL?.standardizedFileURL == path }) else {
        fail("检测到另一个位置的 iTools，请先退出该副本。")
    }
    return running
}

func wait(_ operation: () -> Bool) {
    let deadline = Date().addingTimeInterval(15)
    while !operation() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
}

switch CommandLine.arguments[1] {
case "quit":
    let running = copies()
    for app in running {
        guard app.terminate() else { fail("iTools 未接受正常退出请求，请先结束当前操作。") }
    }
    wait { running.allSatisfy(\.isTerminated) }
    guard running.allSatisfy(\.isTerminated), copies().isEmpty else {
        fail("iTools 仍在运行，未强制退出。")
    }
    print(running.isEmpty ? "stopped" : "running")
case "launch":
    guard Bundle(url: path)?.bundleIdentifier == identifier else { fail("应用标识不匹配。") }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = [path.path]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { fail("无法启动 iTools。") }
    wait { copies().first?.isFinishedLaunching == true }
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    let active = copies()
    guard active.count == 1, let app = active.first, app.isFinishedLaunching, !app.isTerminated else {
        fail("未能确认 iTools 已正常启动。")
    }
    print("iTools 已启动，PID \(app.processIdentifier) · \(path.path)")
default:
    fail("未知安装操作。")
}
