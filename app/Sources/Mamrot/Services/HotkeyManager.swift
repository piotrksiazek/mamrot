import AppKit
import Carbon
import Foundation

final class HotkeyManager {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private enum RecordingTrigger {
        case idle
        case pressedHolding(startTime: Date)
        case toggledOn
    }

    private var triggerState: RecordingTrigger = .idle
    private var isProcessingActive = false
    private let holdThreshold: TimeInterval = 0.35

    var onStartRecording: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onCancel: (() -> Void)?

    var isRunning: Bool {
        eventTap != nil
    }

    func setProcessingActive(_ active: Bool) {
        isProcessingActive = active
    }

    func resetToIdle() {
        triggerState = .idle
    }

    @discardableResult
    func start() -> Bool {
        stop()

        let mask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo = userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
                return manager.handleEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        triggerState = .idle
    }

    deinit {
        stop()
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let hasOption = flags.contains(.maskAlternate)
        let hasOtherModifiers = flags.contains(.maskCommand) || flags.contains(.maskControl)

        let isSpace = keyCode == 49
        let isEscape = keyCode == 53

        // 1. Escape anuluje aktywne nagrywanie lub przetwarzanie
        if type == .keyDown && isEscape {
            switch triggerState {
            case .pressedHolding, .toggledOn:
                triggerState = .idle
                DispatchQueue.main.async { [weak self] in
                    self?.onCancel?()
                }
                return nil
            case .idle:
                if isProcessingActive {
                    DispatchQueue.main.async { [weak self] in
                        self?.onCancel?()
                    }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // 2. Wciśnięcie Option + Spacja
        if type == .keyDown && isSpace && hasOption && !hasOtherModifiers {
            if isAutoRepeat {
                // Pochłaniamy powtarzające się wciśnięcia podczas przytrzymania
                return nil
            }
            if isProcessingActive {
                return nil
            }

            switch triggerState {
            case .idle:
                triggerState = .pressedHolding(startTime: Date())
                DispatchQueue.main.async { [weak self] in
                    self?.onStartRecording?()
                }
                return nil
            case .toggledOn:
                triggerState = .idle
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
                return nil
            case .pressedHolding:
                return nil
            }
        }

        // 3. Puszczenie Spacji podczas przytrzymania Option + Spacja
        if type == .keyUp && isSpace {
            if case .pressedHolding(let startTime) = triggerState {
                let elapsed = Date().timeIntervalSince(startTime)
                if elapsed < holdThreshold {
                    // Krótkie kliknięcie -> przejdź w tryb kliknij-i-mów (toggle)
                    triggerState = .toggledOn
                } else {
                    // Przytrzymanie -> puścił klawisz, więc kończymy nagrywanie
                    triggerState = .idle
                    DispatchQueue.main.async { [weak self] in
                        self?.onStopRecording?()
                    }
                }
                return nil
            }
        }

        // 4. Puszczenie samego klawisza Option przed puszczeniem Spacji
        if type == .flagsChanged && !hasOption {
            if case .pressedHolding(let startTime) = triggerState {
                let elapsed = Date().timeIntervalSince(startTime)
                if elapsed < holdThreshold {
                    triggerState = .toggledOn
                } else {
                    triggerState = .idle
                    DispatchQueue.main.async { [weak self] in
                        self?.onStopRecording?()
                    }
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }
}
