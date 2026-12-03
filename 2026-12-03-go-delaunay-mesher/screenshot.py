#!/usr/bin/env python3
"""Renders screenshot.png: three quality meshes plus the robustness plot.
Requires the Python playwright package with Chromium."""
import base64, os, subprocess, tempfile
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "tessera")
subprocess.run(["go", "build", "-o", BIN, "."], cwd=HERE, check=True)
tmp = tempfile.mkdtemp()

panels = []
for shape, q, caption in [("lake", 30, "lake: shoreline, 2 islands, breakwater, soundings"),
                          ("gear", 30, "gear: 18 teeth, 6 holes"),
                          ("star", 30, "star: 19&deg; input tips (shell splitting)")]:
    poly = os.path.join(tmp, shape + ".poly")
    svg = os.path.join(tmp, shape + ".svg")
    with open(poly, "w") as f:
        subprocess.run([BIN, "demo", shape], stdout=f, check=True)
    out = subprocess.run([BIN, "mesh", poly, "-q", str(q), "-svg", svg], capture_output=True, text=True, check=True).stdout
    info = {l[:12].strip(): l[12:].strip() for l in out.splitlines()}
    tris = info["output"].split(",")[1].split()[0]
    mina = info["min angle"].split()[0]
    panels.append((open(svg).read(), caption, f"{tris} triangles &middot; min angle {mina}&deg;"))

robust = os.path.join(tmp, "robust.png")
subprocess.run([BIN, "robust", robust], check=True, capture_output=True)
b64 = base64.b64encode(open(robust, "rb").read()).decode()

legend = "".join(f'<span><i style="background:{c}"></i>{t}</span>' for c, t in
                 [("#5b1a45", "0&deg;"), ("#c23b4e", "15&deg;"), ("#f08a4b", "25&deg;"), ("#3fa796", "35&deg;"), ("#2b6f9e", "48&deg;"), ("#e9e4c9", "60&deg;")])
html = f"""<html><head><style>
body {{ margin:0; background:#14121a; color:#e9e4c9; font:15px/1.4 ui-sans-serif,system-ui,sans-serif; padding:26px 30px; width:1340px }}
h1 {{ font-size:26px; margin:0 0 2px; letter-spacing:.5px }} .sub {{ color:#a7a095; margin-bottom:18px }}
.row {{ display:flex; gap:22px }} .p {{ flex:1 }} .p svg {{ width:100%; height:auto; display:block; border-radius:6px }}
.cap {{ margin-top:6px; color:#f4efe1 }} .cap small {{ color:#a7a095; display:block }}
.legend span {{ margin-right:14px; color:#a7a095 }} .legend i {{ display:inline-block; width:12px; height:12px; margin-right:5px; vertical-align:-1px; border-radius:2px }}
.rb {{ display:flex; gap:26px; align-items:center; margin-top:22px }} .rb img {{ width:640px; image-rendering:pixelated; border-radius:6px }}
</style></head><body>
<h1>tessera</h1><div class="sub">robust Delaunay / constrained Delaunay triangulation and Ruppert quality meshing in Go &mdash; triangles coloured by smallest angle &nbsp; <span class="legend">{legend}</span></div>
<div class="row">{''.join(f'<div class="p">{s}<div class="cap">{c}<small>{d}</small></div></div>' for s, c, d in panels)}</div>
<div class="rb"><img src="data:image/png;base64,{b64}"><div><b>orient2d(p, (12,12), (24,24))</b> for p on a 256&times;256 grid of
adjacent doubles near (0.5, 0.5).<br><br><span style="color:#3fa796">&#9632;</span> left &nbsp; <span style="color:#c23b4e">&#9632;</span> right &nbsp; <span style="color:#f4efe1">&#9632;</span> collinear<br><br>
Left: naive floating point &mdash; 17.5% of answers wrong.<br>Right: tessera's filtered exact predicate &mdash; the true line.</div></div>
</body></html>"""
with sync_playwright() as p:
    b = p.chromium.launch(args=["--disable-gpu"])
    pg = b.new_page(viewport={"width": 1400, "height": 900}, device_scale_factor=1)
    pg.set_content(html)
    pg.wait_for_timeout(300)
    pg.screenshot(path=os.path.join(HERE, "screenshot.png"), full_page=True, timeout=120000)
    b.close()
print("wrote screenshot.png")
