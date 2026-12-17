import AppKit

enum QueuePasteTarget {
    static func isReadOnly(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.12)
        func attribute(_ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(field, name as CFString, &value) == .success ? value : nil
        }
        func settable(_ name: String) -> Bool? {
            var flag = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(field, name as CFString, &flag) == .success ? flag.boolValue : nil
        }
        // Ask only about capabilities. Never request the contents of the target field.
        return isReadOnly(role: attribute(kAXRoleAttribute) as? String,
                          enabled: attribute(kAXEnabledAttribute) as? Bool,
                          editable: attribute("AXEditable") as? Bool,
                          valueSettable: settable(kAXValueAttribute),
                          selectionSettable: settable(kAXSelectedTextAttribute))
    }

    static func isReadOnly(role: String?, enabled: Bool?, editable: Bool?,
                           valueSettable: Bool?, selectionSettable: Bool?) -> Bool {
        if enabled == false || role == kAXStaticTextRole { return true }
        if let editable { return !editable }
        guard role == kAXTextFieldRole || role == kAXTextAreaRole else { return false }
        return valueSettable == false && selectionSettable == false
    }
}
