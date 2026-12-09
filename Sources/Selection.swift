import AppKit
import ApplicationServices

struct SelectedPassage {
    let text: String
    let anchor: CGPoint

    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 3000 else { return nil }
        return trimmed
    }
}

@MainActor
enum SelectionReader {
    static func selection(from start: CGPoint, to end: CGPoint, in app: NSRunningApplication) -> SelectedPassage? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.12)

        let atEnd = ancestors(of: element(at: end, in: axApp))
        let atStart = start == end ? atEnd : ancestors(of: element(at: start, in: axApp))
        let nearby = atEnd.isEmpty && atStart.isEmpty
            ? ancestors(of: elementAttribute(kAXFocusedUIElementAttribute, of: axApp))
            : atEnd + atStart
        var checked: Set<AXUIElement> = []
        let candidates = nearby.filter { checked.insert($0).inserted }
        guard !candidates.contains(where: isEditor) else { return nil }

        for candidate in candidates {
            if let text = selectionText(of: candidate) {
                return SelectedPassage(text: text, anchor: end)
            }
        }
        return nil
    }

    private static func ancestors(of element: AXUIElement?) -> [AXUIElement] {
        var elements: [AXUIElement] = []
        var current = element
        for _ in 0..<12 {
            guard let node = current, !elements.contains(node) else { break }
            elements.append(node)
            current = elementAttribute(kAXParentAttribute, of: node)
        }
        return elements
    }

    private static func isEditor(_ element: AXUIElement) -> Bool {
        if value("AXEditable", of: element) as? Bool == true { return true }
        guard let role = value(kAXRoleAttribute, of: element) as? String else { return false }
        if role == kAXTextFieldRole || role == kAXComboBoxRole { return true }
        if role == kAXTextAreaRole {
            var settable = DarwinBoolean(false)
            let result = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
            return result == .success ? settable.boolValue : value("AXEditable", of: element) as? Bool != false
        }
        return false
    }

    private static func selectionText(of element: AXUIElement) -> String? {
        if let selected = value(kAXSelectedTextAttribute, of: element) as? String,
           let text = SelectedPassage.normalized(selected) {
            return text
        }
        if let object = value(kAXSelectedTextRangeAttribute, of: element),
           CFGetTypeID(object) == AXValueGetTypeID() {
            let axRange = unsafeBitCast(object, to: AXValue.self)
            var range = CFRange()
            if AXValueGetValue(axRange, .cfRange, &range), (1...12000).contains(range.length),
               let text = parameterizedText(kAXStringForRangeParameterizedAttribute, argument: object, of: element) {
                return text
            }
        }

        // Some web views expose a text-marker range on the page rather than a character range.
        if let marker = value("AXSelectedTextMarkerRange", of: element) {
            return parameterizedText("AXStringForTextMarkerRange", argument: marker, of: element)
        }
        return nil
    }

    private static func parameterizedText(_ key: String, argument: CFTypeRef, of element: AXUIElement) -> String? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, key as CFString, argument, &result) == .success,
              let text = result as? String else { return nil }
        return SelectedPassage.normalized(text)
    }

    private static func element(at point: CGPoint, in app: AXUIElement) -> AXUIElement? {
        guard let height = NSScreen.screens.first?.frame.maxY else { return nil }
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(height - point.y), &result) == .success else {
            return nil
        }
        return result
    }

    private static func value(_ key: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func elementAttribute(_ key: String, of element: AXUIElement) -> AXUIElement? {
        guard let object = value(key, of: element), CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(object, to: AXUIElement.self)
    }
}
