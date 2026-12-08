/// Holds reports per characteristic while BLE is backpressured.
///
/// By default the newest absolute state replaces the waiting one. A `preserving` rule can keep a
/// waiting state that replacing would erase, given the state before it (the previous waiting state,
/// or the last one accepted for sending) and the newer state. The gamepad uses this to keep button
/// edges and analog turning points, so a short tap or the peak of a quick flick still reaches the
/// host. At most `capacity` states wait per key, so the queue is bounded; under sustained
/// congestion intermediate states can still be dropped, but the final state is always the newest.
struct GamepadReportBuffer<Key: Hashable, Value> {
    static var capacity: Int { 4 }

    private var order: [Key] = []
    private var values: [Key: [Value]] = [:]
    private var delivered: [Key: Value] = [:]

    mutating func enqueue(
        _ value: Value, for key: Key,
        preserving keep: (_ previous: Value?, _ waiting: Value, _ next: Value) -> Bool = { _, _, _ in false }
    ) {
        guard var pending = values[key], let last = pending.last else {
            order.append(key)
            values[key] = [value]
            return
        }
        let previous = pending.count >= 2 ? pending[pending.count - 2] : delivered[key]
        if keep(previous, last, value) && pending.count < Self.capacity {
            pending.append(value)
        } else {
            pending[pending.count - 1] = value
        }
        values[key] = pending
    }

    /// Records the state most recently accepted for sending, as the reference for the next decision.
    mutating func markDelivered(_ value: Value, for key: Key) {
        delivered[key] = value
    }

    /// The next state to send, without removing it.
    var first: (Key, Value)? {
        guard let key = order.first, let value = values[key]?.first else { return nil }
        return (key, value)
    }

    /// Removes the state returned by `first`. Keys with more waiting states move to the back.
    mutating func removeFirst() {
        guard !order.isEmpty else { return }
        let key = order.removeFirst()
        guard var pending = values[key], !pending.isEmpty else {
            values.removeValue(forKey: key)
            return
        }
        pending.removeFirst()
        if pending.isEmpty {
            values.removeValue(forKey: key)
        } else {
            values[key] = pending
            order.append(key)
        }
    }

    mutating func popFirst() -> (Key, Value)? {
        guard let item = first else { return nil }
        removeFirst()
        return item
    }

    func contains(_ key: Key) -> Bool { values[key] != nil }

    mutating func removeValue(for key: Key) {
        values.removeValue(forKey: key)
        delivered.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    mutating func removeAll() {
        order.removeAll()
        values.removeAll()
        delivered.removeAll()
    }
}
