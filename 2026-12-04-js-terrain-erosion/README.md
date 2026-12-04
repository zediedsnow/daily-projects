# Orogeny

A landscape that is **grown, not drawn**. Orogeny starts from fractal noise, lifts it with tectonic uplift while rivers cut into it, rains on it, lets loose rock slide, and then renders the result as a 3D diorama in plain Canvas 2D. It's one HTML page and one JavaScript file, with no dependencies and no build step.

![Orogeny, seed 1234](screenshot.png)

*Seed 1234: a snowy cirque drains into a braided valley. The panel on the right measures the river network the simulation produced.*

## Why it's interesting

Most procedural terrain is noise with filters applied. Orogeny runs the processes that shape real mountains, and then checks the result with the statistics geomorphologists use on real river basins:

- **Tectonics + rivers (the "FastScape" solver).** Uplift `U` competes with river incision `K·A^m·S` (stream-power law) and hillslope diffusion. It's solved with the implicit O(n) scheme of Braun & Willett (2013), which is unconditionally stable, so each step can cover thousands of years.
- **Rain.** About 160,000 simulated droplets roll downhill with inertia, pick up sediment up to a capacity set by slope × speed × water, and drop it when they slow down. This carves gullies and fans (after Beyer 2015). Mass is tracked exactly.
- **Weathering.** Thermal erosion moves material downhill wherever the slope is steeper than the talus angle.
- **Drainage analysis.** Priority-Flood depression filling (Barnes et al. 2014), D8 flow routing, drainage area, **Hack's law** (`L ∝ A^h`) and the **slope–area law** (`S ∝ A^-θ`, river concavity).
- **Bit-identical everywhere.** The simulation uses only IEEE-exact operations (`+ − × ÷ √`), never `sin`, `pow` or `exp`. That matters because Node 22's V8 and Chromium 158's V8 return *different* results for those functions (I measured this). Because of this choice, the same seed gives the same heightmap hash (`b04fb803` for seed 1234) in Node and in the browser.

### A real finding: rain makes rivers *less* realistic

`node analyze.js` measures the drainage network after each stage (averaged over 5 seeds, 256×256):

```
5 seeds, 256x256, mean pipeline time 3.82 s

stage                      pits   largest basin   Hack h   concavity θ   fit R²
1 noise only               1238           15679    0.451         0.092    0.406
2 + uplift/rivers           255           14578    0.548         0.461    0.973
3+4 + rain, weathering       81           12142    0.480         0.194    0.657

real river networks: Hack h ≈ 0.5-0.6, concavity θ ≈ 0.35-0.6
```

Raw noise has no river network: it has 1,238 closed pits and slope doesn't depend on drainage area (θ ≈ 0.09). After the tectonic stage, both statistics fall within the ranges measured on real river basins: concavity **θ = 0.46** with R² = 0.97, and Hack exponent **h = 0.55**.

The droplet model, which almost every game-terrain tutorial uses, then pushes θ back down to 0.19. Even a light rain pass leaves it at ~0.30. It adds convincing gully texture, but it is transport-limited and doesn't follow stream-power scaling. Slide **Rain** to 0 in the app and watch θ in the panel recover.

![River view](rivers.png)

*The Rivers view colours each cell by log drainage area.*

## Run it

Open `index.html` in any modern browser. It works from `file://` with no server.

- **Grow landscape** replays the simulation live. The stage bar shows noise → uplift + rivers → rain → weathering.
- Drag to orbit and scroll to zoom. Sliders change the sun, the vertical exaggeration and the simulation settings.
- `index.html?seed=7&mode=flow` opens a specific seed in a specific view.

Command line (Node ≥ 18):

```sh
node test.js       # verification suite (≈2 s)
node analyze.js    # per-stage geomorphology table [size] [seeds]
node shoot.js 1234 # headless screenshot via Playwright (needs `playwright` installed)
```

## Verification

`node test.js` uses brute-force oracles and analytic solutions:

