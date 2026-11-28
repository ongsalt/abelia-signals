import Builtin

// never move anyway
// based on https://forums.swift.org/t/accepted-with-modifications-se-0453-inlinearray-formerly-vector-a-fixed-size-array/77678/54
@frozen
@usableFromInline
@_rawLayout(like: Value)
package struct MaybeUninit<Value: ~Copyable>: ~Copyable {
    @_transparent
    @usableFromInline
    internal var _rawAddress: Builtin.RawPointer {
        Builtin.addressOfRawLayout(self)
    }

    @_transparent
    @usableFromInline
    package var address: UnsafeMutablePointer<Value> {
        UnsafeMutablePointer(_rawAddress)
    }

    @_transparent
    @usableFromInline
    package init() {}

    @_transparent
    @usableFromInline
    package mutating func initialize(to value: consuming Value) {
        address.initialize(to: value)
    }

    @_transparent
    @usableFromInline
    package mutating func deinitialize() {
        address.deinitialize(count: 1)
    }

    @_transparent
    @usableFromInline
    package mutating func take() -> Value {
        address.move()
    }

    @_transparent
    @usableFromInline
    package var pointee: Value {
        _read {
            yield address.pointee
        }
        _modify {
            yield &address.pointee
        }
    }
}


