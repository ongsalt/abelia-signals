// The suite's subset that maps onto the AttributeGraph API. Built twice:
//   BenchmarkCompute → Compute (jcmosc's reimplementation)
//   BenchmarkAG      → Apple's AttributeGraph via OpenAttributeGraphShims (macOS only, `-D AG`, symlinked)
// Both expose the same Swift API (Graph, Subgraph, Attribute, Rule), so the code is shared.
// Same case names and harness as Benchmark/BenchmarkAlien so the numbers line up.
//
//   signal   = Attribute(value:)            read/write `.value`
//   computed = Attribute(SomeRule())         inputs are @Attribute fields (or attributes read in `value`)
//   effect   = flagged Void Rule + `subgraph.update(flags: .all)` (SwiftUI's side-effect model)
//
// Skipped: create benchmarks (attributes live in the subgraph until it's invalidated,
// so creating millions just grows the graph).
//
//   swift run -c release BenchmarkCompute            → checks + all benchmarks
//   swift run -c release BenchmarkCompute check      → checks only
//   swift run -c release BenchmarkCompute <filter>   → benchmarks whose name contains <filter>

#if AG
import OpenAttributeGraphShims

// without the env var the shims build OpenAttributeGraph's own engine, which is still a stub
precondition(
    attributeGraphVendor == .ag,
    "BenchmarkAG isn't linked against Apple's AttributeGraph (vendor: \(attributeGraphVendor.rawValue)); "
        + "build with OPENATTRIBUTEGRAPH_OPENATTRIBUTESHIMS_ATTRIBUTEGRAPH=1"
)
#else
import Compute
#endif

let graph = Graph()
let subgraph = Subgraph(graph: graph)
Subgraph.current = subgraph

// MARK: rules

struct Plus: Rule {
    @Attribute var input: Int
    let k: Int
    var value: Int { input &+ k }
}

struct Times2: Rule {
    @Attribute var input: Int
    var value: Int { input &* 2 }
}

struct Div1000: Rule {
    @Attribute var input: Int
    var value: Int { input / 1000 }
}

struct Sum2: Rule {
    @Attribute var a: Int
    @Attribute var b: Int
    var value: Int { a &+ b }
}

struct SumAll: Rule {
    let inputs: [Attribute<Int>]
    var value: Int { inputs.reduce(0) { $0 &+ $1.value } }
}

struct Sum4: Rule {
    @Attribute var a: Int
    @Attribute var b: Int
    @Attribute var c: Int
    @Attribute var d: Int
    var value: Int { a &+ b &+ c &+ d }
}

struct DisplayMetrics: Equatable {
    var count: Int
    var checksum: Int
    var maxDepth: Int
}

struct LeafMetrics: Rule {
    @Attribute var input: Int
    var value: DisplayMetrics { DisplayMetrics(count: 1, checksum: input, maxDepth: 1) }
}

struct CombineMetrics4: Rule {
    @Attribute var a: DisplayMetrics
    @Attribute var b: DisplayMetrics
    @Attribute var c: DisplayMetrics
    @Attribute var d: DisplayMetrics
    var value: DisplayMetrics {
        let va = a, vb = b, vc = c, vd = d
        return DisplayMetrics(
            count: va.count &+ vb.count &+ vc.count &+ vd.count,
            checksum: va.checksum &+ vb.checksum &+ vc.checksum &+ vd.checksum,
            maxDepth: max(max(va.maxDepth, vb.maxDepth), max(vc.maxDepth, vd.maxDepth)) &+ 1
        )
    }
}

struct LayoutSize: Equatable {
    var width: Int
    var height: Int
}

struct LeafLayout: Rule {
    @Attribute var proposed: Int
    @Attribute var content: Int
    var value: LayoutSize {
        let w = proposed
        let c = content
        return LayoutSize(width: min(w, c), height: c / max(1, w) &+ 1)
    }
}

struct LeafLayoutCutoff: Rule {
    @Attribute var proposed: Int
    @Attribute var content: Int
    var value: LayoutSize {
        let lines = (content / 1000) &+ 1
        return LayoutSize(width: proposed, height: lines &* 20)
    }
}

struct CombineLayout4: Rule {
    @Attribute var a: LayoutSize
    @Attribute var b: LayoutSize
    @Attribute var c: LayoutSize
    @Attribute var d: LayoutSize
    var value: LayoutSize {
        let va = a, vb = b, vc = c, vd = d
        return LayoutSize(
            width: max(max(va.width, vb.width), max(vc.width, vd.width)),
            height: va.height &+ vb.height &+ vc.height &+ vd.height
        )
    }
}

