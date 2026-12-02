#!/usr/bin/env python3
"""Differential tests: vellum vs fontTools, HarfBuzz and FreeType.

    python3 verify.py [--quick] [fonts or directories ...]

Default corpus: every .ttf under /usr/share/fonts. For each font and each test
location (default, every named instance, plus random points of the design
space) it checks:

  normalize  design -> normalized coords (fvar + avar) vs fontTools
  outlines   every glyph's points (gvar deltas + IUP, composites) vs fontTools
  advances   every glyph's advance (HVAR / phantom points) vs HarfBuzz
  shaping    random strings: glyph ids, advances and offsets incl. GPOS
             kerning and variation deltas vs HarfBuzz
  raster     coverage bitmaps vs FreeType's unhinted anti-aliased renderer
"""
import glob, os, random, subprocess, sys, math, time, zlib
from collections import Counter

import freetype
import numpy as np
import uharfbuzz as hb
from fontTools.ttLib import TTFont
from fontTools.pens.recordingPen import DecomposingRecordingPointPen
from fontTools.varLib.models import normalizeLocation

HERE = os.path.dirname(os.path.abspath(__file__))
VELLUM = os.path.join(HERE, ".build", "vellum")
rng = random.Random(20261202)
QUICK = "--quick" in sys.argv
ALPHABET = "AVTWYLPFKRSOQXZvwyaeoxcgjkfrt.,;:-'\"!?()/0123456789 ÀÉÖçñøåßæœ"

def run(*args, stdin=None):
    r = subprocess.run([VELLUM, *args], input=stdin, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip())
    return r.stdout

def vargs(norm):
    return ["--norm", ",".join(repr(v) for v in norm)] if norm else []

# ------------------------------------------------------------------ outlines

def parse_dump(text):
    lines = text.splitlines()
    norm = [float(v) for v in lines[0].split()[1:]]
    glyphs = {}
    for ln in lines[1:]:
        head, ends, pts = ln.split("|")
        gid, adv = head.split()
        ends = [int(e) for e in ends.split()]
        p = pts.split()
        pts = [(float(p[i]), float(p[i + 1]), p[i + 2] == "1") for i in range(0, len(p), 3)]
        contours, s = [], 0
        for e in ends:
            contours.append(pts[s:e + 1]); s = e + 1
        glyphs[int(gid)] = (float(adv), contours)
    return norm, glyphs

def ft_contours(gs, name):
    pen = DecomposingRecordingPointPen(gs)
    gs[name].drawPoints(pen)
    contours, cur = [], None
    for op, a, kw in pen.value:
        if op == "beginPath": cur = []
        elif op == "addPoint": cur.append((a[0][0], a[0][1], a[1] is not None))
        elif op == "endPath": contours.append(cur)
    return contours

def contour_diff(a, b):
    """Max coordinate difference allowing a cyclic rotation of b."""
    if len(a) != len(b): return math.inf
    best = math.inf
    for r in range(len(b)):
        if a[0][2] != b[r][2]: continue
        m = 0.0
        for i in range(len(a)):
            p, q = a[i], b[(i + r) % len(b)]
            if p[2] != q[2]: m = math.inf; break
            m = max(m, abs(p[0] - q[0]), abs(p[1] - q[1]))
            if m > best: break
        best = min(best, m)
        if best == 0: break
    return best

# ------------------------------------------------------------------ ground truth

