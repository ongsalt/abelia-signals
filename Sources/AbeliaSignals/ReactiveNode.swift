public class ReactiveNode: CustomDebugStringConvertible {
    // inlineeee
    @usableFromInline
    @exclusivity(unchecked)
    var storage: Node

    /// Optional debug label for diagnostics (e.g. cycle detection, `dump()`).
    public var label: String?

    /// Pointer to the inline `Node`. Stable for the object's lifetime: objects don't move.
    @inlinable
    var node: NodeRef {
        // first and only stored property before `label`
        _getUnsafePointerToStoredProperties(self).assumingMemoryBound(to: Node.self)
    }

    @inlinable
    init(
        isEffect: Bool = false,
        label: String? = nil,
        onRecompute: @escaping (ReactiveNode) -> Bool = { _ in true }
    ) {
        storage = Node(isEffect: isEffect, onRecompute: onRecompute)
        self.label = label
        // the layout assumptions `node` and `NodeRef.owner` rely on
        assert(
            withUnsafeMutablePointer(to: &storage) { $0 } == node,
            "storage isn't the first stored property")
        assert(
            UnsafeRawPointer(node) - nodeHeaderSize
                == UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            "object header isn't nodeHeaderSize bytes"
        )

        // keep `self` alive only when other node depends on this
    }

    public var debugDescription: String {
        let typeName = String(describing: type(of: self))
        if let label {
            return "\(typeName)(\"\(label)\")"
        }
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        return "\(typeName)@\(ptr)"
    }

    // MARK: callback from Node side
    // see state for confident level
    @inlinable
    func becameDirty(confident: Bool) {}

    @inlinable
    func flushDirty() {}

    internal func dump() {
        print(node.pointee)
    }

    deinit {
        assert(node.pointee.sinks.isEmpty)
        node.unlinkSources()
    }
}