struct EnvValues: Equatable {
    var f0 = 0
    var f1 = 0
    var f2 = 0
    var f3 = 0
    var f4 = 0
    var f5 = 0
    var f6 = 0
    var f7 = 0
}

struct SameTimes100: Rule {
    @Attribute var input: Int
    var value: Int {
        var acc = 0
        for _ in 0..<100 { acc &+= input }
        return acc
    }
}

struct Switch50: Rule {
    @Attribute var flag: Bool
    let xs: [Attribute<Int>]
    var value: Int {
        let range = flag ? 0..<50 : 50..<100
        return range.reduce(0) { $0 &+ xs[$1].value }
    }
}

final class Counter {
    var runs = 0
}

struct SinkEffect: Rule {
    @Attribute var input: Int
    let sink: Counter
    var value: Void {
        sink.runs &+= input
    }
}

struct BlackHoleEffect: Rule {
    @Attribute var input: Int
    var value: Void {
        blackHole(input)
    }
}

struct EqualsInt: Rule {
    @Attribute var input: Int
    let target: Int
    var value: Bool { input == target }
}

struct SelectedEffect: Rule {
    @Attribute var isSelected: Bool
    let sink: Counter
    var value: Void {
        if isSelected { sink.runs &+= 1 }
    }
}

struct CountedSum2: Rule {
    @Attribute var a: Int
    @Attribute var b: Int
    let counter: Counter
    var value: Int {
        counter.runs += 1
        return a &+ b
    }
}

struct CountedPlus1: Rule {
    @Attribute var input: Int
    let counter: Counter
    var value: Int {
        counter.runs += 1
        return input &+ 1
    }
}

// MARK: checks

func runChecks() {
    var checks: [(String, Int, Int)] = []

    do {
        let a = Attribute(value: 0)
        let b = Attribute(Plus(input: a, k: 1))
        let c = Attribute(Times2(input: a))
        let counter = Counter()
        let d = Attribute(CountedSum2(a: b, b: c, counter: counter))
        blackHole(d.value)
        counter.runs = 0
        a.value &+= 1
        blackHole(d.value)
        checks.append(("diamond: D recomputes once per write", 1, counter.runs))
    }
    do {
        let a = Attribute(value: 0)
        let b = Attribute(Div1000(input: a))
        let counter = Counter()
        let d = Attribute(CountedPlus1(input: b, counter: counter))
        blackHole(d.value)
        counter.runs = 0
        a.value &+= 1
        blackHole(d.value)
        checks.append(("equality cutoff: unchanged B does not recompute D", 0, counter.runs))
    }
    do {
        let a = Attribute(value: 0)
        let counter = Counter()
        let c = Attribute(CountedPlus1(input: a, counter: counter))
        for _ in 0..<10 { a.value &+= 1 }
        blackHole(c)
        checks.append(("lazy: never-read computed does not run", 0, counter.runs))
    }
    do {
        let head = Attribute(value: 0)
        var node = Attribute(Plus(input: head, k: 1))
        for _ in 1..<100 { node = Attribute(Plus(input: node, k: 1)) }
        for _ in 0..<5 {
            head.value &+= 1
            blackHole(node.value)
        }
        checks.append(("still live: deep chain ×100 value after 5 writes", 105, node.value))
    }
    do {
        let a = Attribute(value: 0)
        let b = Attribute(Plus(input: a, k: 1))
        let c = Attribute(Times2(input: a))
        let d = Attribute(Sum2(a: b, b: c))
        for _ in 0..<5 {
            a.value &+= 1
            blackHole(d.value)
        }
        checks.append(("still live: diamond value after 5 writes", 16, d.value))
    }
    do {
        let sub = Subgraph(graph: Subgraph.current!.graph)
        let prev = Subgraph.current
        Subgraph.current = sub
        let selected = Attribute(value: -1)
        let sink = Counter()
        for i in 0..<10 {
            let isSel = Attribute(EqualsInt(input: selected, target: i))
            let eff = Attribute(SelectedEffect(isSelected: isSel, sink: sink))
            eff.flags = .all
        }
        sub.update(flags: .all)
        Subgraph.current = prev
        selected.value = 3
        sub.update(flags: .all)
        selected.value = 7
        sub.update(flags: .all)
        sub.invalidate()
        checks.append(("flagged effect + subgraph.update: select fires 2×", 2, sink.runs))
    }

    print("check                                                                    expected  actual")
    var failed = 0
    for (name, expected, actual) in checks {
        let ok = expected == actual
        if !ok { failed += 1 }
        let padded = name.count >= 72 ? name : name + String(repeating: " ", count: 72 - name.count)
        print("\(ok ? "✓" : "✗") \(padded) \(expected)         \(actual)")
    }
    print("\(checks.count - failed)/\(checks.count) passed\n")
}

