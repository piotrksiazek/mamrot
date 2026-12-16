import AppKit
import Carbon
import Foundation

final class HotkeyManager {
    private let stateLock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?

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
        stateLock.lock()
        defer { stateLock.unlock() }
        return eventTap != nil
    }

    func setProcessingActive(_ active: Bool) {
        stateLock.lock()
        isProcessingActive = active
        stateLock.unlock()
    }

    func resetToIdle() {
        stateLock.lock()
        triggerState = .idle
        stateLock.unlock()
    }

    /// Uruchamia globalny nasłuch klawiatury na dedykowanym wątku z własnym CFRunLoop,
    /// dzięki czemu klawiatura w całym macOS nigdy nie czeka na główny wątek interfejsu aplikacji.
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
        stateLock.lock()
        self.eventTap = tap
        self.runLoopSource = source
        stateLock.unlock()

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            if let source = source {
                CFRunLoopAddSource(rl, source, .commonModes)
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            self?.stateLock.lock()
            self?.tapRunLoop = rl
            self?.stateLock.unlock()
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "app.mamrot.hotkey"
        thread.qualityOfService = .userInteractive
        self.tapThread = thread
        thread.start()
        _ = ready.wait(timeout: .now() + 1.0)
        return true
    }

    func stop() {
        stateLock.lock()
        let tap = eventTap
        let source = runLoopSource
        let rl = tapRunLoop
        eventTap = nil
        runLoopSource = nil
        tapRunLoop = nil
        tapThread = nil
        triggerState = .idle
        stateLock.unlock()

        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let rl = rl {
            if let source = source {
                CFRunLoopRemoveSource(rl, source, .commonModes)
            }
            CFRunLoopStop(rl)
        }
    }

    deinit {
        stop()
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.lock()
            let tap = eventTap
            stateLock.unlock()
            if let tap = tap {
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

        enum Action {
            case none
            case start
            case stop
            case cancel
        }

        var action: Action = .none
        var consumeEvent = false

        stateLock.lock()
        // 1. Escape anuluje aktywne nagrywanie lub przetwarzanie
        if type == .keyDown && isEscape {
            switch triggerState {
            case .pressedHolding, .toggledOn:
                triggerState = .idle
                action = .cancel
                consumeEvent = true
            case .idle:
                if isProcessingActive {
                    action = .cancel
                    consumeEvent = true
                }
            }
        }
        // 2. Wciśnięcie Option + Spacja
        else if type == .keyDown && isSpace && hasOption && !hasOtherModifiers {
            if isAutoRepeat || isProcessingActive {
                consumeEvent = true
            } else {
                switch triggerState {
                case .idle:
                    triggerState = .pressedHolding(startTime: Date())
                    action = .start
                    consumeEvent = true
                case .toggledOn:
                    triggerState = .idle
                    action = .stop
                    consumeEvent = true
                case .pressedHolding:
                    consumeEvent = true
                }
            }
        }
        // 3. Puszczenie Spacji podczas przytrzymania Option + Spacja
        else if type == .keyUp && isSpace {
            if case .pressedHolding(let startTime) = triggerState {
                let elapsed = Date().timeIntervalSince(startTime)
                if elapsed < holdThreshold {
                    triggerState = .toggledOn
                } else {
                    triggerState = .idle
                    action = .stop
                }
                consumeEvent = true
            }
        }
        // 4. Puszczenie samego Option przed puszczeniem Spacji
        else if type == .flagsChanged && !hasOption {
            if case .pressedHolding(let startTime) = triggerState {
                let elapsed = Date().timeIntervalSince(startTime)
                if elapsed < holdThreshold {
                    triggerState = .toggledOn
                } else {
                    triggerState = .idle
                    action = .stop
                }
            }
        }
        stateLock.unlock()

        switch action {
        case .start:
            DispatchQueue.main.async { [weak self] in self?.onStartRecording?() }
        case .stop:
            DispatchQueue.main.async { [weak self] in self?.onStopRecording?() }
        case .cancel:
            DispatchQueue.main.async { [weak self] in self?.onCancel?() }
        case .none:
            break
        }

        return consumeEvent ? nil : Unmanaged.passUnretained(event)
    }
}
