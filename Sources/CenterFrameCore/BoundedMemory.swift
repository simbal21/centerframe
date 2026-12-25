/// A small memory that keeps at most `capacity` entries: beyond that the one set longest ago goes
/// first (setting a value again makes it the newest). Memory only, for caches that must not grow
/// without end but must not forget everything at once either.
public struct BoundedMemory<Key: Hashable, Value> {
    public let capacity: Int
    private var values: [Key: Value] = [:]
    /// Keys, oldest first.
    private var order: [Key] = []

    public init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    public var count: Int { values.count }

    public subscript(key: Key) -> Value? {
        get { values[key] }
        set {
            order.removeAll { $0 == key }
            values[key] = newValue
            guard newValue != nil else { return }
            order.append(key)
            if order.count > capacity { values[order.removeFirst()] = nil }
        }
    }
}

extension BoundedMemory: Sendable where Key: Sendable, Value: Sendable {}
