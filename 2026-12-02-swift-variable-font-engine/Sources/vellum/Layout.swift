// Layout.swift — horizontal shaping for simple scripts: cmap lookup, advances
// (with HVAR), and GPOS pair kerning (PairPos formats 1 and 2, Extension
// lookups, FeatureVariations, VariationIndex device deltas). Falls back to the
// legacy 'kern' table when a font has no GPOS, as HarfBuzz does.

import Foundation

struct GposTable {
    let base: Int
    let scriptList: Int, featureList: Int, lookupList: Int
    let featureVariations: Int?
}

struct PositionedGlyph {
    var gid: Int
    var cluster: Int
    var xAdvance: Double
    var xOffset: Double
    var yOffset: Double = 0
}

extension Font {
    func parseLayout() {
        if let g = table("GDEF") {
            let minor = data.u16(g + 2)
            if minor >= 3 {
                let vs = data.u32(g + 14)
                if vs != 0 { gdefStore = ItemVariationStore(data, g + vs) }
            }
        }
        if let g = table("GPOS") {
            let minor = data.u16(g + 2)
            var fv: Int? = nil
            if minor >= 1 { let o = data.u32(g + 10); if o != 0 { fv = g + o } }
            gpos = GposTable(base: g, scriptList: g + data.u16(g + 4), featureList: g + data.u16(g + 6),
                             lookupList: g + data.u16(g + 8), featureVariations: fv)
        } else if let k = table("kern"), data.u16(k) == 0 {
            // Microsoft-style kern, format 0 subtables
            var p = k + 4
            for _ in 0..<data.u16(k + 2) {
                let len = data.u16(p + 2), cov = data.u16(p + 4)
                if cov >> 8 == 0 && cov & 0x1 != 0 && cov & 0x4 == 0 {
                    let n = data.u16(p + 6)
                    for i in 0..<n {
                        let r = p + 14 + 6 * i
                        legacyKern[UInt32(data.u16(r)) << 16 | UInt32(data.u16(r + 2)), default: 0] += data.i16(r + 4)
                    }
                }
                p += len
            }
        }
    }
}

final class Shaper {
    let inst: Instance
    var font: Font { inst.font }
    var d: Bytes { inst.font.data }
    var features: Set<String> = ["kern", "dist"]
    private var lookupCache: [Int]? = nil

    init(_ inst: Instance) { self.inst = inst }

    // MARK: lookup selection

    /// Lookup indices for the enabled features in the 'latn' (else DFLT)
    /// script's default language system, after applying FeatureVariations for
    /// the current location. Sorted, as HarfBuzz applies them in index order.
    func lookups() -> [Int] {
        if let l = lookupCache { return l }
        guard let g = font.gpos else { lookupCache = []; return [] }
        var langSys: Int? = nil
        let sc = d.u16(g.scriptList)
        var scripts: [String: Int] = [:]
        for i in 0..<sc { scripts[d.tag(g.scriptList + 2 + 6 * i)] = g.scriptList + d.u16(g.scriptList + 2 + 6 * i + 4) }
        if let s = scripts["latn"] ?? scripts["DFLT"] ?? scripts["dflt"] {
            let dl = d.u16(s)
            if dl != 0 { langSys = s + dl }
        }
        guard let ls = langSys else { lookupCache = []; return [] }
        let substitutions = featureSubstitutions(g)
        var featureIdx: [Int] = []
        let req = d.u16(ls + 2)
        if req != 0xFFFF { featureIdx.append(req) }
        for i in 0..<d.u16(ls + 4) { featureIdx.append(d.u16(ls + 6 + 2 * i)) }
        var result = Set<Int>()
        for fi in featureIdx where fi < d.u16(g.featureList) {
            let rec = g.featureList + 2 + 6 * fi
            let tag = d.tag(rec)
            guard features.contains(tag) else { continue }
            let ft = substitutions[fi] ?? (g.featureList + d.u16(rec + 4))
            for k in 0..<d.u16(ft + 2) { result.insert(d.u16(ft + 4 + 2 * k)) }
        }
        lookupCache = result.sorted()
        return lookupCache!
    }

