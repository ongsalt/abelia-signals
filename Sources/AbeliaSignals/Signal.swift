/// Also a property wrapper: `@Signal var count = 0` reads and writes `value`, `$count` is the
/// signal. In a struct, copies share the signal.
@propertyWrapper
public final class Signal<T>: ReactiveNode {
    @usableFromInline
    @exclusivity(unchecked)
    var _value: T

    // manual exclusivity check
    @usableFromInline
    @exclusivity(unchecked)
    var isUpdating = false

    // generic path.
    @inlinable
    public var value: T {
        _read {
            checkNotUpdating()
            Node.current?.trackRead(node)
            yield _value
        }
        set {
            checkNotUpdating()
            if let equals, equals(_value, newValue) { return }
            _value = newValue
            notifySinks()
        }
    }

    @inlinable
    public var peek: T {
        _read {
            checkNotUpdating()
            yield _value
        }
    }

    /// Mutates the value in place (no copy-on-write copy for collections), then notifies sinks
    /// without the `equals` check, so it always propagates.
    @inlinable
    public func update<R, E>(_ body: (inout T) throws(E) -> R) throws(E) -> R {
        checkNotUpdating()
        isUpdating = true
        let result: R
        do {
            defer { isUpdating = false }  // cleared on throw too
            result = try body(&_value)
        }
        notifySinks()
        return result
    }

    @inlinable
    func checkNotUpdating() {
        if _slowPath(isUpdating) { signalAccessConflict() }
    }

    @inlinable
    func notifySinks() {
        // nobody to notify: skip the batch and the walk
        if node.pointee.sinks.isEmpty { return }

        if ImmediateBatch.current == nil {
            batch {
                node.propagate()
            }
        } else {
            node.propagate()
        }
    }

    @usableFromInline
    let equals: ((T, T) -> Bool)?

    // less dynamic function call
    @usableFromInline
    let usesDefaultEquality: Bool

    @inlinable
    public convenience init(_ value: T, label: String? = nil, equals: ((T, T) -> Bool)? = nil) {
        self.init(value: value, label: label, equals: equals, usesDefaultEquality: false)
    }

    @inlinable
    init(value: T, label: String?, equals: ((T, T) -> Bool)?, usesDefaultEquality: Bool) {
        _value = value
        self.equals = equals
        self.usesDefaultEquality = usesDefaultEquality
        super.init(label: label)
        node.pointee.state = .clean
    }

    // property wrapper: these can't be in an extension
    @inlinable
    public var wrappedValue: T {
        _read { yield value }
        set { value = newValue }
    }

    @inlinable
    public var projectedValue: Signal<T> { self }
}

// kept out of line so the check on the hot path is a load, a compare and a not-taken branch
@usableFromInline
@inline(never)
func signalAccessConflict() -> Never {
    fatalError("signal accessed while its `update` is still running")
}

extension Signal where T: Equatable {
    @inlinable
    public convenience init(_ value: T, label: String? = nil) {
        self.init(value: value, label: label, equals: ==, usesDefaultEquality: true)
    }

    @inlinable
    public var value: T {
        _read {
            checkNotUpdating()
            Node.current?.trackRead(node)
            yield _value
        }
        set {
            checkNotUpdating()
            if usesDefaultEquality {
                if _value == newValue { return }
            } else if let equals, equals(_value, newValue) {
                return
            }
            _value = newValue
            notifySinks()
        }
    }
}

// MARK: property wrapper

extension Signal {
    /// `@Signal(equals: ...) var x = value`
    @inlinable
    public convenience init(wrappedValue: T, label: String? = nil, equals: ((T, T) -> Bool)? = nil) {
        self.init(wrappedValue, label: label, equals: equals)
    }
}

extension Signal where T: Equatable {
    /// `@Signal var x = value`
    @inlinable
    public convenience init(wrappedValue: T, label: String? = nil) {
        self.init(wrappedValue, label: label)
    }

    // picks the `==` fast path of `value`
    @inlinable
    public var wrappedValue: T {
        _read { yield value }
        set { value = newValue }
    }
}
