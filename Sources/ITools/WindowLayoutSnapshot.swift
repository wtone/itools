import AppKit

enum WindowLayoutSnapshot {
    static func image(pid: pid_t, frame: CGRect, title: String?) -> CGImage? {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]],
              let id = windowID(pid: pid, frame: frame, title: title, windows: windows) else { return nil }
        return CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .nominalResolution])
    }

    static func windowID(pid: pid_t, frame: CGRect, title: String?, windows: [[String: Any]]) -> CGWindowID? {
        guard pid > 0, !frame.isEmpty else { return nil }
        var matches = windows.filter { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let raw = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return false }
            return bounds == frame
        }
        // Resolve the target before checking sharing. A protected window may cover an identical sibling.
        if matches.count > 1 {
            guard let title, !title.isEmpty else { return nil }
            matches = matches.filter { $0[kCGWindowName as String] as? String == title }
        }
        guard matches.count == 1, let window = matches.first,
              let sharing = window[kCGWindowSharingState as String] as? UInt32,
              sharing == CGWindowSharingType.readOnly.rawValue || sharing == CGWindowSharingType.readWrite.rawValue,
              (window[kCGWindowAlpha as String] as? Double ?? 0) > 0,
              let id = window[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID else { return nil }
        if let title, !title.isEmpty, let name = window[kCGWindowName as String] as? String,
           !name.isEmpty, name != title { return nil }
        return id
    }
}
