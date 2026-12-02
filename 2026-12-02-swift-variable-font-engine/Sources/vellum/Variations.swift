// Variations.swift — OpenType Font Variations: fvar axes, avar remapping,
// gvar tuple variations with IUP, ItemVariationStore / HVAR, and the Instance
// type that turns a design-space location into concrete outlines and metrics.

import Foundation

struct Axis {
    let tag: String
    let min: Double, def: Double, max: Double
    let name: String
}

struct NamedInstance {
    let name: String
    let coords: [Double]   // design (user) coordinates, one per axis
}

/// One region factor, shared by gvar tuples and ItemVariationStore regions.
/// Follows the OpenType spec (and fontTools' supportScalar) exactly,
/// including the "malformed region means ignore this axis" rules.
@inline(__always)
func axisFactor(_ v: Double, start: Double, peak: Double, end: Double) -> Double {
    if peak == 0 { return 1 }
    if start > peak || peak > end { return 1 }
    if start < 0 && end > 0 { return 1 }
    if v == peak { return 1 }
    if v <= start || end <= v { return 0 }
    return v < peak ? (v - start) / (peak - start) : (v - end) / (peak - end)
}

/// Quantize to F2Dot14 the way the spec (and FreeType/HarfBuzz) do.
@inline(__always) func f2d14(_ v: Double) -> Double { (v * 16384).rounded() / 16384 }

// MARK: - gvar

struct TupleVariation {
    var peak: [Double]
    var start: [Double]
    var end: [Double]
    var points: [Int]?      // nil = every point
    var dx: [Double]
    var dy: [Double]

    func scalar(_ coords: [Double]) -> Double {
        var s = 1.0
        for i in 0..<peak.count {
            s *= axisFactor(coords[i], start: start[i], peak: peak[i], end: end[i])
            if s == 0 { return 0 }
        }
        return s
    }
}

final class Gvar {
    let d: Bytes
    let axisCount: Int
    let shared: [[Double]]
    let dataStart: Int
    var offsets: [Int] = []

    init(_ d: Bytes, _ o: Int, glyphs: Int) {
        self.d = d
        let axisCount = d.u16(o + 4)
        self.axisCount = axisCount
        let sharedCount = d.u16(o + 6), sharedOff = o + d.u32(o + 8)
        let glyphCount = d.u16(o + 12), flags = d.u16(o + 14)
        dataStart = o + d.u32(o + 16)
        var s: [[Double]] = []
        for i in 0..<sharedCount {
            s.append((0..<axisCount).map { d.f2dot14(sharedOff + 2 * (i * axisCount + $0)) })
        }
        shared = s
        for i in 0...min(glyphCount, glyphs) {
            offsets.append(flags & 1 != 0 ? d.u32(o + 20 + 4 * i) : d.u16(o + 20 + 2 * i) * 2)
        }
    }

    /// Decode every tuple variation for a glyph with `numPoints` points
    /// (including the four phantom points).
    func variations(_ gid: Int, numPoints: Int) -> [TupleVariation] {
        guard gid + 1 < offsets.count else { return [] }
        let start = dataStart + offsets[gid], end = dataStart + offsets[gid + 1]
        if end <= start { return [] }
        let countWord = d.u16(start)
        let count = countWord & 0x0FFF
        var serialized = start + d.u16(start + 2)
        var sharedPoints: [Int]?? = nil
        if countWord & 0x8000 != 0 {
            let (pts, next) = readPoints(serialized, numPoints)
            sharedPoints = .some(pts); serialized = next
        }
        var out: [TupleVariation] = []
        var h = start + 4
        for _ in 0..<count {
            let size = d.u16(h), idx = d.u16(h + 2)
            h += 4
            var peak: [Double]
            if idx & 0x8000 != 0 {
                peak = (0..<axisCount).map { d.f2dot14(h + 2 * $0) }; h += 2 * axisCount
            } else {
                peak = shared[idx & 0x0FFF]
            }
            var lo = peak.map { Swift.min($0, 0) }, hi = peak.map { Swift.max($0, 0) }
            if idx & 0x4000 != 0 {
                lo = (0..<axisCount).map { d.f2dot14(h + 2 * $0) }; h += 2 * axisCount
                hi = (0..<axisCount).map { d.f2dot14(h + 2 * $0) }; h += 2 * axisCount
            }
            var p = serialized
            var pts: [Int]?
            if idx & 0x2000 != 0 { (pts, p) = readPoints(p, numPoints) }
            else if let sp = sharedPoints { pts = sp }
            else { pts = nil }
            let n = pts?.count ?? numPoints
            let (xs, p2) = readDeltas(p, n)
            let (ys, _) = readDeltas(p2, n)
            out.append(TupleVariation(peak: peak, start: lo, end: hi, points: pts, dx: xs, dy: ys))
            serialized += size
        }
        return out
    }