    /// FeatureVariations: the first record whose condition set matches the
    /// normalized location swaps in alternate feature tables.
    private func featureSubstitutions(_ g: GposTable) -> [Int: Int] {
        guard let fv = g.featureVariations else { return [:] }
        let n = d.u32(fv + 4)
        for i in 0..<n {
            let r = fv + 8 + 8 * i
            let cs = d.u32(r), fts = d.u32(r + 4)
            var ok = true
            if cs != 0 {
                let c = fv + cs
                for k in 0..<d.u16(c) {
                    let cond = c + d.u32(c + 2 + 4 * k)
                    guard d.u16(cond) == 1 else { ok = false; break }
                    let ax = d.u16(cond + 2)
                    let v = ax < inst.coords.count ? inst.coords[ax] : 0
                    if v < d.f2dot14(cond + 4) || v > d.f2dot14(cond + 6) { ok = false; break }
                }
            }
            if ok {
                var m: [Int: Int] = [:]
                if fts != 0 {
                    let t = fv + fts
                    for k in 0..<d.u16(t + 4) {
                        let rr = t + 6 + 6 * k
                        m[d.u16(rr)] = t + d.u32(rr + 2)
                    }
                }
                return m
            }
        }
        return [:]
    }

    // MARK: shaping

    func shape(_ text: String) -> [PositionedGlyph] {
        var buf: [PositionedGlyph] = []
        for (i, s) in text.unicodeScalars.enumerated() {
            let g = font.glyphID(s)
            buf.append(PositionedGlyph(gid: g, cluster: i, xAdvance: inst.advance(g), xOffset: 0))
        }
        if font.gpos != nil {
            for li in lookups() { applyLookup(li, &buf) }
        } else if !font.legacyKern.isEmpty && features.contains("kern") {
            for i in 0..<max(0, buf.count - 1) {
                if let k = font.legacyKern[UInt32(buf[i].gid) << 16 | UInt32(buf[i + 1].gid)] { buf[i].xAdvance += Double(k) }
            }
        }
        return buf
    }

    private func applyLookup(_ li: Int, _ buf: inout [PositionedGlyph]) {
        guard let g = font.gpos else { return }
        let lookupList = g.lookupList
        guard li < d.u16(lookupList) else { return }
        let lk = lookupList + d.u16(lookupList + 2 + 2 * li)
        var type = d.u16(lk)
        var subtables: [Int] = (0..<d.u16(lk + 4)).map { lk + d.u16(lk + 6 + 2 * $0) }
        if type == 9 {
            // Extension: every subtable points at a real subtable of one type
            type = subtables.isEmpty ? 0 : d.u16(subtables[0] + 2)
            subtables = subtables.map { $0 + d.u32($0 + 4) }
        }
        guard type == 2 else { return }
        var i = 0
        while i + 1 < buf.count {
            var advanced = false
            for st in subtables {
                if let step = applyPair(st, &buf, i) { i += step; advanced = true; break }
            }
            if !advanced { i += 1 }
        }
    }

    /// Returns how far to move on if the subtable applied at position i.
    private func applyPair(_ st: Int, _ buf: inout [PositionedGlyph], _ i: Int) -> Int? {
        let fmt = d.u16(st)
        let g1 = buf[i].gid, g2 = buf[i + 1].gid
        guard coverageIndex(st + d.u16(st + 2), g1) != nil else { return nil }
        let vf1 = d.u16(st + 4), vf2 = d.u16(st + 6)
        let s1 = valueSize(vf1), s2 = valueSize(vf2)
        var rec1: Int, rec2: Int
        var devBase = st   // device offsets: from the PairSet (fmt 1) or the subtable (fmt 2)
        if fmt == 1 {
            let ci = coverageIndex(st + d.u16(st + 2), g1)!
            guard ci < d.u16(st + 8) else { return nil }
            let ps = st + d.u16(st + 10 + 2 * ci)
            devBase = ps
            let n = d.u16(ps), recSize = 2 + s1 + s2
            var lo = 0, hi = n - 1
            var found: Int? = nil
            while lo <= hi {
                let mid = (lo + hi) / 2
                let r = ps + 2 + recSize * mid
                let sg = d.u16(r)
                if sg == g2 { found = r; break }
                if sg < g2 { lo = mid + 1 } else { hi = mid - 1 }
            }
            guard let r = found else { return nil }
            rec1 = r + 2; rec2 = rec1 + s1
        } else if fmt == 2 {
            let c1 = classOf(st + d.u16(st + 8), g1), c2 = classOf(st + d.u16(st + 10), g2)
            let n1 = d.u16(st + 12), n2 = d.u16(st + 14)
            guard c1 < n1 && c2 < n2 else { return nil }
            rec1 = st + 16 + (c1 * n2 + c2) * (s1 + s2); rec2 = rec1 + s1
        } else { return nil }
        applyValue(devBase, rec1, vf1, &buf[i])
        applyValue(devBase, rec2, vf2, &buf[i + 1])
        return vf2 != 0 ? 2 : 1
    }

