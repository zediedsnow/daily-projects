-- Transient analysis against ngspice-42 and against closed-form answers.
--   lua5.4 tests/tran.lua
-- Each circuit runs in both simulators with tight tolerances; waveforms are
-- resampled on a common grid and compared relative to the signal's swing.
local dir = arg[0]:match("^(.*)/tests/") or "."
package.path = dir .. "/?.lua;" .. dir .. "/tests/?.lua;" .. package.path
local parser = require("spark.parser")
local engine = require("spark.engine")
local ng = require("ngspice")

local OPTS = "reltol=1e-6 abstol=1e-15 vntol=1e-9 chgtol=1e-18"

local function interp(ts, vs, t)
  local lo, hi = 1, #ts
  if t <= ts[1] then return vs[1] end
  if t >= ts[hi] then return vs[hi] end
  while hi - lo > 1 do
    local mid = (lo + hi) // 2
    if ts[mid] <= t then lo = mid else hi = mid end
  end
  local w = (t - ts[lo]) / (ts[hi] - ts[lo])
  return vs[lo] + (vs[hi] - vs[lo]) * w
end

local cases = {
  { name = "RC low-pass, pulse train", tran = "tran 10n 30u", probes = { "v(out)" }, body = [[
v1 in 0 pulse(0 1 1u 20n 20n 5u 10u)
r1 in out 1k
c1 out 0 1n
]] },
  { name = "series RLC ringing", tran = "tran 2n 4u", probes = { "v(c)", "i(l1)" }, body = [[
v1 in 0 pulse(0 1 100n 1n 1n 10u 20u)
r1 in a 10
l1 a c 10u
c1 c 0 1n
]] },
  { name = "transformer (coupled inductors)", tran = "tran 5n 6u", probes = { "v(s)", "v(p)" }, body = [[
v1 in 0 sin(0 5 1meg)
r1 in p 50
lp p 0 100u
ls s 0 25u
k1 lp ls 0.98
rl s 0 100
]] },
  { name = "diode bridge rectifier", tran = "tran 20u 40m", probes = { "v(pos,neg)" }, body = [[
v1 a b sin(0 10 50)
r0 b 0 1meg
d1 a pos dm
d2 b pos dm
d3 neg a dm
d4 neg b dm
c1 pos neg 100u
rl pos neg 1k
rn neg 0 1meg
.model dm d is=2.5e-9 n=1.75 rs=0.04 cjo=50p tt=4u
]] },
  { name = "BJT common-emitter amplifier", tran = "tran 2u 2m", probes = { "v(c)", "v(e)" }, body = [[
vcc vcc 0 12
vin in 0 sin(0 50m 2k)
c1 in b 10u
r1 vcc b 47k
r2 b 0 10k
rc vcc c 4.7k
re e 0 1k
ce e 0 100u
q1 c b e qn
.model qn npn is=1e-14 bf=200 br=4 vaf=80 cje=8p cjc=3p tf=0.4n tr=50n rb=10
]] },
  { name = "CMOS ring oscillator (5 stages)", tran = "tran 0.2n 60n", probes = { "v(n1)", "v(n3)" }, period = 1.65, body = [[
vdd vdd 0 3.3
.subckt inv in out vdd
mp out in vdd vdd pch w=4u l=0.5u
mn out in 0 0 nch w=2u l=0.5u
.ends
x1 n1 n2 vdd inv
x2 n2 n3 vdd inv
x3 n3 n4 vdd inv
x4 n4 n5 vdd inv
x5 n5 n1 vdd inv
c1 n1 0 20f
.ic v(n1)=0
.model nch nmos vto=0.6 kp=110u lambda=0.04 gamma=0.4 cgso=0.3n cgdo=0.3n cbd=5f cbs=5f
.model pch pmos vto=-0.7 kp=40u lambda=0.05 gamma=0.5 cgso=0.3n cgdo=0.3n cbd=8f cbs=8f
]] },
  { name = "diode clipper with PWL drive", tran = "tran 1u 1m", probes = { "v(out)" }, body = [[
v1 in 0 pwl(0 0 0.2m 5 0.4m -5 0.6m 3 1m 0)
r1 in out 1k
d1 out 0 dm
d2 0 out dm
.model dm d is=1e-14 cjo=2p
]] },
}