    /// Packed point numbers. Returns nil for "all points".
    private func readPoints(_ p0: Int, _ numPoints: Int) -> ([Int]?, Int) {
        var p = p0
        var count = d.u8(p); p += 1
        if count == 0 { return (nil, p) }
        if count & 0x80 != 0 { count = (count & 0x7F) << 8 | d.u8(p); p += 1 }
        var pts: [Int] = []
        pts.reserveCapacity(count)
        var last = 0
        while pts.count < count {
            let ctl = d.u8(p); p += 1
            let run = (ctl & 0x7F) + 1
            for _ in 0..<run where pts.count < count {
                if ctl & 0x80 != 0 { last += d.u16(p); p += 2 } else { last += d.u8(p); p += 1 }
                pts.append(last)
            }
        }
        return (pts, p)
    }

    private func readDeltas(_ p0: Int, _ n: Int) -> ([Double], Int) {
        var p = p0
        var out: [Double] = []
        out.reserveCapacity(n)
        while out.count < n {
            let ctl = d.u8(p); p += 1
            let run = (ctl & 0x3F) + 1
            let kind = ctl & 0xC0
            for _ in 0..<run where out.count < n {
                switch kind {
                case 0x80: out.append(0)
                case 0x40: out.append(Double(d.i16(p))); p += 2
                case 0xC0: out.append(Double(d.i32(p))); p += 4
                default: out.append(Double(d.i8(p))); p += 1
                }
            }
        }
        return (out, p)
    }
}

/// Interpolate Untouched Points (OpenType spec "Inferred deltas for un-referenced
/// point numbers"), per contour, per axis, against the ORIGINAL coordinates.
func iup(dx: inout [Double], dy: inout [Double], touched: [Bool], ox: [Double], oy: [Double], ends: [Int]) {
    var startIdx = 0
    for end in ends {
        let idx = Array(startIdx...end).filter { touched[$0] }
        defer { startIdx = end + 1 }
        if idx.isEmpty || idx.count == end - startIdx + 1 { continue }
        for (k, p1) in idx.enumerated() {
            let p2 = idx[(k + 1) % idx.count]
            // untouched points strictly between p1 and p2 (cyclically)
            var i = p1 == end ? startIdx : p1 + 1
            while i != p2 {
                dx[i] = interp(ox[i], ox[p1], ox[p2], dx[p1], dx[p2])
                dy[i] = interp(oy[i], oy[p1], oy[p2], dy[p1], dy[p2])
                i = i == end ? startIdx : i + 1
            }
        }
    }
}

@inline(__always)
private func interp(_ v: Double, _ a1: Double, _ a2: Double, _ d1: Double, _ d2: Double) -> Double {
    if a1 == a2 { return d1 == d2 ? d1 : 0 }
    var x1 = a1, x2 = a2, e1 = d1, e2 = d2
    if x1 > x2 { swap(&x1, &x2); swap(&e1, &e2) }
    if v <= x1 { return e1 }
    if v >= x2 { return e2 }
    return e1 + (v - x1) * (e2 - e1) / (x2 - x1)
}

// MARK: - ItemVariationStore (HVAR, GDEF/GPOS device deltas)

final class ItemVariationStore {
    var regions: [[(s: Double, p: Double, e: Double)]] = []
    var data: [(regionIndexes: [Int], rows: [[Int]])] = []

    init(_ d: Bytes, _ o: Int) {
        let rl = o + d.u32(o + 2)
        let axisCount = d.u16(rl), regionCount = d.u16(rl + 2)
        for r in 0..<regionCount {
            var reg: [(Double, Double, Double)] = []
            for a in 0..<axisCount {
                let q = rl + 4 + 6 * (r * axisCount + a)
                reg.append((d.f2dot14(q), d.f2dot14(q + 2), d.f2dot14(q + 4)))
            }
            regions.append(reg)
        }
        let n = d.u16(o + 6)
        for i in 0..<n {
            let v = o + d.u32(o + 8 + 4 * i)
            let itemCount = d.u16(v), wdc = d.u16(v + 2), ric = d.u16(v + 4)
            let longWords = wdc & 0x8000 != 0, words = wdc & 0x7FFF
            let ri = (0..<ric).map { d.u16(v + 6 + 2 * $0) }
            var p = v + 6 + 2 * ric
            var rows: [[Int]] = []
            rows.reserveCapacity(itemCount)
            for _ in 0..<itemCount {
                var row: [Int] = []
                for c in 0..<ric {
                    if c < words { if longWords { row.append(d.i32(p)); p += 4 } else { row.append(d.i16(p)); p += 2 } }
                    else { if longWords { row.append(d.i16(p)); p += 2 } else { row.append(d.i8(p)); p += 1 } }
                }
                rows.append(row)
            }
            data.append((ri, rows))
        }
    }