    private func valueSize(_ f: Int) -> Int { 2 * (f & 0xFF).nonzeroBitCount }

    private func applyValue(_ base: Int, _ rec: Int, _ f: Int, _ g: inout PositionedGlyph) {
        var p = rec
        if f & 0x1 != 0 { g.xOffset += Double(d.i16(p)); p += 2 }
        if f & 0x2 != 0 { g.yOffset += Double(d.i16(p)); p += 2 }
        if f & 0x4 != 0 { g.xAdvance += Double(d.i16(p)); p += 2 }
        if f & 0x8 != 0 { p += 2 }
        if f & 0x10 != 0 { g.xOffset += device(base, d.u16(p)); p += 2 }
        if f & 0x20 != 0 { g.yOffset += device(base, d.u16(p)); p += 2 }
        if f & 0x40 != 0 { g.xAdvance += device(base, d.u16(p)); p += 2 }
    }

    /// Only VariationIndex tables matter unhinted; classic ppem Device tables
    /// are hinting adjustments and are ignored, as HarfBuzz does for outlines.
    private func device(_ base: Int, _ off: Int) -> Double {
        guard off != 0, !inst.isDefault, let store = font.gdefStore else { return 0 }
        let t = base + off
        guard d.u16(t + 4) == 0x8000 else { return 0 }
        if inst.integerMetrics { return (store.deltaF32(outer: d.u16(t), inner: d.u16(t + 2), inst.coords) + 0.5).rounded(.down) }
        return store.delta(outer: d.u16(t), inner: d.u16(t + 2), inst.coords)
    }

    private func coverageIndex(_ c: Int, _ g: Int) -> Int? {
        let fmt = d.u16(c), n = d.u16(c + 2)
        var lo = 0, hi = n - 1
        if fmt == 1 {
            while lo <= hi {
                let mid = (lo + hi) / 2, v = d.u16(c + 4 + 2 * mid)
                if v == g { return mid }
                if v < g { lo = mid + 1 } else { hi = mid - 1 }
            }
        } else if fmt == 2 {
            while lo <= hi {
                let mid = (lo + hi) / 2, r = c + 4 + 6 * mid
                let s = d.u16(r), e = d.u16(r + 2)
                if g < s { hi = mid - 1 } else if g > e { lo = mid + 1 } else { return d.u16(r + 4) + g - s }
            }
        }
        return nil
    }

    private func classOf(_ c: Int, _ g: Int) -> Int {
        let fmt = d.u16(c)
        if fmt == 1 {
            let start = d.u16(c + 2), n = d.u16(c + 4)
            return g >= start && g < start + n ? d.u16(c + 6 + 2 * (g - start)) : 0
        } else if fmt == 2 {
            var lo = 0, hi = d.u16(c + 2) - 1
            while lo <= hi {
                let mid = (lo + hi) / 2, r = c + 4 + 6 * mid
                let s = d.u16(r), e = d.u16(r + 2)
                if g < s { hi = mid - 1 } else if g > e { lo = mid + 1 } else { return d.u16(r + 4) }
            }
        }
        return 0
    }
}
