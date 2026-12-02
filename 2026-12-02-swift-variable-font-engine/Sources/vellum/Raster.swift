// Raster.swift — exact-area anti-aliased scanline rasterizer, a tiny vector
// path API built on it, a linear-light RGB canvas, and a PNG writer with its
// own LZ77 + fixed-Huffman DEFLATE.

import Foundation

// MARK: - paths

/// Straight segments in pixel space, y pointing UP (font convention).
struct Path {
    var lines: [(Double, Double, Double, Double)] = []
    var minX = Double.infinity, minY = Double.infinity
    var maxX = -Double.infinity, maxY = -Double.infinity
    private var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0
    /// Max distance between a curve and its chords, in pixels. Chords cut
    /// inside convex curves, so this bounds the coverage error: 0.004 px is
    /// about one 8-bit level.
    var tolerance = 0.004

    mutating func extend(_ x: Double, _ y: Double) {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
    mutating func move(_ x: Double, _ y: Double) { close(); cx = x; cy = y; sx = x; sy = y; extend(x, y) }
    mutating func line(_ x: Double, _ y: Double) {
        if x != cx || y != cy { lines.append((cx, cy, x, y)) }
        cx = x; cy = y; extend(x, y)
    }
    mutating func quad(_ qx: Double, _ qy: Double, _ x: Double, _ y: Double) {
        extend(qx, qy)
        // uniform subdivision chosen so the chord error is below tolerance
        let ddx = cx - 2 * qx + x, ddy = cy - 2 * qy + y
        let dd = (ddx * ddx + ddy * ddy).squareRoot()
        let n = max(1, Int((dd / (4 * tolerance)).squareRoot().rounded(.up)))
        let x0 = cx, y0 = cy
        for i in 1...n {
            let t = Double(i) / Double(n), mt = 1 - t
            if i == n { line(x, y) } else {
                line(mt * mt * x0 + 2 * mt * t * qx + t * t * x, mt * mt * y0 + 2 * mt * t * qy + t * t * y)
            }
        }
    }
    mutating func close() { if cx != sx || cy != sy { lines.append((cx, cy, sx, sy)) }; cx = sx; cy = sy }

    /// Append a TrueType outline, scaled and translated into pixel space.
    mutating func add(_ o: Outline, scale: Double, dx: Double, dy: Double) {
        var start = 0
        for end in o.ends {
            defer { start = end + 1 }
            let n = end - start + 1
            if n < 2 { continue }
            @inline(__always) func P(_ i: Int) -> (Double, Double, Bool) {
                let k = start + (i % n)
                return (o.x[k] * scale + dx, o.y[k] * scale + dy, o.on[k])
            }
            // find a starting on-curve point; if none, start at an implied midpoint
            var first = -1
            for i in 0..<n where P(i).2 { first = i; break }
            var sx: Double, sy: Double
            if first >= 0 { (sx, sy) = (P(first).0, P(first).1) }
            else {
                first = 0
                let a = P(n - 1), b = P(0)
                (sx, sy) = ((a.0 + b.0) / 2, (a.1 + b.1) / 2)
                first = -1  // means: begin at the implied point before index 0
            }
            move(sx, sy)
            for k in 0..<n { let p = P(k); extend(p.0, p.1) }
            var i = first >= 0 ? first + 1 : 0
            let stop = first >= 0 ? first + n : n
            var ctrl: (Double, Double)? = nil
            while i <= stop {
                let p = i == stop ? (sx, sy, true) : P(i)
                if p.2 {
                    if let c = ctrl { quad(c.0, c.1, p.0, p.1); ctrl = nil } else { line(p.0, p.1) }
                } else if let c = ctrl {
                    let mx = (c.0 + p.0) / 2, my = (c.1 + p.1) / 2
                    quad(c.0, c.1, mx, my)
                    ctrl = (p.0, p.1)
                } else {
                    ctrl = (p.0, p.1)
                }
                i += 1
            }
            close()
        }
    }

    // simple shapes for diagrams
    mutating func polygon(_ pts: [(Double, Double)]) {
        guard let f = pts.first else { return }
        move(f.0, f.1); for p in pts.dropFirst() { line(p.0, p.1) }; close()
    }
    mutating func disc(_ x: Double, _ y: Double, _ r: Double, segments: Int = 28) {
        polygon((0..<segments).map { k in
            let a = Double(k) / Double(segments) * 2 * .pi
            return (x + r * cos(a), y + r * sin(a))
        })
    }
    mutating func segment(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, width w: Double) {
        let dx = x1 - x0, dy = y1 - y0, l = (dx * dx + dy * dy).squareRoot()
        if l == 0 { return }
        let nx = -dy / l * w / 2, ny = dx / l * w / 2
        polygon([(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)])
    }
}

// MARK: - rasterizer

struct Bitmap {
    var left = 0, top = 0      // pixel position of the top-left corner (y up)
    var width = 0, height = 0
    var coverage: [Float] = []  // row-major, top row first, 0...1