    func regionScalar(_ r: Int, _ coords: [Double]) -> Double {
        var s = 1.0
        for (a, f) in regions[r].enumerated() {
            s *= axisFactor(a < coords.count ? coords[a] : 0, start: f.s, peak: f.p, end: f.e)
            if s == 0 { return 0 }
        }
        return s
    }

    /// HarfBuzz evaluates deltas in single precision on integer F2Dot14
    /// coordinates; doing the same reproduces its rounding of .5 cases.
    func deltaF32(outer: Int, inner: Int, _ coords: [Double]) -> Double {
        guard outer < data.count, inner < data[outer].rows.count else { return 0 }
        let (ri, rows) = data[outer]
        var t: Float = 0
        for (k, r) in ri.enumerated() {
            var v: Float = 1
            for (a, f) in regions[r].enumerated() {
                let c = Int((a < coords.count ? coords[a] : 0) * 16384), st = Int(f.s * 16384), pk = Int(f.p * 16384), en = Int(f.e * 16384)
                var fac: Float
                if st > pk || pk > en { fac = 1 }
                else if st < 0 && en > 0 && pk != 0 { fac = 1 }
                else if pk == 0 || c == pk { fac = 1 }
                else if c <= st || en <= c { fac = 0 }
                else if c < pk { fac = Float(c - st) / Float(pk - st) }
                else { fac = Float(en - c) / Float(en - pk) }
                if fac == 0 { v = 0; break }
                v *= fac
            }
            t += v * Float(rows[inner][k])
        }
        return Double(t)
    }

    func delta(outer: Int, inner: Int, _ coords: [Double]) -> Double {
        guard outer < data.count, inner < data[outer].rows.count else { return 0 }
        let (ri, rows) = data[outer]
        var t = 0.0
        for (k, r) in ri.enumerated() where rows[inner][k] != 0 {
            t += Double(rows[inner][k]) * regionScalar(r, coords)
        }
        return t
    }
}

struct DeltaSetIndexMap {
    var entries: [(outer: Int, inner: Int)] = []
    init(_ d: Bytes, _ o: Int) {
        let fmt = d.u8(o), ef = d.u8(o + 1)
        let count = fmt == 0 ? d.u16(o + 2) : d.u32(o + 2)
        var p = o + (fmt == 0 ? 4 : 6)
        let size = ((ef & 0x30) >> 4) + 1, innerBits = (ef & 0x0F) + 1
        for _ in 0..<count {
            var v = 0
            for _ in 0..<size { v = v << 8 | d.u8(p); p += 1 }
            entries.append((v >> innerBits, v & ((1 << innerBits) - 1)))
        }
    }
    func map(_ i: Int) -> (outer: Int, inner: Int) {
        if entries.isEmpty { return (0, i) }
        return entries[min(i, entries.count - 1)]
    }
}

extension Font {
    func parseVariations() throws {
        guard let f = table("fvar") else { return }
        let axesOff = f + data.u16(f + 4), axisCount = data.u16(f + 8), axisSize = data.u16(f + 10)
        let instCount = data.u16(f + 12), instSize = data.u16(f + 14)
        for i in 0..<axisCount {
            let a = axesOff + axisSize * i
            axes.append(Axis(tag: data.tag(a), min: data.fixed(a + 4), def: data.fixed(a + 8), max: data.fixed(a + 12),
                             name: nameString(data.u16(a + 18)) ?? data.tag(a)))
        }
        let instOff = axesOff + axisSize * axisCount
        for i in 0..<instCount {
            let r = instOff + instSize * i
            instances.append(NamedInstance(name: nameString(data.u16(r)) ?? "instance \(i)",
                                           coords: (0..<axisCount).map { data.fixed(r + 4 + 4 * $0) }))
        }
        if let a = table("avar") {
            var p = a + 8
            for _ in 0..<data.u16(a + 6) {
                let n = data.u16(p); p += 2
                var seg: [(Double, Double)] = []
                for _ in 0..<n { seg.append((data.f2dot14(p), data.f2dot14(p + 2))); p += 4 }
                avar.append(seg)
            }
        }
        if let g = table("gvar") { gvar = Gvar(data, g, glyphs: numGlyphs) }
        if let h = table("HVAR") {
            let store = ItemVariationStore(data, h + data.u32(h + 4))
            let m = data.u32(h + 8)
            hvar = (store, m == 0 ? nil : DeltaSetIndexMap(data, h + m))
        }
    }

