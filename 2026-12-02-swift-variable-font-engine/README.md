# vellum: a TrueType variable-font engine in Swift

`vellum` reads `.ttf` files and turns any point of a variable font's design
space into exact outlines, metrics, kerned glyph positions and anti-aliased
pixels. It is written from scratch in Swift, with zero dependencies: no
FreeType, no HarfBuzz, no CoreText, no zlib.

![specimen rendered entirely by vellum](screenshot.png)

*Everything above was rendered by vellum, including the PNG encoding: the
title's letters each sit at a different weight, the waterfall steps Roboto's
`wght` axis, the width row walks `wdth`, the left panel draws the gvar deltas
of every point of `a` between weight 100 and 900, and the right panel shows
GPOS kerning (with its variation deltas) switched off and on.*

## What it implements

| Area | Details |
|---|---|
| **sfnt / TrueType** | table directory (and `.ttc` collections), `head` `maxp` `hhea` `hmtx` `name`, `cmap` formats 4 and 12, `loca`/`glyf` simple glyphs and composites (offsets, point-matching, scale / x-y scale / 2×2 matrices, scaled-offset flag), FreeType's phantom-point origin rule |
| **Font variations** | `fvar` axes and named instances; normalization in 16.16 with `avar` segment maps and final rounding to F2Dot14 (exactly HarfBuzz's pipeline); `gvar` with shared/embedded peaks, intermediate regions, shared/private packed point numbers, byte/word/zero/long delta runs, **IUP** (inferred deltas for untouched points), phantom points, composite component offsets |
| **Metrics** | `HVAR` with `DeltaSetIndexMap`, or phantom-point advances when there is no HVAR; `ItemVariationStore` (including 32-bit "long words" rows) |
| **Layout** | GPOS PairPos formats 1 and 2, Extension lookups, ScriptList/LangSys/FeatureList selection, **FeatureVariations**, `VariationIndex` device deltas from the GDEF variation store, and a legacy `kern` table fallback |
| **Rasterizer** | two fill modes. **exact**: true nonzero coverage even where contours overlap. **fast**: classic signed-area accumulation. Adaptive quadratic flattening with 0.004 px chord error |
| **Output** | linear-light compositing, sRGB encoding, PNG with its own LZ77 and fixed-Huffman DEFLATE, CRC-32 and Adler-32 |

## Why it's interesting

Variable fonts squeeze a whole family (Thin to Black, Condensed to Wide) into
one file. Each glyph stores one master outline plus *tuple variations*: sparse
point deltas, each active over a region of the design space. Producing an
instance means normalizing the user's coordinates through `fvar` and `avar`,
working out how strongly each region applies, decoding packed deltas, and
**inferring** deltas for the points the font left out (IUP: interpolate along
each axis between the nearest referenced neighbours on the contour). Advances
and kerning vary too, through separate delta stores.

Getting this *exactly* right is fiddly. The differential tests below caught
several subtle rules that are easy to get wrong:

* **HarfBuzz rounds half up** (`floor(x + 0.5)`). With Swift's default
  round-half-away-from-zero, 1,276 of 30k Roboto advances came out one unit
  off.
* **avar runs in 16.16, not 2.14.** Rounding to F2Dot14 *before* the avar
  mapping moves some locations by one F2Dot14 unit, which was enough to flip
  the last few advances. HarfBuzz also sums deltas in single precision, and
  vellum does the same for integer metrics.
* **PairPos format 1 device offsets are relative to the PairSet**, not the
  subtable. Getting this wrong silently drops the variable kerning of pairs
  like `T` + space in Roboto Condensed.
* **Phantom point 1 comes from the header's xMin.** That holds even when the
  header is stale, which happens in DejaVu and FreeFont, and FreeType and
  fontTools agree on it.

The rasterizer has its own story. Variable fonts keep **overlapping
contours** (the weight interpolation needs them). The standard anti-aliasing
algorithm, used by FreeType's smooth renderer and font-rs, adds up the signed
area of every edge, so where two same-direction contours overlap inside one
pixel it counts that area twice. The result is dark seams along every overlap.
vellum's exact mode cuts each pixel row into bands at every edge endpoint and
every edge/edge crossing. Inside a band no edges cross, so the nonzero region
is a set of disjoint trapezoids. Only the edges where the winding number
becomes or stops being zero are accumulated, which gives the area of the true
union.

## Verified against fontTools, HarfBuzz and FreeType

`verify.py` runs vellum over **every TrueType font installed on the machine**:
121 fonts, 16 of them variable (Roboto, Open Sans, Montserrat, DM Sans with
`opsz`, Source Sans 3, Bitter, Gelasio, Lora...). For each variable font it
tests the default, every named instance, 8 random points of the design space
and a random corner. Full run, 13 minutes on 2 cores:

```
vellum differential test — 121 TrueType fonts (16 variable), 779 s
  normalize :       414 axis values   max |Δ| vs fontTools = 4.61e-05  (F2Dot14 quantum 6.1e-05)   failures 0
            :       414 axis values vs HarfBuzz's 2.14 coords (exact match)   failures 0
  outlines  :   760,618 glyphs, 29,964,998 points   max |Δ| vs fontTools = 2.27e-13 units   failures 0
            :     3,949 composites placed by FreeType's origin rule where fontTools differs by a whole-unit x shift
  advances  :   760,618 glyph advances vs HarfBuzz   failures 0
  shaping   :    33,374 strings, 446,024 glyphs vs HarfBuzz   failures 0
  raster    :   137,600 glyph bitmaps, 35,355,724 inked pixels, vellum exact vs FreeType:
              identical 62.22%   |Δ|<=1 76.89%   |Δ|<=2 84.52%   |Δ|<=4 90.983%   glyphs with a pixel off by >8 levels: 89414
              vs ground truth on 4,030,857 edge pixels (independent scanline integration, 128 rows/px):
                vellum exact      mean |err|  0.38 levels   99th pct   1.2   max   2.4
                vellum --fast     mean |err|  0.50 levels   99th pct   1.4   max 137.2
                FreeType 2.13     mean |err|  2.91 levels   99th pct  14.8   max 128.2
```

What each line means:

* **outlines**: every glyph at every test location, point by point, against
  fontTools' glyph set at the same normalized location. The largest
  difference is 2.3e-13 font units, which is floating-point noise.
* **advances / shaping**: glyph ids, advances and placement offsets match
  HarfBuzz (at `upem` scale, so in font units) *exactly* on random strings full
  of kerning pairs, at every location. GSUB features are switched off on the
  HarfBuzz side because vellum doesn't do substitution.
* **raster**: pixels differ from FreeType mostly because FreeType is the
  less accurate of the two. Its curve flattening is coarser, it rounds
  coordinates to 1/64 px, and it over-covers overlaps. So the harness also
  computes an independent **ground truth**: Python scanline integration of the
  nonzero region, exact along x and 128 sample rows per pixel. Against it,
  vellum's exact mode is off by at most 2.4 of 255 levels on 4 million edge
  pixels. That is 8-bit quantization plus the 0.004 px flattening tolerance.
  FreeType and the accumulation mode both reach 128 to 137 levels on
  overlapping contours.

`python3 verify.py --quick` runs a 16-font sample in about 30 s.

## Build and run

Needs Swift 5.7 or newer (tested with Swift 6.0.3 on Linux; macOS works the
same). There are no packages to fetch.

```sh
./build.sh                       # swiftc -O -wmo → .build/vellum
# or: swift build -c release      (→ .build/release/vellum)

V=.build/vellum
FONT="/usr/share/fonts/truetype/google-fonts/ofl/roboto/Roboto[wdth,wght].ttf"

$V info "$FONT"                                          # axes, instances, tables
$V render "$FONT" "AVATAR Wave" --var wght=850,wdth=80 --size 96 -o out.png
$V specimen -o specimen.png "$FONT" other-variable-fonts.ttf ...
$V bench "$FONT"

# machine-readable dumps used by verify.py
$V dump   "$FONT" --var wght=700           # every outline at a location
echo "AVATAR" | $V shape "$FONT" --var wght=800,wdth=75
$V raster "$FONT" --size 24 --gids 36-40 [--fast] [--dx 0.25]
```

`--norm a,b` takes normalized coordinates directly instead of `--var`.

To run the verifier: `pip install fonttools uharfbuzz freetype-py numpy`, then
`python3 verify.py` (fonts or directories as arguments; defaults to
`/usr/share/fonts`).

### Sample output

```
$ vellum info "OpenSans[wdth,wght].ttf"
family     Open Sans
glyphs     1150, unitsPerEm 2048, 1010 mapped code points
tables     DSIG GDEF GPOS GSUB HVAR OS/2 STAT avar cmap cvar cvt  fpgm fvar gasp glyf gvar head hhea hmtx loca maxp name post prep
axis       wght  300 … 400 … 800  (Weight), avar
axis       wdth  75 … 100 … 100  (Width), avar
instance   Light                  wght=300 wdth=100  → norm -1.0000,0.0000
instance   SemiBold               wght=600 wdth=100  → norm 0.3177,0.0000
instance   Condensed Bold         wght=700 wdth=75  → norm 0.6355,-1.0000
...

$ echo 'AVATAR Wave' | vellum shape "Roboto[wdth,wght].ttf" --var wght=800,wdth=75
37:1155:0 58:1115:0 37:1112:0 56:1004:0 37:1232:0 54:1147:0 4:472:0 59:1496:0 69:945:0 90:917:0 73:985:0

$ vellum bench "Roboto[wdth,wght].ttf"
instanced 1326 glyphs × 19 locations (874456 points) in 0.092 s → 275165 glyphs/s
rasterized 1326 glyphs at 48 ppem (exact nonzero) in 56.8 ms → 23325 glyphs/s
rasterized 1326 glyphs at 48 ppem (accumulation) in 8.4 ms → 157410 glyphs/s
```

(`shape` prints `glyph:advance:xOffset` in font units; the `A`/`V` advances
above already include kerning *and* its variation deltas at that location.)

## How it works

```
design coords ──fvar──▶ normalized 16.16 ──avar──▶ F2Dot14 coords
                                                       │
         ┌─────────────────────────────────────────────┼───────────────────────┐
         ▼                                             ▼                       ▼
  glyf outline + gvar tuples                  HVAR ItemVariationStore   GPOS + GDEF store
  region scalar × deltas,                     advance deltas            pair kerning +
  IUP for untouched points,                                             VariationIndex deltas
  composites + phantom points                                                   │
         │                                              └──────────┬────────────┘
         ▼                                                         ▼
  quadratic flattening ──▶ exact nonzero bands ──▶ coverage ──▶ linear-light canvas ──▶ PNG
```

* **`Font.swift`**: big-endian reader, table directory, cmap 4/12, glyf
  decoding (flags with repeat, short/long deltas) and composite records.
* **`Variations.swift`**:
  * `axisFactor` is the region math shared by gvar and ItemVariationStore,
    including the spec's "malformed region means ignore this axis" rules.
  * `Gvar` decodes tuple headers, packed points and packed deltas.
  * `iup` infers deltas per contour and per axis against the *original*
    coordinates.
  * `Instance.load` applies everything recursively through composites and
    moves the left phantom point to the origin.
  * `deltaF32` reproduces HarfBuzz's single-precision delta sums, so that the
    rounding of integer metrics agrees.
* **`Layout.swift`**: picks the `latn` (or `DFLT`) default language system,
  applies FeatureVariations, collects the `kern`/`dist` lookups in index order
  and runs PairPos over the buffer, with HarfBuzz's "skip the second glyph if
  it got a value" rule.
* **`Raster.swift`**:
  * `Path` turns TrueType contours (implied on-curve midpoints, all-off-curve
    contours) into line segments.
  * `accumulate` is the font-rs style area/coverage accumulator.
  * The exact mode splits rows at endpoints and pairwise intersections, then
    accumulates only the winding transitions.
  * The canvas blends in linear light; the PNG writer picks a per-row filter
    and compresses with hash-chain LZ77 + fixed Huffman.
* **`Specimen.swift`**: text drawing on top of the above, plus the specimen
  sheet (the deltas panel strokes outlines and arrows by rasterizing polygons
  with the same engine).

## Limitations

TrueType (`glyf`) outlines only: no CFF/CFF2, no hinting (rendering is
unhinted, like most modern UI text), no GSUB substitutions or complex-script
shaping, no mark positioning, no `avar` v2, `MVAR` or `cvar` (cvar only
matters for hinting). Classic ppem Device tables are ignored, as they only
apply to hinted rendering.