// MARK: benchmarks

func registerBenchmarks() {
    benchmark("prim/signal read (untracked)") {
        let s = Attribute(value: 0)
        return { blackHole(s.value) }
    }

    benchmark("prim/signal read (tracked, 1×)") {
        let s = Attribute(value: 0)
        let c = Attribute(Plus(input: s, k: 0))
        return {
            s.value &+= 1
            blackHole(c.value)
        }
    }

    benchmark("prim/signal read (tracked, same ×100)") {
        let s = Attribute(value: 0)
        let c = Attribute(SameTimes100(input: s))
        return {
            s.value &+= 1
            blackHole(c.value)
        }
    }

    benchmark("prim/signal write (same value, equals cutoff)") {
        let s = Attribute(value: 0)
        let c = Attribute(Plus(input: s, k: 0))
        blackHole(c.value)
        return { s.value = 0 }
    }

    for n in [0, 1, 10, 100] {
        benchmark("prim/signal write (\(n) subscribers)") {
            let s = Attribute(value: 0)
            let subs = (0..<n).map { _ in Attribute(Plus(input: s, k: 0)) }
            for c in subs { blackHole(c.value) }
            return {
                s.value &+= 1
                blackHole(subs)
            }
        }
    }

    for depth in [10, 100, 1000] {
        benchmark("shape/deep chain ×\(depth)") {
            let head = Attribute(value: 0)
            var tail = Attribute(Plus(input: head, k: 1))
            for _ in 1..<depth { tail = Attribute(Plus(input: tail, k: 1)) }
            let end = tail
            blackHole(end.value)
            return {
                head.value &+= 1
                blackHole(end.value)
            }
        }
    }

    benchmark("shape/fan-out 1→1000 computeds (read all)") {
        let s = Attribute(value: 0)
        let subs = (0..<1000).map { i in Attribute(Plus(input: s, k: i)) }
        return {
            s.value &+= 1
            for c in subs { blackHole(c.value) }
        }
    }

    benchmark("shape/fan-out 1→1000 effects (immediate)") {
        let sub = Subgraph(graph: Subgraph.current!.graph)
        let prev = Subgraph.current
        Subgraph.current = sub
        let s = Attribute(value: 0)
        let sink = Counter()
        for _ in 0..<1000 {
            let eff = Attribute(SinkEffect(input: s, sink: sink))
            eff.flags = .all
        }
        sub.update(flags: .all)
        Subgraph.current = prev
        return {
            s.value &+= 1
            sub.update(flags: .all)
            blackHole(sink.runs)
        }
    }

    // not a shape SwiftUI builds (rules have few inputs): inputs added dynamically one by one
    benchmark("shape/fan-in 1000→1 (write one)") {
        let sources = (0..<1000).map { Attribute(value: $0) }
        let sum = Attribute(SumAll(inputs: sources))
        blackHole(sum.value)
        var i = 0
        return {
            sources[i].value &+= 1
            i = (i + 1) % 1000
            blackHole(sum.value)
        }
    }

    benchmark("shape/diamond 1→2→1") {
        let a = Attribute(value: 0)
        let b = Attribute(Plus(input: a, k: 1))
        let c = Attribute(Times2(input: a))
        let d = Attribute(Sum2(a: b, b: c))
        blackHole(d.value)
        return {
            a.value &+= 1
            blackHole(d.value)
        }
    }

    benchmark("shape/wide diamond 1→100→1") {
        let a = Attribute(value: 0)
        let mids = (0..<100).map { i in Attribute(Plus(input: a, k: i)) }
        let d = Attribute(SumAll(inputs: mids))
        blackHole(d.value)
        return {
            a.value &+= 1
            blackHole(d.value)
        }
    }

    benchmark("shape/layered grid 10×100") {
        let width = 100
        let sources = (0..<width).map { Attribute(value: $0) }
        var layer = (0..<width).map { i in Attribute(Sum2(a: sources[i], b: sources[(i + 1) % width])) }
        for _ in 1..<10 {
            let prev = layer
            layer = (0..<width).map { i in Attribute(Sum2(a: prev[i], b: prev[(i + 1) % width])) }
        }
        let last = layer
        for c in last { blackHole(c.value) }
        var i = 0
        return {
            sources[i].value &+= 1
            i = (i + 1) % width
            for c in last { blackHole(c.value) }
        }
    }

    // MARK: how SwiftUI drives AttributeGraph: one root read per update, batched writes, churn

    benchmark("shape/fan-out 1→1000 via root (one read)") {
        let s = Attribute(value: 0)
        let subs = (0..<1000).map { i in Attribute(Plus(input: s, k: i)) }
        let root = Attribute(SumAll(inputs: subs))
        blackHole(root.value)
        return {
            s.value &+= 1
            blackHole(root.value)
        }
    }

    // no batch API: writes only mark, the read does the one update
    benchmark("shape/batched writes ×10, one read") {
        let sources = (0..<10).map { Attribute(value: $0) }
        let mids = sources.map { Attribute(Times2(input: $0)) }
        let root = Attribute(SumAll(inputs: mids))
        blackHole(root.value)
        return {
            for s in sources { s.value &+= 1 }
            blackHole(root.value)
        }
    }

    // SwiftUI's unit of churn: a subgraph built, read and invalidated
    benchmark("shape/subgraph churn (build 10, read, drop)") {
        let input = Attribute(value: 0)
        let g = Subgraph.current!.graph
        return {
            let sub = Subgraph(graph: g)
            let prev = Subgraph.current
            Subgraph.current = sub
            var node = Attribute(Plus(input: input, k: 1))
            for _ in 1..<10 { node = Attribute(Plus(input: node, k: 1)) }
            blackHole(node.value)
            Subgraph.current = prev
            sub.invalidate()
        }
    }

    // note: AttributeGraph keeps inputs it has seen, so this isn't quite the same
    // semantics as the signals libraries (which drop the stale branch)
    benchmark("shape/dynamic deps (switch 50↔50)") {
        let flag = Attribute(value: true)
        let xs = (0..<100).map { Attribute(value: $0) }
        let c = Attribute(Switch50(flag: flag, xs: xs))
        blackHole(c.value)
        return {
            flag.value.toggle()
            blackHole(c.value)
        }
    }

    // MARK: Solid-style: flagged Void rules in an isolated Subgraph, flushed via `sub.update(flags: .all)`

    benchmark("solid/create + dispose 1000 rows") {
        let g = Subgraph.current!.graph
        return {
            let sub = Subgraph(graph: g)
            let prev = Subgraph.current
            Subgraph.current = sub
            for i in 0..<1000 {
                let label = Attribute(value: i)
                let eff = Attribute(BlackHoleEffect(input: label))
                eff.flags = .all
            }
            sub.update(flags: .all)
            Subgraph.current = prev
            sub.invalidate()
        }
    }

    benchmark("solid/update every 10th row (1000 rows, batched)") {
        let sub = Subgraph(graph: Subgraph.current!.graph)
        let prev = Subgraph.current
        Subgraph.current = sub
        let labels = (0..<1000).map { Attribute(value: $0) }
        let sink = Counter()
        for label in labels {
            let eff = Attribute(SinkEffect(input: label, sink: sink))
            eff.flags = .all
        }
        sub.update(flags: .all)
        Subgraph.current = prev
        return {
            for i in stride(from: 0, to: 1000, by: 10) { labels[i].value &+= 1 }
            sub.update(flags: .all)
            blackHole(sink.runs)
        }
    }

    benchmark("solid/select row (1000 rows)") {
        let sub = Subgraph(graph: Subgraph.current!.graph)
        let prev = Subgraph.current
        Subgraph.current = sub
        let selected = Attribute(value: -1)
        let sink = Counter()
        for i in 0..<1000 {
            let isSelected = Attribute(EqualsInt(input: selected, target: i))
            let eff = Attribute(SelectedEffect(isSelected: isSelected, sink: sink))
            eff.flags = .all
        }
        sub.update(flags: .all)
        Subgraph.current = prev
        var next = 0
        return {
            selected.value = next
            next = (next + 1) % 1000
            sub.update(flags: .all)
            blackHole(sink.runs)
        }
    }

    // MARK: UI-shaped graphs (small arity, tree aggregation, 2-pass layout, environment fields)

    benchmark("ui/view tree (4-ary ×1365, 1 leaf → root)") {
        let leaves = (0..<1024).map { Attribute(value: $0) }
        var layer = leaves.map { Attribute(LeafMetrics(input: $0)) }
        while layer.count > 1 {
            let prev = layer
            layer = stride(from: 0, to: prev.count, by: 4).map { i in
                Attribute(CombineMetrics4(a: prev[i], b: prev[i + 1], c: prev[i + 2], d: prev[i + 3]))
            }
        }
        let root = layer[0]
        blackHole(root.value)
        var i = 0
        return {
            leaves[i].value &+= 1
            i = (i + 1) & 1023
            blackHole(root.value)
        }
    }

    benchmark("ui/layout 2-pass (4-ary ×341, resize)") {
        let proposedRoot = Attribute(value: 400)
        var proposedLayers: [[Attribute<Int>]] = [[Attribute(Plus(input: proposedRoot, k: 0))]]
        for _ in 0..<4 {
            let parents = proposedLayers.last!
            var children: [Attribute<Int>] = []
            children.reserveCapacity(parents.count * 4)
            for p in parents {
                for _ in 0..<4 {
                    children.append(Attribute(Plus(input: p, k: -4)))
                }
            }
            proposedLayers.append(children)
        }
        let leafProposed = proposedLayers.last!
        let contents = (0..<256).map { Attribute(value: 1000 &+ $0) }
        var sizeLayer = (0..<256).map { i in
            Attribute(LeafLayout(proposed: leafProposed[i], content: contents[i]))
        }
        while sizeLayer.count > 1 {
            let prev = sizeLayer
            sizeLayer = stride(from: 0, to: prev.count, by: 4).map { i in
                Attribute(CombineLayout4(a: prev[i], b: prev[i + 1], c: prev[i + 2], d: prev[i + 3]))
            }
        }
        let rootSize = sizeLayer[0]
        blackHole(rootSize.value)
        var w = 400
        return {
            w = w == 400 ? 420 : 400
            proposedRoot.value = w
            blackHole(rootSize.value)
        }
    }

    benchmark("ui/layout 2-pass (4-ary ×341, leaf cutoff)") {
        let proposedRoot = Attribute(value: 400)
        var proposedLayers: [[Attribute<Int>]] = [[Attribute(Plus(input: proposedRoot, k: 0))]]
        for _ in 0..<4 {
            let parents = proposedLayers.last!
            var children: [Attribute<Int>] = []
            children.reserveCapacity(parents.count * 4)
            for p in parents {
                for _ in 0..<4 {
                    children.append(Attribute(Plus(input: p, k: -4)))
                }
            }
            proposedLayers.append(children)
        }
        let leafProposed = proposedLayers.last!
        let contents = (0..<256).map { _ in Attribute(value: 0) }
        var sizeLayer = (0..<256).map { i in
            Attribute(LeafLayoutCutoff(proposed: leafProposed[i], content: contents[i]))
        }
        while sizeLayer.count > 1 {
            let prev = sizeLayer
            sizeLayer = stride(from: 0, to: prev.count, by: 4).map { i in
                Attribute(CombineLayout4(a: prev[i], b: prev[i + 1], c: prev[i + 2], d: prev[i + 3]))
            }
        }
        let rootSize = sizeLayer[0]
        blackHole(rootSize.value)
        var i = 0
        var tick = 0
        return {
            tick = (tick &+ 1) % 100
            contents[i].value = tick
            i = (i + 1) & 255
            blackHole(rootSize.value)
        }
    }

    // Idiomatic AG Env: single Attribute<EnvValues> projected with field offset attributes
    benchmark("ui/environment (8 fields → 1024 views)") {
        let env = Attribute(value: EnvValues())
        let fields: [Attribute<Int>] = [
            env[keyPath: \.f0],
            env[keyPath: \.f1],
            env[keyPath: \.f2],
            env[keyPath: \.f3],
            env[keyPath: \.f4],
            env[keyPath: \.f5],
            env[keyPath: \.f6],
            env[keyPath: \.f7],
        ]
        var layer = (0..<1024).map { i in Attribute(Plus(input: fields[i & 7], k: i)) }
        while layer.count > 1 {
            let prev = layer
            layer = stride(from: 0, to: prev.count, by: 4).map { i in
                Attribute(Sum4(a: prev[i], b: prev[i + 1], c: prev[i + 2], d: prev[i + 3]))
            }
        }
        let root = layer[0]
        blackHole(root.value)
        var f = 0
        return {
            var v = env.value
            switch f {
            case 0: v.f0 &+= 1
            case 1: v.f1 &+= 1
            case 2: v.f2 &+= 1
            case 3: v.f3 &+= 1
            case 4: v.f4 &+= 1
            case 5: v.f5 &+= 1
            case 6: v.f6 &+= 1
            default: v.f7 &+= 1
            }
            env.value = v
            f = (f + 1) & 7
            blackHole(root.value)
        }
    }
}

let filter = CommandLine.arguments.dropFirst().first

if filter == nil || filter == "check" {
    runChecks()
}

if filter != "check" {
    registerBenchmarks()
    runBenchmarks(filter: filter)
}
