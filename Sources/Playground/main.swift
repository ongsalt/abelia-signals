import AbeliaSignals

class Thing {
    @Signal
    var s: Int = 0
    @Computed
    var c1: Int { c2 + 1 }
    @Computed
    var c2: Int { c1 + 1 }
}

let i = Thing()

print("hihi")
print("\(i.c2)")

// try await Task.sleep(for: .seconds(5))
