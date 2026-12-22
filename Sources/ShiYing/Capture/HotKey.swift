import AppKit
import Carbon.HIToolbox

/// Register a single system hot key without observing unrelated keystrokes.
final class ShotHotKey {
    private static let token = EventHotKeyID(signature: 0x5379696E, id: 1)
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: (() -> Void)?

    func register() -> OSStatus {
        if ref != nil { return noErr }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr, key.signature == ShotHotKey.token.signature,
                      key.id == ShotHotKey.token.id else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<ShotHotKey>.fromOpaque(context).takeUnretainedValue()
                owner.action?()
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
            if status != noErr { return status }
        }
        return RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(optionKey), Self.token,
                                   GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }
    deinit { unregister() }
}
