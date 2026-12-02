// Font.swift — sfnt container, core metric tables, cmap and glyf outlines.
//
// Everything is parsed lazily straight out of the file's bytes: a Font is just
// the byte array plus a table directory and a handful of header fields.

import Foundation

struct FontError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

/// Big-endian reads over a byte array. Out-of-range reads trap (Swift array
/// bounds checks), and every table offset is validated when the font is opened.
struct Bytes {
    let b: [UInt8]
    @inline(__always) func u8(_ o: Int) -> Int { Int(b[o]) }
    @inline(__always) func i8(_ o: Int) -> Int { Int(Int8(bitPattern: b[o])) }
    @inline(__always) func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
    @inline(__always) func i16(_ o: Int) -> Int { Int(Int16(bitPattern: UInt16(b[o]) << 8 | UInt16(b[o + 1]))) }
    @inline(__always) func u32(_ o: Int) -> Int { u16(o) << 16 | u16(o + 2) }
    @inline(__always) func i32(_ o: Int) -> Int { Int(Int32(bitPattern: UInt32(u32(o)))) }
    @inline(__always) func f2dot14(_ o: Int) -> Double { Double(i16(o)) / 16384.0 }
    @inline(__always) func fixed(_ o: Int) -> Double { Double(i32(o)) / 65536.0 }
    func tag(_ o: Int) -> String { String(decoding: b[o..<o + 4], as: UTF8.self) }
    var count: Int { b.count }
}

/// A glyph outline in font units: TrueType quadratic contours, flattened out of
/// any composite structure. `on[i]` marks on-curve points; `ends[k]` is the
/// index of the last point of contour k.
struct Outline {
    var x: [Double] = []
    var y: [Double] = []
    var on: [Bool] = []
    var ends: [Int] = []
    var isEmpty: Bool { x.isEmpty }

    mutating func append(_ o: Outline) {
        let base = x.count
        x += o.x; y += o.y; on += o.on
        ends += o.ends.map { $0 + base }
    }
}

final class Font {
    let data: Bytes
    var tables: [String: (off: Int, len: Int)] = [:]

    let unitsPerEm: Int
    let numGlyphs: Int
    let indexToLocFormat: Int
    let ascender: Int, descender: Int, lineGap: Int
    let numHMetrics: Int
    private(set) var cmap: [UInt32: Int] = [:]
    var familyName = "?"

    // Variation machinery (Variations.swift); nil for static fonts.
    var axes: [Axis] = []
    var instances: [NamedInstance] = []
    var avar: [[(from: Double, to: Double)]] = []
    var gvar: Gvar?
    var hvar: (store: ItemVariationStore, map: DeltaSetIndexMap?)?
    var gdefStore: ItemVariationStore?
    var gpos: GposTable?
    var legacyKern: [UInt32: Int] = [:]

    init(path: String, fontIndex: Int = 0) throws {
        guard let d = FileManager.default.contents(atPath: path) else { throw FontError("cannot read \(path)") }
        data = Bytes(b: [UInt8](d))
        var base = 0
        if data.count < 12 { throw FontError("file too short") }
        if data.tag(0) == "ttcf" {
            let n = data.u32(8)
            guard fontIndex < n else { throw FontError("collection has \(n) fonts") }
            base = data.u32(12 + 4 * fontIndex)
        }
        let version = data.u32(base)
        guard version == 0x00010000 || data.tag(base) == "true" else {
            throw FontError(data.tag(base) == "OTTO" ? "CFF-flavoured OpenType is not supported (TrueType outlines only)" : "not a TrueType font")
        }
        let numTables = data.u16(base + 4)
        for i in 0..<numTables {
            let r = base + 12 + 16 * i
            let off = data.u32(r + 8), len = data.u32(r + 12)
            guard off + len <= data.count else { throw FontError("table \(data.tag(r)) out of range") }
            tables[data.tag(r)] = (off, len)
        }
        for t in ["head", "maxp", "hhea", "hmtx", "cmap", "loca", "glyf"] where tables[t] == nil {
            throw FontError("missing required table '\(t)'")
        }
        let head = tables["head"]!.off, hhea = tables["hhea"]!.off
        unitsPerEm = data.u16(head + 18)
        indexToLocFormat = data.i16(head + 50)
        numGlyphs = data.u16(tables["maxp"]!.off + 4)
        ascender = data.i16(hhea + 4); descender = data.i16(hhea + 6); lineGap = data.i16(hhea + 8)
        numHMetrics = data.u16(hhea + 34)
        parseCmap()
        parseName()
        try parseVariations()
        parseLayout()
    }

