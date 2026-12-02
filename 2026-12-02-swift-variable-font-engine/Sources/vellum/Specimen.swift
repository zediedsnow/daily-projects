// Specimen.swift — text drawing on the canvas, `render`, and the specimen sheet.

import Foundation

/// Shape and draw a string with its baseline at canvas row `baseline`.
/// Returns the advance width in pixels.
@discardableResult
func drawText(_ c: Canvas, _ inst: Instance, _ text: String, ppem: Double, x: Double, baseline: Double,
              color: RGB, alpha: Double = 1, colorAt: ((Int, Int) -> RGB)? = nil) -> Double {
    let glyphs = Shaper(inst).shape(text)
    let s = ppem / Double(inst.font.unitsPerEm)
    var p = Path()
    var pen = x
    for g in glyphs {
        p.add(inst.outline(g.gid), scale: s, dx: pen + g.xOffset * s, dy: Double(c.height) - baseline + g.yOffset * s)
        pen += g.xAdvance * s
    }
    c.blend(rasterize(p), color, alpha: alpha, colorAt: colorAt)
    return pen - x
}

func measure(_ inst: Instance, _ text: String, ppem: Double) -> Double {
    Shaper(inst).shape(text).reduce(0) { $0 + $1.xAdvance } * ppem / Double(inst.font.unitsPerEm)
}

func renderText(_ inst: Instance, _ text: String, ppem: Double) -> [UInt8] {
    let f = inst.font
    let s = ppem / Double(f.unitsPerEm)
    let pad = ppem * 0.25
    let w = Int((measure(inst, text, ppem: ppem) + 2 * pad).rounded(.up))
    let h = Int((Double(f.ascender - f.descender) * s + 2 * pad).rounded(.up))
    let c = Canvas(max(1, w), max(1, h), background: RGB(1, 1, 1))
    drawText(c, inst, text, ppem: ppem, x: pad, baseline: pad + Double(f.ascender) * s, color: RGB(0.07, 0.07, 0.09))
    return c.png()
}

// MARK: - specimen sheet

