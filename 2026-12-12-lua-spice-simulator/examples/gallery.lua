-- Renders the example decks into one SVG gallery (used for screenshot.png).
--   lua5.4 examples/gallery.lua > gallery.svg
local dir = arg[0]:match("^(.*)/examples/") or "."
package.path = dir .. "/?.lua;" .. package.path
local parser = require("spark.parser")
local engine = require("spark.engine")
local output = require("spark.output")
local plot = require("spark.plot")

local function load(name)
  local f = assert(io.open(dir .. "/examples/" .. name))
  local deck = parser.parse(f:read("a"))
  f:close()
  return deck, engine.run(deck)
end

local function series(res, expr, label, opts)
  local f = output.expr(res, expr)
  local xs, ys = {}, {}
  local scale = (opts and opts.xscale) or 1
  for k, x in ipairs(res.scale.values) do xs[k] = x * scale; ys[k] = f(k) end
  local s = { label = label or expr, xs = xs, ys = ys }
  if opts then for k, v in pairs(opts) do s[k] = v end end
  return s
end

local panels = {}
do
  local _, r = load("sallen_key.cir")
  panels[#panels + 1] = { title = "4th-order Butterworth low-pass (two Sallen-Key stages, op-amp macro model)",
    xlabel = "frequency (Hz)", ylabel = "dB", xlog = true,
    series = { series(r[1], "vdb(out)", "|H(f)| (dB)") } }
end
do
  local _, r = load("ce_amplifier.cir")
  local tr = r[3]
  panels[#panels + 1] = { title = "Common-emitter amplifier: 20 mV, 1 kHz in -> output (Gummel-Poon BJT)",
    xlabel = "time (ms)", ylabel = "volts",
    series = { series(tr, "v(in)", "v(in) x 20", { xscale = 1e3, ys_mul = 20 }), series(tr, "v(out)", "v(out)", { xscale = 1e3 }) } }
  for k, y in ipairs(panels[#panels].series[1].ys) do panels[#panels].series[1].ys[k] = y * 20 end
end
do
  local _, r = load("ring_oscillator.cir")
  local tr = r[1]
  panels[#panels + 1] = { title = "Five-stage CMOS ring oscillator (level-1 MOSFETs, subcircuits)",
    xlabel = "time (ns)", ylabel = "volts",
    series = { series(tr, "v(n1)", "v(n1)", { xscale = 1e9 }), series(tr, "v(n2)", "v(n2)", { xscale = 1e9 }),
      series(tr, "v(n3)", "v(n3)", { xscale = 1e9 }) } }
end
do
  local _, r = load("bridge_rectifier.cir")
  local tr = r[1]
  panels[#panels + 1] = { title = "Bridge rectifier, 100 uF reservoir, 1k load (diodes with charge storage)",
    xlabel = "time (ms)", ylabel = "volts",
    series = { series(tr, "v(a,b)", "v(ac)", { xscale = 1e3, width = 1.2, dash = "4 3" }), series(tr, "v(pos,neg)", "v(dc out)", { xscale = 1e3 }) } }
end
io.write(plot.svg(panels, { title = "spark: SPICE circuit simulation in pure Lua", width = 1000, panel_height = 270 }))
