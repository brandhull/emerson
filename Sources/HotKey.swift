import AppKit
import Carbon.HIToolbox

/// A shortcut that works from any app. Carbon's RegisterEventHotKey needs no
/// permission, and works while Emerson isn't in front.
///
/// All keys share one event target, so each handler reads the id of the key
/// that fired and answers only for its own.
final class HotKey {
    /// ⌃⌥⇧⌘ held together, a "hyper key", which nothing else uses.
    static let hyper = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    private static var nextID: UInt32 = 1
    private let id: UInt32
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let callback: () -> Void

    init?(keyCode: UInt32, modifiers: UInt32 = HotKey.hyper, callback: @escaping () -> Void) {
        self.callback = callback
        id = Self.nextID
        Self.nextID += 1

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            // Not ours: say so, or the key's real owner never gets its turn.
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var fired = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &fired)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard fired.id == key.id else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { key.callback() }
            return noErr
        }, 1, &eventType, me, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x454D5253), id: id)   // "EMRS"
        guard RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
        else { return nil }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
