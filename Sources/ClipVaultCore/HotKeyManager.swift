import Foundation
import Carbon

public final class HotKeyManager: @unchecked Sendable {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x434C5654 // 'CLVT'
    private let hotKeyIDValue: UInt32 = 1
    private var suppressUntil: Date = .distantPast
    private let lock = NSLock()

    public var onHotKeyPressed: (() -> Void)?

    public init() {}

    deinit {
        unregister()
    }

    public func suppressTemporarily(seconds: TimeInterval) {
        lock.lock()
        suppressUntil = Date().addingTimeInterval(seconds)
        lock.unlock()
    }

    @discardableResult
    public func register(_ config: ShortcutConfig) -> Bool {
        unregister()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                if status == noErr && hkID.signature == manager.signature && hkID.id == manager.hotKeyIDValue {
                    manager.handleHotKey()
                    return noErr
                }
                return OSStatus(eventNotHandledErr)
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        guard installStatus == noErr else {
            return false
        }

        let hkID = EventHotKeyID(signature: signature, id: hotKeyIDValue)
        let regStatus = RegisterEventHotKey(
            config.keyCode,
            config.carbonModifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if regStatus != noErr {
            unregister()
            return false
        }
        return true
    }

    public func unregister() {
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func handleHotKey() {
        lock.lock()
        let suppressed = Date() < suppressUntil
        lock.unlock()
        guard !suppressed else { return }

        DispatchQueue.main.async { [weak self] in
            self?.onHotKeyPressed?()
        }
    }
}
