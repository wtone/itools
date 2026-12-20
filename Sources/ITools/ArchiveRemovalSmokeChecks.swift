import AppKit
import IToolsCore

enum ArchiveRemovalSmokeChecks {
    static func run() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        let presenter = NoticeCenter.shared.errorPresenter
        defer {
            NoticeCenter.shared.errorPresenter = presenter
            try? manager.removeItem(at: root)
        }
        func check(_ name: String, direct: Bool = true, preset: String? = nil, approve: Bool, change: Bool = false,
                   prompts: Int, moved: Bool) throws {
            let service = FileService()
            service.finderDirect = direct
            service.recycleHandler = { sources, completion in
                NativeFileSmokeChecks.recycleFixtures(sources, in: root, completion: completion)
            }
            let original = Data(name.utf8), edited = Data("edited during confirmation".utf8)
            let file = try FileOperations.create(in: root, name: name + ".txt", data: original)
            let archive = root.appendingPathComponent(name + ".zip")
            service.selection = [file]
            let initial = try FileSnapshot.capture([file])
            try ArchiveEngine.create([file], at: archive, executable: service.archiveExecutable, options: .init())
            var notice: String?, reviewed = 0
            NoticeCenter.shared.errorPresenter = { notice = $0 }
            service.recycleArchivedSources([file], initial: initial, preset: preset) {
                reviewed += 1
                if change { try? edited.write(to: file) }
                return approve
            }
            let deadline = Date().addingTimeInterval(5)
            while (service.working || (change && notice == nil)) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            guard !service.working, reviewed == prompts, AdvancedFiles.exists(archive),
                  change ? notice?.contains("原件已改变") == true : notice == nil else {
                throw UserFacingError("Smoke: archive confirmation or change check failed for " + name)
            }
            if moved {
                guard !AdvancedFiles.exists(file), let copy = service.recycledFiles[file], try Data(contentsOf: copy) == original else {
                    throw UserFacingError("Smoke: approved archive did not move the reviewed fixture for " + name)
                }
            } else {
                guard service.recycledFiles.isEmpty, try Data(contentsOf: file) == (change ? edited : original) else {
                    throw UserFacingError("Smoke: cancelled or changed archive source was not preserved for " + name)
                }
            }
        }
        try check("finder-cancel", approve: false, prompts: 1, moved: false)
        try check("finder-changed", approve: true, change: true, prompts: 1, moved: false)
        try check("finder-approve", approve: true, prompts: 1, moved: true)
        try check("finder-preset", preset: "zip-trash", approve: false, prompts: 0, moved: true)
        try check("main-preset", direct: false, preset: "zip-trash", approve: false, prompts: 1, moved: false)
        print("PASS: verified Finder custom archive waits for confirmation and rechecks changes; direct trash preset and main-window confirmation preserved")
    }
}
