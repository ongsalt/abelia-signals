import AbeliaSignals

let a = Signal(1)

var c2: Computed<Int>?
let c = Computed { a.value + (c2?.value ?? 0) }
c2 = Computed { c.value + 1 }

print("hihi")
print("hihi \(c.value)")

Task {
    while !Task.isCancelled {
        try await Task.sleep(for: .seconds(1))
        print("c = \(c.value)")
    }
}

try await Task.sleep(for: .seconds(5))
