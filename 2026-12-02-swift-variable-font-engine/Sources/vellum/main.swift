// vellum — a TrueType variable-font engine from scratch.
//
//   vellum info     FONT
//   vellum render   FONT "text" [--var wght=700,wdth=80] [--size 64] [-o out.png]
//   vellum specimen -o specimen.png FONT...
//   vellum dump     FONT [--var ...|--norm 0.5,-0.2]      (outlines, for verify.py)
//   vellum shape    FONT [--var ...|--norm ...] < lines   (glyphs + positions)
//   vellum raster   FONT --size N [--var ...|--norm ...]  (coverage bitmaps)
//   vellum bench    FONT

import Foundation

setvbuf(stdout, nil, _IOFBF, 1 << 20)

func die(_ msg: String) -> Never {
    FileHandle.standardError.write(("vellum: " + msg + "\n").data(using: .utf8)!)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...i + 1)
    return v
}

guard let command = args.first else {
    print("""
    vellum — TrueType variable-font engine (gvar/avar/HVAR/GPOS + exact-area rasterizer)

    usage:
      vellum info FONT                       axes, named instances, tables
      vellum render FONT TEXT [--var wght=700,wdth=80] [--size PX] [-o out.png]
      vellum specimen [-o specimen.png] FONT [FONT...]
      vellum dump FONT [--var ...|--norm ...]       outlines of every glyph
      vellum shape FONT [--var ...|--norm ...]      shape stdin lines
      vellum raster FONT --size PX [--var ...|--norm ...] [--gids a-b]
      vellum bench FONT
    """)
    exit(0)
}
args.removeFirst()

func instance(_ font: Font) throws -> Instance {
    if let n = option("--norm") {
        let v = n.split(separator: ",").map { Double($0) ?? 0 }
        guard v.count == font.axes.count else { die("--norm needs \(font.axes.count) values") }
        return Instance(font, normalized: v)
    }
    if let spec = option("--var") { return Instance(font, design: try font.designLocation(spec)) }
    return Instance(font)
}

func gidRange(_ font: Font) -> Range<Int> {
    if let r = option("--gids") {
        let p = r.split(separator: "-").compactMap { Int($0) }
        if p.count == 2 { return max(0, p[0])..<min(font.numGlyphs, p[1] + 1) }
    }
    return 0..<font.numGlyphs
}

func fmt(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v) }

