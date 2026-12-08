/// Holds reports per characteristic while BLE is backpressured.
///
/// By default the newest absolute state replaces the waiting one. A `preserving` rule can keep
/// edges that would otherwise vanish: when the newest state releases a press that the waiting state
/// still holds, both wait, so a short tap reaches the host as a press followed by a release. A
/// waiting release edge is likewise not overwritten by a following press. At most `capacity`
/// states wait per key, so the queue is bounded; under sustained congestion intermediate taps can
/// still be dropped, but the final state is always the newest one.
struct GamepadReportBuffer<Key: Hashable, Value> {
    static var capacity: Int { 4 }

    private var order: [Key] = []
    private var values: [Key: [Value]] = [:]

    mutating func enqueue(
        _ value: Value, for key: Key, preserving keep: (Value, Value) -> Bool = { _, _ in false }
    ) {
        guard var pending = values[key], let last = pending.last else {
            order.append(key)
            values[key] = [value]
            return
        }
        let lastIsEdge = pending.count >= 2 && keep(pending[pending.count - 2], last)
        if (keep(last, value) || lastIsEdge) && pending.count < Self.capacity {
            pending.append(value)
        } else {
            pending[pending.count - 1] = value
        }
        values[key] = pending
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
        order.removeAll { $0 == key }
    }

    mutating func removeAll() {
        order.removeAll()
        values.removeAll()
    }
}