-- mean period from rising crossings of a level, ignoring the start-up
local function period(ts, vs, level, after)
  local cross = {}
  for k = 2, #ts do
    if ts[k] > after and vs[k - 1] < level and vs[k] >= level then
      local w = (level - vs[k - 1]) / (vs[k] - vs[k - 1])
      cross[#cross + 1] = ts[k - 1] + w * (ts[k] - ts[k - 1])
    end
  end
  if #cross < 2 then return nil end
  return (cross[#cross] - cross[1]) / (#cross - 1), #cross - 1
end

local worst, fails = 0, 0
for _, c in ipairs(cases) do
  local body = "title\n" .. c.body
  local plots, log = ng.run(body, { c.tran }, OPTS)
  local nplot = plots[1]
  local note = ""
  if log:match("Timestep too small") then
    -- ngspice gives up with the tight tolerances: compare against its
    -- default-tolerance run instead (and say so)
    note = ("  [ngspice aborted at t=%s with tight tolerances; compared with its default run]"):format(log:match("time = ([%d%.e%-+]+)"))
    nplot = ng.run(body, { c.tran })[1]
  end
  local deck = parser.parse(body .. ".options " .. OPTS .. "\n." .. c.tran .. "\n.end\n")
  local res = engine.run(deck)[1]
  local tstop = res.analysis.tstop
  local out = {}
  local cerr = 0
  for _, probe in ipairs(c.probes) do
    local output = require("spark.output")
    local f = output.expr(res, probe)
    local sv = {}
    for k = 1, #res.scale.values do sv[k] = f(k) end
    -- ngspice vector
    local a, b = probe:match("^v%(([^,]+),([^%)]+)%)$")
    local nv
    if a then
      nv = {}
      local va, vb = nplot.values["v(" .. a .. ")"], nplot.values["v(" .. b .. ")"]
      for k = 1, #va do nv[k] = va[k] - vb[k] end
    else
      nv = nplot.values[probe] or nplot.values[probe:gsub("x(%d)%.", "x%1.")]
    end
    local lo, hi = math.huge, -math.huge
    for _, v in ipairs(nv) do lo, hi = math.min(lo, v), math.max(hi, v) end
    local swing = math.max(hi - lo, 1e-12)
    local e = 0
    if c.period then
      local ps, ncyc = period(res.scale.values, sv, c.period, 10e-9)
      local pn = period(nplot.values.time, nv, c.period, 10e-9)
      e = math.abs(ps - pn) / pn
      out[#out + 1] = ("%s period %.4g ns vs %.4g ns (%d cycles, error %.1e)"):format(probe, ps * 1e9, pn * 1e9, ncyc, e)
      cerr = math.max(cerr, e)
      goto continue
    end
    local N = 4000
    for k = 0, N do
      local t = tstop * k / N
      local d = math.abs(interp(res.scale.values, sv, t) - interp(nplot.values.time, nv, t))
      e = math.max(e, d / swing)
    end
    cerr = math.max(cerr, e)
    out[#out + 1] = ("%s %.2e"):format(probe, e)
    ::continue::
  end
  local ok = cerr < (note ~= "" and 2e-2 or 2e-3)
  if not ok then fails = fails + 1 end
  worst = math.max(worst, cerr)
  print(("%-36s %5d steps (ngspice %5d)  max error / swing: %s %s"):format(c.name, res.stats.steps,
    #nplot.values.time - 1, table.concat(out, ", "), ok and "" or "  <-- FAIL") .. note)
end

-- closed-form checks with default tolerances
local function run(text) return engine.run(parser.parse(text))[1] end
local output = require("spark.output")
do
  local r = run("rc\nv1 in 0 pwl(0 0 1n 1)\nr1 in out 1k\nc1 out 0 1u\n.tran 10u 5m\n.end\n")
  local f = output.expr(r, "v(out)")
  local e = 0
  for k, t in ipairs(r.scale.values) do
    if t > 1e-5 then e = math.max(e, math.abs(f(k) - (1 - math.exp(-(t - 0.5e-9) / 1e-3)))) end
  end
  print(("RC charging vs 1-exp(-t/RC):           max error %.2e V over %d steps"):format(e, #r.scale.values))
  worst_rc = e
  if e > 2e-3 then fails = fails + 1 end
end
do
  -- LC tank released from an initial condition: v = cos(t/sqrt(LC))
  local r = run("lc\nl1 a 0 1m\nc1 a 0 1u\n.ic v(a)=1\n.tran 0.2u 2m uic\n.end\n")
  local f = output.expr(r, "v(a)")
  local w = 1 / math.sqrt(1e-3 * 1e-6)
  local e = 0
  for k, t in ipairs(r.scale.values) do e = math.max(e, math.abs(f(k) - math.cos(w * t))) end
  print(("LC tank vs cos(t/sqrt(LC)), 10 cycles:  max error %.2e V over %d steps"):format(e, #r.scale.values))
  if e > 1e-3 then fails = fails + 1 end
end
print(fails == 0 and "all transient checks passed" or (fails .. " transient checks FAILED"))
os.exit(fails == 0 and 0 or 1)