def flatten(contours, scale, n=48):
    """Contours (font units, TrueType on/off points) -> line segments in pixels."""
    segs = []
    for c in contours:
        m = len(c)
        if m < 2: continue
        pts = [(x * scale, y * scale, on) for x, y, on in c]
        # expand implied on-curve points
        full = []
        for i in range(m):
            p, q = pts[i], pts[(i + 1) % m]
            full.append(p)
            if not p[2] and not q[2]: full.append(((p[0] + q[0]) / 2, (p[1] + q[1]) / 2, True))
        k0 = next(i for i, p in enumerate(full) if p[2])
        full = full[k0:] + full[:k0] + [full[k0]]
        i, cur = 1, full[0]
        while i < len(full):
            p = full[i]
            if p[2]:
                segs.append((cur[0], cur[1], p[0], p[1])); cur = p; i += 1
            else:
                e = full[i + 1]
                prev = cur
                for k in range(1, n + 1):
                    t = k / n; mt = 1 - t
                    x = mt * mt * cur[0] + 2 * mt * t * p[0] + t * t * e[0]
                    y = mt * mt * cur[1] + 2 * mt * t * p[1] + t * t * e[1]
                    segs.append((prev[0], prev[1], x, y)); prev = (x, y)
                cur = e; i += 2
    return np.array(segs)