    func gray(_ i: Int) -> UInt8 { UInt8((min(1, coverage[i]) * 255).rounded()) }
}

/// Exact-area coverage: for every line segment, the signed area it sweeps to
/// its right is accumulated into a per-pixel buffer; a running prefix sum
/// along each row then yields the winding-weighted covered area of each pixel
/// (the same idea as FreeType's "smooth" rasterizer and font-rs). Coverage
/// is |accumulated| clamped to 1, i.e. the nonzero fill rule.
/// Add one line segment's signed area contribution to an accumulation buffer.
/// Bitmap space: x right, y DOWN; `sign` is +1 when the region to the right
/// of the (downward-oriented) line is inside.
@inline(__always)
func accumulate(_ a: UnsafeMutableBufferPointer<Float>, stride: Int, h: Int,
                _ lx0: Double, _ ly0: Double, _ lx1: Double, _ ly1: Double, sign: Double) {
    // Curve evaluation can land a few ulps outside the control-point bbox;
    // anything left of the bitmap belongs to column 0 anyway.
    let xmax = Double(stride - 2)
    var x0 = min(max(lx0, 0), xmax), y0 = ly0, x1 = min(max(lx1, 0), xmax), y1 = ly1
    if y0 == y1 { return }
    var dir = sign
    if y0 > y1 { dir = -sign; swap(&x0, &x1); swap(&y0, &y1) }
    let dxdy = (x1 - x0) / (y1 - y0)
    var x = x0
    let ys = max(0, Int(y0.rounded(.down)))
    if y0 < 0 { x -= y0 * dxdy }
    let ye = min(h, Int(y1.rounded(.up)))
    if ys >= ye { return }
    for y in ys..<ye {
        let row = y * stride
        let dy = min(Double(y + 1), y1) - max(Double(y), y0)
        // land exactly on the endpoint in the last row; elsewhere keep the
        // incremental x inside the bitmap (rounding can push it a hair past 0,
        // and floor(-1e-18) = -1 would shift this row's coverage a column right)
        let xnext = Double(y + 1) >= y1 ? x1 : min(max(x + dxdy * dy, 0), xmax)
        let dd = dy * dir
        let (xa, xb) = x < xnext ? (x, xnext) : (xnext, x)
        let xaf = xa.rounded(.down)
        let xai = max(0, Int(xaf))
        let xbc = xb.rounded(.up)
        let xbi = min(stride - 1, Int(xbc))
        if xbi <= xai + 1 {
            let xmf = 0.5 * (x + xnext) - xaf
            a[row + xai] += Float(dd - dd * xmf)
            a[row + xai + 1] += Float(dd * xmf)
        } else {
            let s = 1 / (xb - xa)
            let x0f = xa - xaf
            let a0 = 0.5 * s * (1 - x0f) * (1 - x0f)
            let x1f = xb - xbc + 1
            let am = 0.5 * s * x1f * x1f
            a[row + xai] += Float(dd * a0)
            if xbi == xai + 2 {
                a[row + xai + 1] += Float(dd * (1 - a0 - am))
            } else {
                let a1 = s * (1.5 - x0f)
                a[row + xai + 1] += Float(dd * (a1 - a0))
                if xai + 2 < xbi - 1 { for xi in (xai + 2)..<(xbi - 1) { a[row + xi] += Float(dd * s) } }
                let a2 = a1 + Double(xbi - xai - 3) * s
                a[row + xbi - 1] += Float(dd * (1 - a2 - am))
            }
            a[row + xbi] += Float(dd * am)
        }
        x = xnext
    }
}

enum FillMode {
    /// Exact area of the nonzero region, even where contours overlap.
    case exact
    /// Classic signed-area accumulation, |sum| clamped to 1 (FreeType/font-rs
    /// style). Faster, but over-covers pixels where same-direction contours
    /// overlap, which variable fonts do all the time.
    case accumulate
}

/// Anti-aliased coverage of a path's nonzero fill.
///
/// `.accumulate`: every edge adds the signed area it sweeps to its right into a
/// per-pixel buffer; a running sum along each row gives winding-weighted area.
///
/// `.exact`: each pixel row is cut into horizontal bands at every edge endpoint
/// and every edge/edge intersection. Inside a band no two edges cross, so the
/// edges have a fixed left-to-right order and the nonzero region is a set of
/// disjoint trapezoids. Only the edges where the winding number becomes or
/// stops being zero are accumulated, which yields the exact union area.
func rasterize(_ p: Path, mode: FillMode = .exact) -> Bitmap {
    guard !p.lines.isEmpty, p.minX.isFinite else { return Bitmap() }
    let left = Int(p.minX.rounded(.down)), right = Int(p.maxX.rounded(.up))
    let bottom = Int(p.minY.rounded(.down)), top = Int(p.maxY.rounded(.up))
    let w = max(0, right - left), h = max(0, top - bottom)
    if w == 0 || h == 0 { return Bitmap(left: left, top: top, width: w, height: h, coverage: []) }
    let stride = w + 2
    var acc = [Float](repeating: 0, count: stride * h + 2)
    let L = Double(left), T = Double(top)
    acc.withUnsafeMutableBufferPointer { a in
        if mode == .accumulate {
            for (x0, y0, x1, y1) in p.lines {
                accumulate(a, stride: stride, h: h, x0 - L, T - y0, x1 - L, T - y1, sign: 1)
            }
            return
        }
        // Edges in bitmap space, oriented downward, with their winding direction.
        struct E { var x0, y0, x1, y1, k: Double; var dir: Int }
        var edges: [E] = []
        edges.reserveCapacity(p.lines.count)
        var rows = [[Int32]](repeating: [], count: h)
        for (lx0, ly0, lx1, ly1) in p.lines {
            var x0 = lx0 - L, y0 = T - ly0, x1 = lx1 - L, y1 = T - ly1
            if y0 == y1 { continue }
            var dir = 1
            if y0 > y1 { dir = -1; swap(&x0, &x1); swap(&y0, &y1) }
            let id = Int32(edges.count)
            edges.append(E(x0: x0, y0: y0, x1: x1, y1: y1, k: (x1 - x0) / (y1 - y0), dir: dir))
            let r0 = max(0, Int(y0.rounded(.down))), r1 = min(h - 1, Int(y1.rounded(.up)) - 1)
            if r0 <= r1 { for r in r0...r1 { rows[r].append(id) } }
        }
        var cuts: [Double] = []
        var active: [(xm: Double, e: Int32)] = []
        for r in 0..<h where !rows[r].isEmpty {
            let ids = rows[r]
            let rt = Double(r), rb = Double(r + 1)
            cuts.removeAll(keepingCapacity: true)
            cuts.append(rt); cuts.append(rb)
            for i in ids {
                let e = edges[Int(i)]
                if e.y0 > rt && e.y0 < rb { cuts.append(e.y0) }
                if e.y1 > rt && e.y1 < rb { cuts.append(e.y1) }
            }
            // pairwise intersections inside this row
            for ii in 0..<ids.count {
                let a1 = edges[Int(ids[ii])]
                for jj in (ii + 1)..<ids.count {
                    let b1 = edges[Int(ids[jj])]
                    let dk = a1.k - b1.k
                    if dk == 0 { continue }
                    // x = x0 + (y - y0) k  for both
                    let y = (b1.x0 - a1.x0 + a1.y0 * a1.k - b1.y0 * b1.k) / dk
                    let lo = max(rt, max(a1.y0, b1.y0)), hi = min(rb, min(a1.y1, b1.y1))
                    if y > lo && y < hi { cuts.append(y) }
                }
            }
            cuts.sort()
            var prev = cuts[0]
            for c in cuts.dropFirst() {
                if c - prev < 1e-9 { continue }
                let b0 = prev, b1 = c
                prev = c
                let ym = 0.5 * (b0 + b1)
                active.removeAll(keepingCapacity: true)
                for i in ids {
                    let e = edges[Int(i)]
                    if e.y0 <= b0 + 1e-12 && e.y1 >= b1 - 1e-12 { active.append((e.x0 + (ym - e.y0) * e.k, i)) }
                }
                if active.count < 2 { continue }
                active.sort { $0.xm < $1.xm }
                var wn = 0
                for (_, i) in active {
                    let e = edges[Int(i)]
                    let before = wn
                    wn += e.dir
                    if (before == 0) != (wn == 0) {
                        let xa = e.x0 + (b0 - e.y0) * e.k, xb = e.x0 + (b1 - e.y0) * e.k
                        accumulate(a, stride: stride, h: h, xa, b0, xb, b1, sign: before == 0 ? 1 : -1)
                    }
                }
            }
        }
    }
    var cov = [Float](repeating: 0, count: w * h)
    for y in 0..<h {
        var s: Float = 0
        for x in 0..<w {
            s += acc[y * stride + x]
            cov[y * w + x] = min(1, abs(s))
        }
    }
    return Bitmap(left: left, top: top, width: w, height: h, coverage: cov)
}

/// Rasterize a glyph at `ppem` pixels per em with its origin at (ox, oy).
func rasterizeGlyph(_ o: Outline, unitsPerEm: Int, ppem: Double, ox: Double = 0, oy: Double = 0, mode: FillMode = .exact) -> Bitmap {
    var p = Path()
    p.add(o, scale: ppem / Double(unitsPerEm), dx: ox, dy: oy)
    return rasterize(p, mode: mode)
}

// MARK: - canvas

@inline(__always) func srgbToLinear(_ v: Double) -> Double {
    v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
}
@inline(__always) func linearToSrgb(_ v: Double) -> Double {
    let c = max(0, min(1, v))
    return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
}

struct RGB {
    var r, g, b: Double  // sRGB 0...1
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: Int) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
}