    func table(_ tag: String) -> Int? { tables[tag]?.off }

    // MARK: metrics

    func advance(_ gid: Int) -> Int {
        let h = tables["hmtx"]!.off
        return data.u16(h + 4 * min(gid, numHMetrics - 1))
    }

    func lsb(_ gid: Int) -> Int {
        let h = tables["hmtx"]!.off
        if gid < numHMetrics { return data.i16(h + 4 * gid + 2) }
        return data.i16(h + 4 * numHMetrics + 2 * (gid - numHMetrics))
    }

    // MARK: cmap

    private func parseCmap() {
        let c = tables["cmap"]!.off
        let n = data.u16(c + 2)
        var best: (score: Int, off: Int)? = nil
        for i in 0..<n {
            let r = c + 4 + 8 * i
            let pid = data.u16(r), eid = data.u16(r + 2), off = c + data.u32(r + 4)
            let fmt = data.u16(off)
            var score = 0
            if fmt == 12 && (pid == 3 && eid == 10 || pid == 0) { score = 4 }
            else if fmt == 4 && pid == 3 && eid == 1 { score = 3 }
            else if fmt == 4 && pid == 0 { score = 2 }
            else if fmt == 4 && pid == 3 && eid == 0 { score = 1 }
            if score > 0 && score > (best?.score ?? 0) { best = (score, off) }
        }
        guard let (_, o) = best else { return }
        if data.u16(o) == 4 {
            let segX2 = data.u16(o + 6)
            let ends = o + 14, starts = ends + segX2 + 2, deltas = starts + segX2, ros = deltas + segX2
            for s in 0..<segX2 / 2 {
                let end = data.u16(ends + 2 * s), start = data.u16(starts + 2 * s)
                let delta = data.u16(deltas + 2 * s), roAt = ros + 2 * s, ro = data.u16(roAt)
                if start > end { continue }
                for c in start...end where c != 0xFFFF {
                    var g: Int
                    if ro == 0 { g = (c + delta) & 0xFFFF }
                    else {
                        let ga = roAt + ro + 2 * (c - start)
                        guard ga + 1 < data.count else { continue }
                        g = data.u16(ga)
                        if g != 0 { g = (g + delta) & 0xFFFF }
                    }
                    if g != 0 && g < numGlyphs { cmap[UInt32(c)] = g }
                }
            }
        } else {
            let groups = data.u32(o + 12)
            for i in 0..<groups {
                let r = o + 16 + 12 * i
                let s = data.u32(r), e = data.u32(r + 4), g0 = data.u32(r + 8)
                if e < s || e - s > 0x10FFFF { continue }
                for c in s...e where g0 + (c - s) < numGlyphs { cmap[UInt32(c)] = g0 + (c - s) }
            }
        }
    }

    func glyphID(_ scalar: Unicode.Scalar) -> Int { cmap[scalar.value] ?? 0 }

    private func parseName() {
        guard let n = table("name") else { return }
        let count = data.u16(n + 2), strings = n + data.u16(n + 4)
        for i in 0..<count {
            let r = n + 6 + 12 * i
            let pid = data.u16(r), nameID = data.u16(r + 6), len = data.u16(r + 8), off = data.u16(r + 10)
            if (nameID == 16 || (nameID == 1 && familyName == "?")) && pid == 3 {
                var units: [UInt16] = []
                for k in stride(from: 0, to: len, by: 2) { units.append(UInt16(data.u16(strings + off + k))) }
                familyName = String(decoding: units, as: UTF16.self)
            }
        }
    }

    func nameString(_ id: Int) -> String? {
        guard let n = table("name") else { return nil }
        let count = data.u16(n + 2), strings = n + data.u16(n + 4)
        for i in 0..<count {
            let r = n + 6 + 12 * i
            if data.u16(r) == 3 && data.u16(r + 6) == id {
                let len = data.u16(r + 8), off = data.u16(r + 10)
                var units: [UInt16] = []
                for k in stride(from: 0, to: len, by: 2) { units.append(UInt16(data.u16(strings + off + k))) }
                return String(decoding: units, as: UTF16.self)
            }
        }
        return nil
    }