do {
    switch command {
    case "info":
        guard let path = args.first else { die("info FONT") }
        let f = try Font(path: path)
        print("family     \(f.familyName)")
        print("glyphs     \(f.numGlyphs), unitsPerEm \(f.unitsPerEm), \(f.cmap.count) mapped code points")
        print("tables     \(f.tables.keys.sorted().joined(separator: " "))")
        if f.axes.isEmpty { print("static font") }
        for a in f.axes { print("axis       \(a.tag)  \(fmt(a.min)) … \(fmt(a.def)) … \(fmt(a.max))  (\(a.name))\(f.avar.isEmpty ? "" : ", avar")") }
        for i in f.instances {
            print("instance   \(i.name.padding(toLength: 22, withPad: " ", startingAt: 0)) " +
                  zip(f.axes, i.coords).map { "\($0.tag)=\(fmt($1))" }.joined(separator: " ") +
                  "  → norm " + f.normalize(i.coords).map { String(format: "%.4f", $0) }.joined(separator: ","))
        }

    case "dump":
        guard let path = args.first else { die("dump FONT") }
        let f = try Font(path: path)
        let inst = try instance(f)
        inst.integerMetrics = option("--float-metrics") == nil
        print("N " + inst.coords.map { String($0) }.joined(separator: " "))
        for g in gidRange(f) {
            let o = inst.outline(g)
            var line = "\(g) \(fmt(inst.advance(g))) |" + o.ends.map { " \($0)" }.joined() + " |"
            for i in 0..<o.x.count { line += " \(fmt(o.x[i])) \(fmt(o.y[i])) \(o.on[i] ? 1 : 0)" }
            print(line)
        }

    case "shape":
        guard let path = args.first else { die("shape FONT") }
        let f = try Font(path: path)
        let sh = Shaper(try instance(f))
        while let line = readLine(strippingNewline: true) {
            print(sh.shape(line).map { "\($0.gid):\(fmt($0.xAdvance)):\(fmt($0.xOffset))" }.joined(separator: " "))
        }

    case "raster":
        guard let path = args.first else { die("raster FONT --size N") }
        let f = try Font(path: path)
        let size = Double(option("--size") ?? "32") ?? 32
        let inst = try instance(f)
        let mode: FillMode = args.contains("--fast") ? .accumulate : .exact
        let shiftX = Double(option("--dx") ?? "0") ?? 0
        let hexd = Array("0123456789abcdef".utf8)
        for g in gidRange(f) {
            let bm = rasterizeGlyph(inst.outline(g), unitsPerEm: f.unitsPerEm, ppem: size, ox: shiftX, mode: mode)
            var hex = [UInt8](); hex.reserveCapacity(bm.coverage.count * 2)
            for i in 0..<bm.coverage.count { let v = Int(bm.gray(i)); hex.append(hexd[v >> 4]); hex.append(hexd[v & 15]) }
            print("\(g) \(bm.left) \(bm.top) \(bm.width) \(bm.height) " + String(decoding: hex, as: UTF8.self))
        }

    case "render":
        let out = option("-o") ?? "out.png"
        let size = Double(option("--size") ?? "72") ?? 72
        let varSpec = option("--var")
        guard args.count >= 2 else { die("render FONT TEXT") }
        let f = try Font(path: args[0])
        let inst = Instance(f, design: varSpec == nil ? nil : try f.designLocation(varSpec!))
        let png = renderText(inst, args[1], ppem: size)
        try Data(png).write(to: URL(fileURLWithPath: out))
        print("wrote \(out)")

    case "specimen":
        let out = option("-o") ?? "specimen.png"
        guard !args.isEmpty else { die("specimen FONT...") }
        let fonts = try args.map { try Font(path: $0) }
        let png = makeSpecimen(fonts)
        try Data(png).write(to: URL(fileURLWithPath: out))
        print("wrote \(out)")

    case "bench":
        guard let path = args.first else { die("bench FONT") }
        let f = try Font(path: path)
        var t0 = Date()
        var pts = 0
        let locs = f.axes.isEmpty ? [[Double]()] : f.instances.map { $0.coords } + [f.axes.map { $0.def }]
        for l in locs {
            let inst = Instance(f, design: f.axes.isEmpty ? nil : l)
            for g in 0..<f.numGlyphs { pts += inst.outline(g).x.count }
        }
        let tOut = Date().timeIntervalSince(t0)
        print(String(format: "instanced %d glyphs × %d locations (%d points) in %.3f s → %.0f glyphs/s",
                     f.numGlyphs, locs.count, pts, tOut, Double(f.numGlyphs * locs.count) / tOut))
        let inst = Instance(f)
        let outlines = (0..<f.numGlyphs).map { inst.outline($0) }
        t0 = Date()
        var px = 0
        for mode in [FillMode.exact, .accumulate] {
            t0 = Date(); px = 0
            for _ in 0..<5 { for o in outlines { px += rasterizeGlyph(o, unitsPerEm: f.unitsPerEm, ppem: 48, mode: mode).coverage.count } }
            let tR = Date().timeIntervalSince(t0) / 5
            print(String(format: "rasterized %d glyphs at 48 ppem (%@) in %.1f ms → %.0f glyphs/s", f.numGlyphs,
                         mode == .exact ? "exact nonzero" : "accumulation", tR * 1000, Double(f.numGlyphs) / tR))
        }

    default:
        die("unknown command '\(command)'")
    }
} catch {
    die("\(error)")
}
fflush(stdout)