```
PASS  bilinear gradient matches finite differences (20k points)  -  max abs err 8.43e-10
PASS  droplet erosion conserves mass (seed 1, 60k droplets)  -  eroded 6265.56, deposited 3501.87, lost 2763.686, imbalance 1.77e-11
PASS  droplet erosion conserves mass (seed 2, 60k droplets)  -  eroded 6321.15, deposited 3695.95, lost 2625.207, imbalance 6.82e-12
PASS  droplet erosion conserves mass (seed 3, 60k droplets)  -  eroded 5514.01, deposited 3341.82, lost 2172.190, imbalance 5.00e-12
PASS  thermal erosion conserves mass  -  imbalance 9.09e-13
PASS  thermal erosion relaxes slopes to the talus angle  -  max step 0.3523 -> 0.0100 (talus 0.01) after 3000 iterations
PASS  priority-flood matches brute-force spill elevations (300 random grids with flats)  -  max |z - w| 1.50e-8 (epsilon gradients)
PASS  every cell drains strictly downhill to the map edge  -  0 non-descending links, 0 unrouted cells
PASS  stream power reaches the analytic steady state (m = 0.5, 244 implicit steps)  -  max relative slope error 1.01e-10
PASS  slope-area fit recovers concavity theta = 0.5  -  theta 0.4997, ks 2.497 (expected 2.500), R^2 1.00000
PASS  stream power reaches the analytic steady state (m = 0.4, 205 implicit steps)  -  max relative slope error 1.12e-10
PASS  slope-area fit recovers concavity theta = 0.4  -  theta 0.3992, ks 2.492 (expected 2.500), R^2 0.99999
PASS  drainage areas sum to the map size at the outlets  -  16384 of 16384
PASS  pipeline is deterministic for a seed  -  seed 7 -> 97eef3e3, again -> 97eef3e3, seed 8 -> a9635843
PASS  pipeline matches the cross-engine golden hash  -  expected 97eef3e3

15 passed, 0 failed
```

The stream-power check is the key one. At steady state, uplift balances incision, so every river cell must satisfy `S = (U/K)·A^-m` exactly. The solver hits that to 1e-10 relative error, and the same slope–area fitter used in the app recovers θ = m and steepness U/K. The golden hash was also produced in Chromium 158 under Playwright.

## How it works

| Stage | File / function | Notes |
|---|---|---|
| Noise | `generate` | Perlin gradient noise with rejection-sampled gradients, domain-warped fBm blended with ridged multifractal, radial falloff. Also produces the uplift map (`U ∝ base^1.5`). |
| Tectonics | `StreamPower` | Each step: Priority-Flood fill (lakes fill instantly) → area accumulation in reverse flood order → implicit update `h_i = (h_i + U·dt + F·h_r)/(1+F)`, `F = K·dt·A^m/dist`, receivers first → explicit diffusion. Map edges are base level. |
| Rain | `HydraulicEroder` | Droplets on the bilinear surface with exact gradients; radial erosion brush that never digs below the next step; bilinear deposition; uphill moves fill the pit. Sediment carried off the map is counted as `lost`. |
| Weathering | `thermal` | Double-buffered 8-neighbour talus relaxation, which is order-independent and conserves mass. |
| Analysis | `fillAndRoute`, `analyse` | Priority-Flood + ε (Barnes 2014) gives a topological order for free. The slope–area fit pairs log-binned median slope with median area, which is exact for a monotone S(A). |
| Rendering | `index.html` | Per-cell colour precomputed with sun shadows (heightfield ray march), 8-direction horizon ambient occlusion and materials (silt, grass, forest, rock, scree, snow by height and slope; rivers by drainage area). Then a front-to-back "voxel space" renderer: depth slices are projected to screen rows with a per-column y-buffer, bilinear sampling, aerial-perspective fog, and the map's edges drawn as a stratified rock block. |

The full 256×256 pipeline runs in ≈4 s in Node and ≈8 s in the browser while animating.

References: Braun & Willett 2013, *Geomorphology* 180–181; Barnes, Lehman & Mulla 2014, *Computers & Geosciences* 62; Hack 1957; Flint 1974; H. Beyer 2015, *Implementation of a method for hydraulic erosion*.
