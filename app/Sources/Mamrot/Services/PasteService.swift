import AppKit
import ApplicationServices
import Foundation

enum PasteService {
    static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Zawsze kopiuje tekst do schowka. Jeśli wykryje aktywne pole tekstowe z kursorem
    /// (lub wyłączono inteligentne wykrywanie), wkleja też tekst w miejsce kursora.
    /// Zwraca true, jeśli wykonano wklejenie; false, jeśli tylko skopiowano do schowka.
    @discardableResult
    static func copyAndPasteIfPossible(_ text: String, smartCursorDetection: Bool) -> Bool {
        copyToClipboard(text)

        guard hasAccessibilityPermission else {
            return false
        }

        if smartCursorDetection && !isTextCursorFocused() {
            return false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            simulateCommandV()
        }
        return true
    }

    static func isTextCursorFocused() -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            return false
        }
        // Nie wklejaj do samego siebie, chyba że otwarte jest okno edycji Mamrota
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)

        // Włącz tryb dostępności dla aplikacji Chromium/Electron (np. T3 Code, VS Code, Slack, Chrome)
        _ = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var focusedRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )

        if status == .success, let focusedRef = focusedRef {
            let element = focusedRef as! AXUIElement
            if isEditableElement(element) {
                return true
            }
        }

        // Terminale nie zawsze raportują standardową rolę pola tekstowego, gdy kursor stoi w wierszu poleceń
        if let bundleId = frontApp.bundleIdentifier {
            let terminalBundleIds: Set<String> = [
                "com.apple.Terminal",
                "com.googlecode.iterm2",
                "com.mitchellh.ghostty",
                "dev.warp.Warp-Stable",
                "net.kovidgoyal.kitty",
                "org.alacritty"
            ]
            if terminalBundleIds.contains(bundleId) {
                var focusedWindow: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success {
                    return true
                }
            }
        }

        return false
    }

    private static func isEditableElement(_ element: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""

        let textRoles: Set<String> = [
            kAXTextFieldRole as String,
            kAXTextAreaRole as String,
            kAXComboBoxRole as String,
            "AXSearchField"
        ]
        if textRoles.contains(role) {
            return true
        }

        // Sprawdź, czy element zgłasza aktywny zakres kursora tekstowego (działa świetnie w przeglądarkach i Electronie)
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           rangeRef != nil {
            // Upewnij się, że to nie jest wyłącznie statyczny napis tylko do odczytu
            if role != (kAXStaticTextRole as String) {
                return true
            }
            var editableRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editableRef) == .success,
               let editable = editableRef as? Bool, editable {
                return true
            }
        }

        var editableRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editableRef) == .success,
           let editable = editableRef as? Bool, editable {
            return true
        }

        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
           settable.boolValue {
            let nonTextValueRoles: Set<String> = [
                kAXSliderRole as String,
                kAXCheckBoxRole as String,
                kAXRadioButtonRole as String,
                kAXScrollBarRole as String,
                kAXSplitterRole as String,
                "AXSwitch"
            ]
            if !nonTextValueRoles.contains(role) {
                return true
            }
        }

        return false
    }

    private static func simulateCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKeyCode: CGKeyCode = 9 // Klawisz 'V'

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