    // MARK: glyf

    func glyphRange(_ gid: Int) -> (off: Int, len: Int) {
        guard gid >= 0 && gid < numGlyphs else { return (0, 0) }
        let l = tables["loca"]!.off, g = tables["glyf"]!.off
        let a: Int, b: Int
        if indexToLocFormat == 0 { a = data.u16(l + 2 * gid) * 2; b = data.u16(l + 2 * gid + 2) * 2 }
        else { a = data.u32(l + 4 * gid); b = data.u32(l + 4 * gid + 4) }
        return b > a ? (g + a, b - a) : (0, 0)
    }

    struct Component {
        var gid: Int
        var flags: Int
        var dx: Double, dy: Double          // offset (or point indices when !argsAreXY)
        var argsAreXY: Bool
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0  // 2x2 transform
    }

    enum RawGlyph {
        case empty
        case simple(Outline)
        case composite([Component])
    }

    func rawGlyph(_ gid: Int) -> RawGlyph {
        let (o, len) = glyphRange(gid)
        if len == 0 { return .empty }
        let nc = data.i16(o)
        if nc >= 0 { return .simple(parseSimple(o, nc)) }
        var comps: [Component] = []
        var p = o + 10
        while true {
            let flags = data.u16(p), cg = data.u16(p + 2)
            p += 4
            var c = Component(gid: cg, flags: flags, dx: 0, dy: 0, argsAreXY: flags & 0x2 != 0)
            if flags & 0x1 != 0 {
                c.dx = Double(c.argsAreXY ? data.i16(p) : data.u16(p)); c.dy = Double(c.argsAreXY ? data.i16(p + 2) : data.u16(p + 2)); p += 4
            } else {
                c.dx = Double(c.argsAreXY ? data.i8(p) : data.u8(p)); c.dy = Double(c.argsAreXY ? data.i8(p + 1) : data.u8(p + 1)); p += 2
            }
            if flags & 0x8 != 0 { c.a = data.f2dot14(p); c.d = c.a; p += 2 }
            else if flags & 0x40 != 0 { c.a = data.f2dot14(p); c.d = data.f2dot14(p + 2); p += 4 }
            else if flags & 0x80 != 0 { c.a = data.f2dot14(p); c.b = data.f2dot14(p + 2); c.c = data.f2dot14(p + 4); c.d = data.f2dot14(p + 6); p += 8 }
            comps.append(c)
            if flags & 0x20 == 0 { break }
        }
        return .composite(comps)
    }

    func xMin(_ gid: Int) -> Int {
        let (o, len) = glyphRange(gid)
        return len == 0 ? 0 : data.i16(o + 2)
    }

    private func parseSimple(_ o: Int, _ nc: Int) -> Outline {
        var out = Outline()
        if nc == 0 { return out }
        for i in 0..<nc { out.ends.append(data.u16(o + 10 + 2 * i)) }
        let n = out.ends.last! + 1
        let insLen = data.u16(o + 10 + 2 * nc)
        var p = o + 12 + 2 * nc + insLen
        var flags = [UInt8](repeating: 0, count: n)
        var i = 0
        while i < n {
            let f = UInt8(data.u8(p)); p += 1
            flags[i] = f; i += 1
            if f & 0x8 != 0 {
                var r = data.u8(p); p += 1
                while r > 0 && i < n { flags[i] = f; i += 1; r -= 1 }
            }
        }
        out.x = [Double](repeating: 0, count: n)
        out.y = [Double](repeating: 0, count: n)
        out.on = flags.map { $0 & 1 != 0 }
        var v = 0
        for k in 0..<n {
            let f = flags[k]
            if f & 0x2 != 0 { let dv = data.u8(p); p += 1; v += f & 0x10 != 0 ? dv : -dv }
            else if f & 0x10 == 0 { v += data.i16(p); p += 2 }
            out.x[k] = Double(v)
        }
        v = 0
        for k in 0..<n {
            let f = flags[k]
            if f & 0x4 != 0 { let dv = data.u8(p); p += 1; v += f & 0x20 != 0 ? dv : -dv }
            else if f & 0x20 == 0 { v += data.i16(p); p += 2 }
            out.y[k] = Double(v)
        }
        return out
    }
}
