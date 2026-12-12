#!/usr/bin/env lua5.4
-- spark: a SPICE circuit simulator in pure Lua.
--   lua5.4 spark.lua deck.cir [--raw] [--svg plot.svg] [--quiet]
local dir = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
package.path = dir .. "/?.lua;" .. package.path

local parser = require("spark.parser")
local engine = require("spark.engine")
local output = require("spark.output")
local plot = require("spark.plot")

local function usage()
  io.stderr:write([[
usage: spark.lua deck.cir [options]
  --raw          dump every vector at full precision (tab separated)
  --svg FILE     plot the .print outputs of every analysis to an SVG file
  --quiet        no tables (useful with --svg)
]])
  os.exit(2)
end

local file, raw, svg, quiet
local i = 1
while arg[i] do
  local a = arg[i]
  if a == "--raw" then raw = true
  elseif a == "--svg" then i = i + 1; svg = arg[i] or usage()
  elseif a == "--quiet" then quiet = true
  elseif a:sub(1, 1) == "-" then usage()
  else file = a end
  i = i + 1
end
if not file then usage() end

local fh = assert(io.open(file, "r"))
local text = fh:read("a")
fh:close()

local ok, err = pcall(function()
  local deck = parser.parse(text)
  local t0 = os.clock()
  local results = engine.run(deck)
  local elapsed = os.clock() - t0
  for _, res in ipairs(results) do
    if raw then output.raw(res)
    elseif not quiet then output.table(deck, res); io.write("\n") end
  end
  if not raw and not quiet then
    local ckt = results[1].ckt
    io.write(("%d unknowns, %d devices, %.3f s\n"):format(ckt.n, #ckt.devices, elapsed))
  end
  if svg then
    local panels = {}
    for _, res in ipairs(results) do
      if res.kind ~= "op" then
        local cols = output.columns(deck, res)
        local panel = { series = {}, xlog = res.kind == "ac" and res.analysis.variation ~= "lin" }
        panel.xlabel = ({ dc = res.scale.name, ac = "frequency (Hz)", tran = "time (s)" })[res.kind]
        panel.title = ({ dc = "DC sweep", ac = "AC analysis", tran = "Transient" })[res.kind]
        local units = {}
        for _, c in ipairs(cols) do
          local ys = {}
          for k = 1, #res.scale.values do ys[k] = c.f(k) end
          panel.series[#panel.series + 1] = { label = c.label, xs = res.scale.values, ys = ys }
          units[c.label:match("^(%a+)")] = true
        end
        local u = next(units)
        panel.ylabel = ({ v = "volts", vm = "volts", vdb = "dB", vp = "degrees", i = "amps", im = "amps" })[u] or ""
        panels[#panels + 1] = panel
      end
    end
    local f = assert(io.open(svg, "w"))
    f:write(plot.svg(panels, { title = deck.title }))
    f:close()
  end
end)
if not ok then
  io.stderr:write("spark: ", tostring(err), "\n")
  os.exit(1)
end