/// Linear-light RGB canvas; y grows DOWN in canvas coordinates.
final class Canvas {
    let width: Int, height: Int
    var px: [Float]

    init(_ w: Int, _ h: Int, background: RGB) {
        width = w; height = h
        px = [Float](repeating: 0, count: w * h * 3)
        fill(0, 0, w, h, background)
    }

    func fill(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ c: RGB) {
        let lr = Float(srgbToLinear(c.r)), lg = Float(srgbToLinear(c.g)), lb = Float(srgbToLinear(c.b))
        for y in max(0, y0)..<min(height, y0 + h) { for x in max(0, x0)..<min(width, x0 + w) {
            let i = (y * width + x) * 3; px[i] = lr; px[i + 1] = lg; px[i + 2] = lb
        } }
    }

    /// Composite a coverage bitmap whose y-up coordinates are mapped so that
    /// y = 0 is canvas row `baseline` ... callers pass paths already in canvas
    /// space with y up measured from the canvas bottom.
    func blend(_ bm: Bitmap, _ c: RGB, alpha: Double = 1, colorAt: ((Int, Int) -> RGB)? = nil) {
        let lr = Float(srgbToLinear(c.r)), lg = Float(srgbToLinear(c.g)), lb = Float(srgbToLinear(c.b))
        for by in 0..<bm.height {
            let cy = height - bm.top + by
            if cy < 0 || cy >= height { continue }
            for bx in 0..<bm.width {
                let a = bm.coverage[by * bm.width + bx] * Float(alpha)
                if a <= 0 { continue }
                let cx = bm.left + bx
                if cx < 0 || cx >= width { continue }
                let i = (cy * width + cx) * 3
                if let f = colorAt {
                    let cc = f(cx, cy)
                    px[i] += (Float(srgbToLinear(cc.r)) - px[i]) * a
                    px[i + 1] += (Float(srgbToLinear(cc.g)) - px[i + 1]) * a
                    px[i + 2] += (Float(srgbToLinear(cc.b)) - px[i + 2]) * a
                } else {
                    px[i] += (lr - px[i]) * a; px[i + 1] += (lg - px[i + 1]) * a; px[i + 2] += (lb - px[i + 2]) * a
                }
            }
        }
    }

