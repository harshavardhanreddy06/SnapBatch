import AppKit
import Carbon

/// Carbon registers only the requested shortcuts, rather than listening to all typing.
final class HotKeys {
    private var handler: EventHandlerRef?
    private var keys: [UInt32: EventHotKeyRef] = [:]
    private let callback: (UInt32) -> Void
    private let signature: OSType = 0x534E4150 // SNAP

    init(callback: @escaping (UInt32) -> Void) {
        self.callback = callback
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let owner = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            guard id.signature == owner.signature else { return OSStatus(eventNotHandledErr) }
            let value = id.id
            DispatchQueue.main.async { [weak owner] in owner?.callback(value) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result != noErr { handler = nil }
    }

    @discardableResult func register(id: UInt32, key: Int, modifiers: Int) -> Bool {
        unregister(id: id)
        guard handler != nil else { return false }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers),
                                         EventHotKeyID(signature: signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        keys[id] = ref
        return true
    }

    func unregister(id: UInt32) {
        if let ref = keys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }
    deinit {
        for ref in keys.values { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