func makeSpecimen(_ fonts: [Font]) -> [UInt8] {
    let W = 1600, H = 1720
    let bg = RGB(hex: 0x14161c), ink = RGB(hex: 0xECE7DC), dim = RGB(hex: 0x8A8F9C), accent = RGB(hex: 0xF2A65A)
    let c = Canvas(W, H, background: bg)
    let main = fonts[0]
    let secondary = fonts.count > 1 ? Array(fonts[1...]) : []
    func loc(_ f: Font, _ kv: [String: Double]) -> Instance {
        Instance(f, design: f.axes.map { kv[$0.tag] ?? $0.def })
    }
    let hasW = main.axes.contains { $0.tag == "wght" }, hasWd = main.axes.contains { $0.tag == "wdth" }
    let wMin = main.axes.first { $0.tag == "wght" }?.min ?? 400, wMax = main.axes.first { $0.tag == "wght" }?.max ?? 400
    let label = loc(main, ["wght": 500])
    let mono = loc(main, ["wght": 400])

    // Title: every letter at a different weight, colour following weight.
    let title = "vellum"
    var x = 70.0
    let tSize = 190.0
    for (i, ch) in title.enumerated() {
        let t = Double(i) / Double(title.count - 1)
        let inst = loc(main, ["wght": wMin + (wMax - wMin) * t, "wdth": 100])
        x += drawText(c, inst, String(ch), ppem: tSize, x: x, baseline: 210, color: RGB(hex: 0x6EA8FE).mix(accent, t))
    }
    drawText(c, label, "a TrueType variable-font engine, written from scratch in Swift", ppem: 34, x: 74, baseline: 270, color: ink)
    drawText(c, mono, "gvar + IUP · avar · HVAR · GPOS kerning with variation deltas · exact-area rasterizer · own PNG encoder",
             ppem: 22, x: 75, baseline: 308, color: dim)

    // Weight waterfall.
    var y = 380.0
    drawText(c, label, "WEIGHT AXIS · \(main.familyName)", ppem: 18, x: 75, baseline: y, color: accent)
    y += 46
    let weights: [Double] = hasW ? stride(from: wMin, through: wMax, by: (wMax - wMin) / 8).map { $0 } : [400]
    for w in weights {
        let inst = loc(main, ["wght": w])
        drawText(c, mono, String(Int(w.rounded())), ppem: 18, x: 75, baseline: y, color: dim)
        drawText(c, inst, "Sphinx of black quartz, judge my vow — AVATAR Wave 1/4", ppem: 36, x: 140, baseline: y + 2, color: ink)
        y += 47
    }

    // Width axis, if any.
    if hasWd {
        y += 18
        drawText(c, label, "WIDTH AXIS · wdth 75 to 100 at wght 700", ppem: 18, x: 75, baseline: y, color: accent)
        y += 70
        var xx = 75.0
        for wd in [75.0, 81.25, 87.5, 93.75, 100] {
            let inst = loc(main, ["wght": 700, "wdth": wd])
            xx += drawText(c, inst, "Width ", ppem: 64, x: xx, baseline: y, color: RGB(hex: 0x6EA8FE).mix(ink, (wd - 75) / 25))
        }
        y += 30
    }

    // Outline panel: one glyph at the weight extremes with its points and the
    // per-point variation deltas drawn as arrows.
    let panelTop = y + 30, panelH = 470.0, panelX = 75.0, panelW = 560.0
    c.fill(Int(panelX), Int(panelTop), Int(panelW), Int(panelH), RGB(hex: 0x1C1F27))
    drawText(c, label, "gvar DELTAS · 'a' from wght \(Int(wMin)) to \(Int(wMax))", ppem: 18, x: panelX + 18, baseline: panelTop + 32, color: accent)
    let ga = main.glyphID("a")
    let lo = loc(main, ["wght": wMin]).outline(ga), hi = loc(main, ["wght": wMax]).outline(ga)
    let gs = 580.0 / Double(main.unitsPerEm)
    let ox = panelX + 150, oy = panelTop + panelH - 62
    func P(_ o: Outline, _ i: Int) -> (Double, Double) { (ox + o.x[i] * gs, oy - o.y[i] * gs) }
    // filled heavy instance, faint
    var heavy = Path(); heavy.add(hi, scale: gs, dx: ox, dy: Double(H) - oy)
    c.blend(rasterize(heavy), RGB(hex: 0x6EA8FE), alpha: 0.18)
    // light instance outline as strokes
    for (path, col, wdt) in [(lo, ink, 1.6), (hi, RGB(hex: 0x6EA8FE), 1.2)] {
        var start = 0
        for end in path.ends {
            for i in start...end {
                let j = i == end ? start : i + 1
                let a = P(path, i), b = P(path, j)
                c.fill({ $0.segment(a.0, a.1, b.0, b.1, width: wdt) }, col, alpha: 0.85)
            }
            start = end + 1
        }
    }
    if lo.x.count == hi.x.count {
        for i in 0..<lo.x.count {
            let a = P(lo, i), b = P(hi, i)
            let dx = b.0 - a.0, dy = b.1 - a.1, l = (dx * dx + dy * dy).squareRoot()
            if l > 4 {
                c.fill({ $0.segment(a.0, a.1, b.0 - dx / l * 4, b.1 - dy / l * 4, width: 1.1) }, accent, alpha: 0.9)
                let ux = dx / l, uy = dy / l
                c.fill({ $0.polygon([(b.0, b.1), (b.0 - ux * 7 - uy * 3.5, b.1 - uy * 7 + ux * 3.5), (b.0 - ux * 7 + uy * 3.5, b.1 - uy * 7 - ux * 3.5)]) }, accent)
            }
            c.fill({ $0.disc(a.0, a.1, lo.on[i] ? 3.2 : 2.4) }, lo.on[i] ? ink : dim)
        }
    }
    drawText(c, mono, "\(lo.x.count) points · off-curve in grey", ppem: 15, x: panelX + 18, baseline: panelTop + panelH - 16, color: dim)

    // Kerning panel: same pairs, kerning off vs on.
    let kx = panelX + panelW + 30, kw = Double(W) - kx - 75
    c.fill(Int(kx), Int(panelTop), Int(kw), Int(panelH), RGB(hex: 0x1C1F27))
    drawText(c, label, "GPOS PAIR KERNING · off / on", ppem: 18, x: kx + 18, baseline: panelTop + 32, color: accent)
    let kInst = loc(main, ["wght": 800])
    let kText = "AVATAR Toyota WAVY"
    let noKern = Shaper(kInst); noKern.features = []
    var pen = kx + 22
    var pk = Path()
    let ks = 70.0 / Double(main.unitsPerEm)
    for g in noKern.shape(kText) { pk.add(kInst.outline(g.gid), scale: ks, dx: pen, dy: Double(H) - (panelTop + 150)); pen += g.xAdvance * ks }
    c.blend(rasterize(pk), dim)
    drawText(c, mono, "kern off", ppem: 15, x: kx + 22, baseline: panelTop + 72, color: dim)
    drawText(c, mono, "kern on", ppem: 15, x: kx + 22, baseline: panelTop + 192, color: dim)
    drawText(c, kInst, kText, ppem: 70, x: kx + 22, baseline: panelTop + 270, color: ink)
    let kerned = Shaper(kInst).shape(kText)
    let pairs = zip(kerned, noKern.shape(kText)).filter { $0.xAdvance != $1.xAdvance }.count
    drawText(c, mono, "\(pairs) of \(kText.count) advances adjusted at wght 800 (incl. variation deltas)", ppem: 17, x: kx + 22, baseline: panelTop + 330, color: dim)
    drawText(c, mono, "lookups: \(Shaper(kInst).lookups().map(String.init).joined(separator: ", "))", ppem: 15, x: kx + 22, baseline: panelTop + panelH - 16, color: dim)

    // Other fonts in the set, 2 x 2.
    y = panelTop + panelH + 105
    for (k, f) in secondary.prefix(4).enumerated() {
        let wa = f.axes.first { $0.tag == "wght" }
        let col = Double(k % 2) * (Double(W) / 2 - 40), row = Double(k / 2) * 100
        var xx = 75.0 + col
        drawText(c, label, f.familyName.uppercased() + (wa.map { "  ·  wght \(Int($0.min)) to \(Int($0.max))" } ?? ""),
                 ppem: 16, x: xx, baseline: y + row - 46, color: accent)
        for j in 0..<4 {
            let w = wa.map { $0.min + ($0.max - $0.min) * Double(j) / 3 } ?? 400
            let inst = Instance(f, design: f.axes.map { $0.tag == "wght" ? w : $0.def })
            xx += drawText(c, inst, ["Quiet ", "glyphs ", "bend ", "boldly"][j], ppem: 42, x: xx, baseline: y + row, color: ink.mix(RGB(hex: 0x6EA8FE), Double(j) / 3))
        }
    }
    return c.png()
}