def exact_coverage(contours, scale, left, top, w, h, S=128):
    """Nonzero-winding coverage, computed independently of vellum: S sample
    scanlines per pixel row, each intersected exactly with every edge, spans
    with nonzero winding integrated exactly along x."""
    segs = flatten(contours, scale)
    out = np.zeros((h, w))
    if len(segs) == 0 or w == 0 or h == 0: return out
    x0, y0, x1, y1 = segs.T
    for r in range(h * S):
        py = top - (r + 0.5) / S
        up = (y0 <= py) & (y1 > py)
        dn = (y1 <= py) & (y0 > py)
        m = up | dn
        if not m.any(): continue
        xs = x0[m] + (py - y0[m]) / (y1[m] - y0[m]) * (x1[m] - x0[m]) - left
        ws = np.where(up[m], 1, -1)
        order = np.argsort(xs, kind="stable")
        xs, ws = xs[order], ws[order]
        row = out[r // S]
        wn = 0
        for k in range(len(xs) - 1):
            wn += ws[k]
            if wn == 0: continue
            a, b = xs[k], xs[k + 1]
            for px in range(max(0, int(math.floor(a))), min(w, int(math.ceil(b)))):
                row[px] += (min(b, px + 1) - max(a, px)) / S
    return np.minimum(out, 1.0)

# ------------------------------------------------------------------ test driver

stats = Counter()
worst = {"outline": 0.0, "norm": 0.0}
raster_hist = Counter()
truth_err = {"vellum": [], "vellum_fast": [], "freetype": []}
failures = []

def fail(kind, msg):
    stats[kind + "_fail"] += 1
    if len(failures) < 40: failures.append(f"[{kind}] {msg}")

def test_font(path):
    tt = TTFont(path, lazy=False)
    if "glyf" not in tt: return
    axes = tt["fvar"].axes if "fvar" in tt else []
    names = tt.getGlyphOrder()
    stats["fonts"] += 1
    stats["variable_fonts"] += bool(axes)

    locs = [None]
    if axes:
        locs += [dict(inst.coordinates) for inst in tt["fvar"].instances]
        for _ in range(3 if QUICK else 8):
            locs.append({a.axisTag: rng.uniform(a.minValue, a.maxValue) for a in axes})
        # random extreme corners exercise intermediate regions and avar ends
        locs.append({a.axisTag: rng.choice([a.minValue, a.maxValue]) for a in axes})

    hb_face = hb.Face(hb.Blob.from_file_path(path))
    ft_face = freetype.Face(path)

    for li, loc in enumerate(locs):
        spec = ",".join(f"{k}={v!r}" for k, v in loc.items()) if loc else ""
        dump = run("dump", path, *(["--var", spec] if spec else []))
        norm, glyphs = parse_dump(dump)

        # normalization (fontTools does not quantize to F2Dot14; we do, as the spec says)
        if loc:
            ref = tt.normalizeLocation(loc)
            for a, v in zip(axes, norm):
                d = abs(ref.get(a.axisTag, 0) - v)
                worst["norm"] = max(worst["norm"], d)
                stats["norm_checks"] += 1
                if d > 1 / 16384 + 1e-12: fail("norm", f"{os.path.basename(path)} {loc}: {a.axisTag} {v} vs {ref}")

        if loc:
            hf = hb.Font(hb_face); hf.set_variations(loc)
            hn = list(hf.get_var_coords_normalized())
            stats["norm_hb_checks"] += len(norm)
            if any(abs(a - b) > 1e-9 for a, b in zip(norm, hn)):
                fail("norm_hb", f"{os.path.basename(path)} {loc}: {norm} vs hb {hn}")

        # outlines vs fontTools, at exactly our normalized coordinates
        gs = tt.getGlyphSet(location={a.axisTag: v for a, v in zip(axes, norm)}, normalized=True) if loc else tt.getGlyphSet()
        step = 3 if QUICK else 1
        for gid in range(0, len(names), step):
            adv, ours = glyphs[gid]
            try:
                ref = ft_contours(gs, names[gid])
            except Exception as e:
                stats["outline_skipped"] += 1; continue
            ref = [c for c in ref if c]
            stats["outline_glyphs"] += 1
            stats["outline_points"] += sum(len(c) for c in ours)
            if len(ref) != len(ours):
                fail("outline", f"{os.path.basename(path)} {loc} {names[gid]}: {len(ours)} vs {len(ref)} contours"); continue
            m = max([contour_diff(a, b) for a, b in zip(ours, ref)] or [0])
            if m > 1e-6 and tt["glyf"][names[gid]].isComposite() and ours and ours[0] and ref[0]:
                # fontTools and FreeType disagree on re-origining some composites
                # (lsb != xMin); vellum follows FreeType. Accept a pure x shift.
                dx = ours[0][0][0] - ref[0][0][0]
                if dx == round(dx) and max(contour_diff(a, [(x + dx, y, o) for x, y, o in b]) for a, b in zip(ours, ref)) <= 1e-6:
                    stats["outline_composite_origin"] += 1; m = 0
            worst["outline"] = max(worst["outline"], m)
            if m > 1e-6: fail("outline", f"{os.path.basename(path)} {loc} {names[gid]}: max diff {m}")

        # advances vs HarfBuzz (scale = upem, so values are font units)
        font = hb.Font(hb_face)
        upem = hb_face.upem
        font.scale = (upem, upem)
        if loc: font.set_variations(loc)
        hadv = [font.get_glyph_h_advance(g) for g in range(len(names))]
        for gid in range(len(names)):
            stats["advance_checks"] += 1
            if abs(glyphs[gid][0] - hadv[gid]) > 0:
                fail("advance", f"{os.path.basename(path)} {loc} {names[gid]}: {glyphs[gid][0]} vs hb {hadv[gid]}")

        # shaping vs HarfBuzz
        texts = ["".join(rng.choice(ALPHABET) for _ in range(rng.randint(2, 24))) for _ in range(25 if QUICK else 80)]
        texts += ["AVATAR Toyota WAVY", "LT LY PA Te Yo Wa Va 'A' \"A\" f) T."]
        shaped = run("shape", path, *vargs(norm), stdin="\n".join(texts) + "\n").splitlines()
        feats = {f: False for f in ("liga", "clig", "calt", "rlig", "ccmp", "locl", "rvrn", "dlig", "mark", "mkmk", "curs")}
        for t, line in zip(texts, shaped):
            buf = hb.Buffer(); buf.add_str(t)
            buf.direction = "ltr"; buf.script = "Latn"
            hb.shape(font, buf, feats)
            ref = [(i.codepoint, p.x_advance, p.x_offset) for i, p in zip(buf.glyph_infos, buf.glyph_positions)]
            ours = [tuple(int(float(v)) if float(v).is_integer() else float(v) for v in g.split(":")) for g in line.split()]
            stats["shape_strings"] += 1
            stats["shape_glyphs"] += len(ref)
            if ours != ref:
                fail("shape", f"{os.path.basename(path)} {loc} {t!r}:\n      ours {ours}\n      hb   {ref}")
            else:
                stats["kerned_pairs_matched"] += sum(1 for (g, a, o) in ours if a != (glyphs[g][0]) or o)

        # raster vs FreeType, a few sizes per location
        if li < (2 if QUICK else 4) or li == len(locs) - 1:
            if loc: ft_face.set_var_design_coords([loc[a.axisTag] for a in axes])
            elif axes: ft_face.set_var_design_coords([a.defaultValue for a in axes])
            for size in ([13, 40] if QUICK else [9, 13, 24, 40, 72]):
                ft_face.set_pixel_sizes(0, size)
                gids = sorted(rng.sample(range(len(names)), min(len(names), 60 if QUICK else 150)))
                def load(*extra):
                    res = {}
                    for ln in run("raster", path, "--size", str(size), *vargs(norm), *extra).splitlines():
                        p = ln.split(" ")
                        res[int(p[0])] = (int(p[1]), int(p[2]), int(p[3]), int(p[4]), bytes.fromhex(p[5]) if len(p) > 5 else b"")
                    return res
                exact, fast = load(), load("--fast")
                scale = size / tt["head"].unitsPerEm
                for gid in gids:
                    ft_face.load_glyph(gid, freetype.FT_LOAD_NO_HINTING | freetype.FT_LOAD_RENDER | freetype.FT_LOAD_NO_BITMAP)
                    bm = ft_face.glyph.bitmap
                    ftb = (ft_face.glyph.bitmap_left, ft_face.glyph.bitmap_top, bm.width, bm.rows, bm.pitch, bytes(bm.buffer))
                    ex, fa = exact[gid], fast[gid]
                    # common pixel grid covering all three bitmaps
                    boxes = [(ftb[0], ftb[1], ftb[2], ftb[3]), ex[:4], fa[:4]]
                    L = min(b[0] for b in boxes); R = max(b[0] + b[2] for b in boxes)
                    T = max(b[1] for b in boxes); Bt = min(b[1] - b[3] for b in boxes)
                    gw, gh = R - L, T - Bt
                    if gw <= 0 or gh <= 0: continue
                    def place(l, t, w, h, data, pitch=None):
                        g = np.zeros((gh, gw), dtype=np.int16)
                        if w and h:
                            arr = np.frombuffer(data, dtype=np.uint8).reshape(h, pitch or w)[:, :w]
                            g[T - t:T - t + h, l - L:l - L + w] = arr
                        return g
                    F = place(ftb[0], ftb[1], ftb[2], ftb[3], ftb[5], ftb[4])
                    E = place(*ex); A = place(*fa)
                    stats["raster_glyphs"] += 1
                    mask = (F > 0) | (E > 0)
                    D = np.abs(F - E)[mask]
                    for k, v in zip(*np.unique(np.minimum(D, 9), return_counts=True)): raster_hist[int(k)] += int(v)
                    if D.size and D.max() > 8: stats["raster_glyphs_over8"] += 1
                    if gid % 4 == 0 and gw * gh < 5000 and len(truth_err["vellum"]) < 300000:
                        tr = exact_coverage(glyphs[gid][1], scale, L, T, gw, gh) * 255
                        m = mask | (A > 0) | (tr > 0)
                        m &= (tr > 0.5) & (tr < 254.5) | (E != F)   # edge pixels only
                        ev = np.abs(E - tr)[m]
                        if ev.size and ev.max() > 16:
                            stats["truth_outliers"] += 1
                            if len(failures) < 40: failures.append(f"[note] {os.path.basename(path)} {loc} gid {gid} {names[gid]} @ {size}px: exact vs truth max {ev.max():.0f}")
                        truth_err["vellum"] += list(ev)
                        truth_err["vellum_fast"] += list(np.abs(A - tr)[m])
                        truth_err["freetype"] += list(np.abs(F - tr)[m])

def worker(path):
    global rng
    rng = random.Random(zlib.crc32(os.path.basename(path).encode()) ^ 20261202)
    stats.clear(); raster_hist.clear(); failures.clear()
    for k in worst: worst[k] = 0.0
    for k in truth_err: truth_err[k] = []
    try:
        test_font(path)
    except Exception as e:
        fail("error", f"{path}: {e}")
    return Counter(stats), dict(worst), Counter(raster_hist), {k: list(v) for k, v in truth_err.items()}, list(failures)

def main():
    targets = [a for a in sys.argv[1:] if not a.startswith("--")] or ["/usr/share/fonts"]
    files = []
    for t in targets:
        files += sorted(glob.glob(os.path.join(t, "**", "*.ttf"), recursive=True)) if os.path.isdir(t) else [t]
    if QUICK:
        var = [f for f in files if "[" in f or "Variable" in f]
        files = list(dict.fromkeys(var[:6] + files[:: max(1, len(files) // 10)][:10]))
    t0 = time.time()
    import multiprocessing as mp
    with mp.Pool(min(len(files), os.cpu_count() or 1)) as pool:
        for k, (st, wo, rh, te, fl) in enumerate(pool.imap_unordered(worker, files)):
            stats.update(st); raster_hist.update(rh)
            for key in worst: worst[key] = max(worst[key], wo[key])
            for key in truth_err: truth_err[key] += te[key]
            failures.extend(fl[:max(0, 40 - len(failures))])
            print(f"  {k + 1:3d}/{len(files)} fonts", file=sys.stderr)
    tot = sum(raster_hist.values()) or 1
    print(f"\nvellum differential test — {stats['fonts']} TrueType fonts ({stats['variable_fonts']} variable), {time.time() - t0:.0f} s")
    print(f"  normalize : {stats['norm_checks']:>9,} axis values   max |Δ| vs fontTools = {worst['norm']:.2e}  (F2Dot14 quantum 6.1e-05)   failures {stats['norm_fail']}")
    print(f"            : {stats['norm_hb_checks']:>9,} axis values vs HarfBuzz's 2.14 coords (exact match)   failures {stats['norm_hb_fail']}")
    print(f"  outlines  : {stats['outline_glyphs']:>9,} glyphs, {stats['outline_points']:,} points   max |Δ| vs fontTools = {worst['outline']:.2e} units   failures {stats['outline_fail']}")
    print(f"            : {stats['outline_composite_origin']:>9,} composites placed by FreeType's origin rule where fontTools differs by a whole-unit x shift")
    print(f"  advances  : {stats['advance_checks']:>9,} glyph advances vs HarfBuzz   failures {stats['advance_fail']}")
    print(f"  shaping   : {stats['shape_strings']:>9,} strings, {stats['shape_glyphs']:,} glyphs vs HarfBuzz   failures {stats['shape_fail']}")
    print(f"  raster    : {stats['raster_glyphs']:>9,} glyph bitmaps, {tot:,} inked pixels, vellum exact vs FreeType:")
    print("              identical {:.2%}   |Δ|<=1 {:.2%}   |Δ|<=2 {:.2%}   |Δ|<=4 {:.3%}   glyphs with a pixel off by >8 levels: {}".format(
        raster_hist[0] / tot, (raster_hist[0] + raster_hist[1]) / tot, sum(raster_hist[i] for i in range(3)) / tot,
        sum(raster_hist[i] for i in range(5)) / tot, stats["raster_glyphs_over8"]))
    if truth_err["vellum"]:
        print(f"              vs ground truth on {len(truth_err['vellum']):,} edge pixels (independent scanline integration, 128 rows/px):")
        for k, label in (("vellum", "vellum exact     "), ("vellum_fast", "vellum --fast    "), ("freetype", f"FreeType {'.'.join(map(str, freetype.version())):<9}")):
            v = np.array(truth_err[k])
            print(f"                {label} mean |err| {v.mean():5.2f} levels   99th pct {np.percentile(v, 99):5.1f}   max {v.max():5.1f}")
    if stats["error_fail"]: print(f"  errors    : {stats['error_fail']}")
    for f in failures: print("  " + f)
    bad = sum(v for k, v in stats.items() if k.endswith("_fail") and k != "raster_fail")
    sys.exit(1 if bad else 0)

if __name__ == "__main__":
    main()