    /// Design-space coordinates -> normalized, avar-mapped F2Dot14 coordinates.
    ///
    /// Current OpenType (and FreeType/HarfBuzz) keep 16.16 precision through
    /// the avar mapping and round to 2.14 only at the end; rounding to 2.14
    /// before avar shifts some locations by one unit. Arithmetic is single
    /// precision, as in both reference implementations.
    func normalize(_ design: [Double]) -> [Double] {
        axes.enumerated().map { i, ax in
            let mn = Float(ax.min), df = Float(ax.def), mx = Float(ax.max)
            let v = Swift.max(mn, Swift.min(mx, Float(design[i])))
            var n: Float = 0
            if v < df { n = (v - df) / (df - mn) } else if v > df { n = (v - df) / (mx - df) }
            var v16 = Int((Double(n * 65536) + 0.5).rounded(.down))
            if i < avar.count && avar[i].count >= 2 {
                v16 = Int((Double(avarMap(avar[i], Float(v16) / 65536) * 65536) + 0.5).rounded(.down))
            }
            return Double((v16 + 2) >> 2) / 16384
        }
    }

    private func avarMap(_ m: [(from: Double, to: Double)], _ value: Float) -> Float {
        if let e = m.first(where: { Float($0.from) == value }) { return Float(e.to) }
        var k = 0
        while k < m.count && value >= Float(m[k].from) { k += 1 }
        if k == 0 { return value - Float(m[0].from) + Float(m[0].to) }
        if k == m.count { return value - Float(m[k - 1].from) + Float(m[k - 1].to) }
        let (a, b) = (m[k - 1], m[k])
        let denom = Float(b.from) - Float(a.from)
        return Float(a.to) + ((Float(b.to) - Float(a.to)) * (value - Float(a.from))) / denom
    }

    /// Parse "wght=700,wdth=80" into a design location (defaults elsewhere).
    func designLocation(_ spec: String) throws -> [Double] {
        var loc = axes.map { $0.def }
        for part in spec.split(separator: ",") where !part.isEmpty {
            let kv = part.split(separator: "=")
            guard kv.count == 2, let v = Double(kv[1]) else { throw FontError("bad variation '\(part)'") }
            guard let i = axes.firstIndex(where: { $0.tag == String(kv[0]) }) else {
                throw FontError("font has no '\(kv[0])' axis (axes: \(axes.map { $0.tag }.joined(separator: ",")))")
            }
            loc[i] = v
        }
        return loc
    }
}

// MARK: - Instance

/// A font at one point of its design space. Static fonts are just an Instance
/// with no coordinates.
final class Instance {
    let font: Font
    let coords: [Double]           // normalized
    /// Round each variation delta to whole font units where HarfBuzz does
    /// (HVAR advances, GPOS device deltas). Outlines always stay fractional.
    var integerMetrics = true
    private var cache: [Int: (Outline, Double, Double)] = [:]

    init(_ font: Font, normalized: [Double]) {
        self.font = font
        self.coords = normalized
    }
    convenience init(_ font: Font, design: [Double]? = nil) {
        self.init(font, normalized: font.axes.isEmpty ? [] : font.normalize(design ?? font.axes.map { $0.def }))
    }
    var isDefault: Bool { coords.allSatisfy { $0 == 0 } }

    /// Outline (font units, composites resolved) of a glyph at this location.
    /// As FreeType does, the glyph is translated so that its (varied) left
    /// phantom point sits at the origin; this only matters when a glyph's
    /// header xMin disagrees with its hmtx left side bearing.
    func outline(_ gid: Int) -> Outline {
        var (o, _, pp1) = load(gid, depth: 0)
        if pp1 != 0 { for i in 0..<o.x.count { o.x[i] -= pp1 } }
        return o
    }

    /// Horizontal advance in font units.
    func advance(_ gid: Int) -> Double {
        let base = Double(font.advance(gid))
        if isDefault { return base }
        if let (store, map) = font.hvar {
            let (o, i) = map?.map(gid) ?? (0, gid)
            if integerMetrics { return base + (store.deltaF32(outer: o, inner: i, coords) + 0.5).rounded(.down) }
            return base + store.delta(outer: o, inner: i, coords)
        }
        if font.gvar != nil { return load(gid, depth: 0).1 }
        return base
    }

