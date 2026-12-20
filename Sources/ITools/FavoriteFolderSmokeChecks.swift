import Foundation

enum FavoriteFolderSmokeChecks {
    static func run() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = "folders-\(UUID().uuidString).json"
        let store = FavoriteFolderStore(name: name)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: Storage.url(name))
            try? manager.removeItem(at: Storage.url(name + ".lock"))
        }
        let folders = ["A", "B", "C"].map { root.appendingPathComponent($0, isDirectory: true) }
        for folder in folders { try manager.createDirectory(at: folder, withIntermediateDirectories: false) }
        let a = folders[0], b = folders[1], c = folders[2]
        let file = b.appendingPathComponent("test.txt")
        try Data("fixture".utf8).write(to: file)
        let main = FileService(favoriteStore: store)
        main.updateFavorites(adding: [a])
        let worker = FileService(favoriteStore: store)
        worker.finderDirect = true
        worker.selection = [b, file]
        worker.performAction("favorite")
        guard main.favorites == [a], worker.favorites == [a, b] else {
            throw UserFacingError("Smoke: Finder did not add a directory and its file as one favorite")
        }
        main.updateFavorites(adding: [c])
        guard main.favorites == folders, FileService(favoriteStore: store).favorites == folders else {
            throw UserFacingError("Smoke: stale main favorites lost a Finder addition")
        }
        main.removeFavorite(b)
        worker.performAction("favorite")
        guard main.refreshFavorites(), main.favorites == [a, c, b] else {
            throw UserFacingError("Smoke: stale Finder list suppressed a re-add or activation missed it")
        }
        worker.removeFavorite(b)
        main.updateFavorites(adding: [b])
        guard try store.read() == [a, c, b] else { throw UserFacingError("Smoke: stale main re-add was ignored") }

        let previous = NoticeCenter.shared.errorPresenter
        defer { NoticeCenter.shared.errorPresenter = previous }
        var failure = ""
        NoticeCenter.shared.errorPresenter = { failure = $0 }
        let failing = FileService(favoriteStore: FavoriteFolderStore(name: name) { _, _ in throw CocoaError(.fileWriteNoPermission) })
        failing.removeFavorite(a)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard failure.contains("未更新"), failing.favorites == [a, c, b], try store.read() == failing.favorites else {
            throw UserFacingError("Smoke: failed favorite update appeared in the UI or changed the file")
        }
        let additions = (1...8).map { root.appendingPathComponent("concurrent-\($0)", isDirectory: true) }
        DispatchQueue.concurrentPerform(iterations: additions.count) { index in
            _ = try? FavoriteFolderStore(name: name).update(adding: [additions[index]])
        }
        let saved = try store.read()
        guard saved.prefix(3) == [a, c, b], Set(saved.dropFirst(3)) == Set(additions) else {
            throw UserFacingError("Smoke: concurrent favorite additions lost paths")
        }
        print("PASS: independent main and Finder favorites merge, repeated remove/add, refresh, reload, failed save and eight simultaneous writers")
    }
}