    /// Fill a path given in canvas coordinates (x right, y DOWN).
    func fill(_ build: (inout Path) -> Void, _ c: RGB, alpha: Double = 1) {
        var p = Path()
        build(&p)
        // flip to y-up for the rasterizer
        var q = Path()
        q.lines = p.lines.map { ($0.0, Double(height) - $0.1, $0.2, Double(height) - $0.3) }
        q.minX = p.minX; q.maxX = p.maxX; q.minY = Double(height) - p.maxY; q.maxY = Double(height) - p.minY
        blend(rasterize(q), c, alpha: alpha)
    }

    func png() -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        var lut = [UInt8](repeating: 0, count: 4097)
        for i in 0...4096 { lut[i] = UInt8((linearToSrgb(Double(i) / 4096) * 255).rounded()) }
        for i in 0..<rgb.count { rgb[i] = lut[Int(max(0, min(1, px[i])) * 4096)] }
        return encodePNG(width: width, height: height, channels: 3, pixels: rgb)
    }
}

// MARK: - PNG + DEFLATE

private let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
    var c = UInt32(n)
    for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
    return c
}
func crc32(_ d: [UInt8]) -> UInt32 {
    var c: UInt32 = 0xFFFFFFFF
    for b in d { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
    return c ^ 0xFFFFFFFF
}

struct BitWriter {
    var out: [UInt8] = []
    var acc: UInt64 = 0, n = 0
    mutating func put(_ v: Int, _ bits: Int) {
        acc |= UInt64(v) << UInt64(n); n += bits
        while n >= 8 { out.append(UInt8(acc & 0xFF)); acc >>= 8; n -= 8 }
    }
    mutating func putRev(_ code: Int, _ bits: Int) {  // Huffman codes go MSB first
        var r = 0
        for i in 0..<bits { r |= ((code >> i) & 1) << (bits - 1 - i) }
        put(r, bits)
    }
    mutating func flush() { if n > 0 { out.append(UInt8(acc & 0xFF)); acc = 0; n = 0 } }
}

private let lenBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
private let lenExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
private let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
private let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

/// zlib stream: hash-chain LZ77 (lazy-free, greedy) + one fixed-Huffman block.
func zlibCompress(_ d: [UInt8]) -> [UInt8] {
    var w = BitWriter()
    w.out = [0x78, 0x01]
    w.put(1, 1); w.put(1, 2)  // BFINAL, fixed Huffman
    func lit(_ v: Int) {
        if v < 144 { w.putRev(0x30 + v, 8) } else if v < 256 { w.putRev(0x190 + v - 144, 9) }
        else if v < 280 { w.putRev(v - 256, 7) } else { w.putRev(0xC0 + v - 280, 8) }
    }
    let n = d.count
    var head = [Int32](repeating: -1, count: 1 << 16)
    var prev = [Int32](repeating: -1, count: n)
    @inline(__always) func hash(_ i: Int) -> Int { (Int(d[i]) << 8 ^ Int(d[i + 1]) << 4 ^ Int(d[i + 2]) &* 0x9E37) & 0xFFFF }
    var i = 0
    while i < n {
        var bestLen = 0, bestDist = 0
        if i + 2 < n {
            let h = hash(i)
            var cand = Int(head[h]), chain = 48
            while cand >= 0 && i - cand <= 32768 && chain > 0 {
                if d[cand + bestLen] == d[i + bestLen] || bestLen == 0 {
                    var l = 0
                    let maxL = min(258, n - i)
                    while l < maxL && d[cand + l] == d[i + l] { l += 1 }
                    if l > bestLen { bestLen = l; bestDist = i - cand; if l == maxL { break } }
                }
                cand = Int(prev[cand]); chain -= 1
            }
            prev[i] = head[h]; head[h] = Int32(i)
        }
        if bestLen >= 3 {
            var li = 28
            while lenBase[li] > bestLen { li -= 1 }
            lit(257 + li); w.put(bestLen - lenBase[li], lenExtra[li])
            var di = 29
            while distBase[di] > bestDist { di -= 1 }
            w.putRev(di, 5); w.put(bestDist - distBase[di], distExtra[di])
            for k in 1..<bestLen where i + k + 2 < n {
                let h = hash(i + k); prev[i + k] = head[h]; head[h] = Int32(i + k)
            }
            i += bestLen
        } else { lit(Int(d[i])); i += 1 }
    }
    lit(256)
    w.flush()
    var a: UInt32 = 1, b: UInt32 = 0
    for x in d { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
    let ad = b << 16 | a
    w.out += [UInt8(ad >> 24), UInt8(ad >> 16 & 255), UInt8(ad >> 8 & 255), UInt8(ad & 255)]
    return w.out
}

func encodePNG(width: Int, height: Int, channels: Int, pixels: [UInt8]) -> [UInt8] {
    let stride = width * channels
    var raw: [UInt8] = []
    raw.reserveCapacity((stride + 1) * height)
    for y in 0..<height {
        // pick the filter (None/Sub/Up/Paeth) with the smallest absolute sum
        let row = Array(pixels[y * stride..<(y + 1) * stride])
        let up = y > 0 ? Array(pixels[(y - 1) * stride..<y * stride]) : [UInt8](repeating: 0, count: stride)
        var best: [UInt8] = [], bestScore = Int.max
        for f in 0..<5 where f != 3 {
            var out = [UInt8(f)]
            out.reserveCapacity(stride + 1)
            var score = 0
            for x in 0..<stride {
                let a = x >= channels ? Int(row[x - channels]) : 0, b = Int(up[x]), c = x >= channels ? Int(up[x - channels]) : 0
                var pred = 0
                switch f {
                case 1: pred = a
                case 2: pred = b
                case 4:
                    let p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                    pred = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
                default: pred = 0
                }
                let v = UInt8((Int(row[x]) - pred) & 0xFF)
                out.append(v); score += abs(Int(Int8(bitPattern: v)))
            }
            if score < bestScore { bestScore = score; best = out }
        }
        raw += best
    }
    func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let t = Array(type.utf8)
        let len = UInt32(body.count), crc = crc32(t + body)
        return [UInt8(len >> 24), UInt8(len >> 16 & 255), UInt8(len >> 8 & 255), UInt8(len & 255)] + t + body +
            [UInt8(crc >> 24), UInt8(crc >> 16 & 255), UInt8(crc >> 8 & 255), UInt8(crc & 255)]
    }
    func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
    let ihdr = be32(width) + be32(height) + [8, channels == 3 ? 2 : 0, 0, 0, 0]
    return [137, 80, 78, 71, 13, 10, 26, 10] + chunk("IHDR", ihdr) + chunk("IDAT", zlibCompress(raw)) + chunk("IEND", [])
}