    /// Returns the outline, the phantom-point advance and phantom point 1's x.
    private func load(_ gid: Int, depth: Int) -> (Outline, Double, Double) {
        if let c = cache[gid] { return c }
        let adv0 = Double(font.advance(gid))
        // phantom point 1 from the header bbox, exactly like FreeType and fontTools
        let pp1x = Double(font.xMin(gid) - font.lsb(gid))
        var result: (Outline, Double, Double)
        switch font.rawGlyph(gid) {
        case .empty:
            var dAdv = 0.0, dPP1 = 0.0
            if let g = font.gvar, !isDefault {
                for t in g.variations(gid, numPoints: 4) {
                    let s = t.scalar(coords); if s == 0 { continue }
                    let ix = t.points ?? [0, 1, 2, 3]
                    for (k, p) in ix.enumerated() {
                        if p == 0 { dAdv -= s * t.dx[k]; dPP1 += s * t.dx[k] } else if p == 1 { dAdv += s * t.dx[k] }
                    }
                }
            }
            result = (Outline(), adv0 + dAdv, 0)
        case .simple(var o):
            let n = o.x.count
            var pxs = o.x + [pp1x, pp1x + adv0, 0, 0]
            var pys = o.y + [0, 0, 0, 0]
            if let g = font.gvar, !isDefault {
                let ox = pxs, oy = pys
                let ends = o.ends + [n, n + 1, n + 2, n + 3]
                for t in g.variations(gid, numPoints: n + 4) {
                    let s = t.scalar(coords); if s == 0 { continue }
                    if let pts = t.points {
                        var dx = [Double](repeating: 0, count: n + 4), dy = dx
                        var touched = [Bool](repeating: false, count: n + 4)
                        for (k, p) in pts.enumerated() where p < n + 4 {
                            dx[p] = t.dx[k]; dy[p] = t.dy[k]; touched[p] = true
                        }
                        iup(dx: &dx, dy: &dy, touched: touched, ox: ox, oy: oy, ends: ends)
                        for i in 0..<(n + 4) { pxs[i] += s * dx[i]; pys[i] += s * dy[i] }
                    } else {
                        for i in 0..<(n + 4) { pxs[i] += s * t.dx[i]; pys[i] += s * t.dy[i] }
                    }
                }
            }
            o.x = Array(pxs[0..<n]); o.y = Array(pys[0..<n])
            result = (o, pxs[n + 1] - pxs[n], pxs[n])
        case .composite(var comps):
            let n = comps.count
            var dAdv = 0.0, dPP1 = 0.0
            if let g = font.gvar, !isDefault {
                for t in g.variations(gid, numPoints: n + 4) {
                    let s = t.scalar(coords); if s == 0 { continue }
                    let ix = t.points ?? Array(0..<(n + 4))
                    for (k, p) in ix.enumerated() {
                        if p < n { if comps[p].argsAreXY { comps[p].dx += s * t.dx[k]; comps[p].dy += s * t.dy[k] } }
                        else if p == n { dAdv -= s * t.dx[k]; dPP1 += s * t.dx[k] }
                        else if p == n + 1 { dAdv += s * t.dx[k] }
                    }
                }
            }
            var out = Outline()
            if depth < 16 {
                for c in comps {
                    var co = load(c.gid, depth: depth + 1).0
                    for i in 0..<co.x.count {
                        let x = co.x[i], y = co.y[i]
                        co.x[i] = c.a * x + c.c * y
                        co.y[i] = c.b * x + c.d * y
                    }
                    var ox = c.dx, oy = c.dy
                    if !c.argsAreXY {
                        let pi = Int(c.dx), ci = Int(c.dy)
                        if pi < out.x.count && ci < co.x.count { ox = out.x[pi] - co.x[ci]; oy = out.y[pi] - co.y[ci] } else { ox = 0; oy = 0 }
                    } else if c.flags & 0x800 != 0 && c.flags & 0x1000 == 0 {
                        (ox, oy) = (c.a * c.dx + c.c * c.dy, c.b * c.dx + c.d * c.dy)
                    }
                    for i in 0..<co.x.count { co.x[i] += ox; co.y[i] += oy }
                    out.append(co)
                }
            }
            result = (out, adv0 + dAdv, pp1x + dPP1)
        }
        cache[gid] = result
        return result
    }
}
