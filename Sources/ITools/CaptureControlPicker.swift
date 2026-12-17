import AppKit
import ApplicationServices
import IToolsCore

/// Hit-test the owning application, since the system-wide AX hit would find our own overlay.
struct CaptureControlPicker {
    let windows: [ScrollingCaptureController.CaptureWindowTarget]
    let primaryTop: CGFloat

    func control(at local: CGPoint, display: CaptureDisplayGeometry) -> CGRect? {
        let point = CGPoint(x: display.frame.minX + local.x, y: primaryTop - display.frame.minY - local.y)
        guard let target = windows.first(where: { $0.bounds.contains(point) }) else { return nil }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return nil }
        // Oversized text views may describe the entire document. Select their visible scroll area.
        for _ in 0..<6 {
            AXUIElementSetMessagingTimeout(element, 0.12)
            guard let role = attribute(kAXRoleAttribute, of: element) as? String,
                  role != kAXWindowRole, role != kAXApplicationRole else { return nil }
            if let rect = frame(of: element), rect.contains(point), rect.width >= 8, rect.height >= 8,
               rect.width <= target.bounds.width + 1, rect.height <= target.bounds.height + 1,
               role != kAXGroupRole || rect.height < target.bounds.height - 40 {
                let clipped = rect.intersection(target.bounds)
                let global = CGRect(x: clipped.minX, y: primaryTop - clipped.maxY, width: clipped.width, height: clipped.height)
                return display.localPoints(fromGlobal: global)
            }
            guard let parent = attribute(kAXParentAttribute, of: element),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = parent as! AXUIElement
        }
        return nil
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var position = CGPoint.zero, size = CGSize.zero
        guard let p = attribute(kAXPositionAttribute, of: element), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(kAXSizeAttribute, of: element), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &position), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}
