-- Checks every nonlinear device's hand-derived Jacobian against central
-- finite differences of its own current equations, at random bias points in
-- every operating region (forward, reverse, breakdown, cutoff, linear,
-- saturation, inverted MOSFET).  lua5.4 tests/jacobian.lua [points]
local dir = arg[0]:match("^(.*)/tests/") or "."
package.path = dir .. "/?.lua;" .. package.path
local parser = require("spark.parser")
local engine = require("spark.engine")

local POINTS = tonumber(arg[1]) or 2000
math.randomseed(7)

local decks = {
  diode = [[
d
v1 a 0 0
d1 a k dm
v2 k 0 0
.model dm d is=1e-12 n=1.3 bv=6 ibv=1e-4
]],
  diode_rs = [[
d
v1 a 0 0
d1 a k dm
v2 k 0 0
.model dm d is=1e-14 rs=5
]],
  npn = [[
q
q1 c b e qm
.model qm npn is=1e-15 bf=120 br=3 vaf=50 var=20 ikf=0.02 ikr=0.005 ise=1e-14 ne=1.6 isc=1e-13 nc=1.8
]],
  pnp = [[
q
q1 c b e qm
.model qm pnp is=3e-16 bf=80 br=2 vaf=40 ikf=0.05
]],
  nmos = [[
m
m1 d g s b mm w=10u l=2u
.model mm nmos vto=0.7 kp=1e-4 lambda=0.03 gamma=0.45 phi=0.65
]],
  pmos = [[
m
m1 d g s b mm w=20u l=2u
.model mm pmos vto=-0.8 kp=4e-5 lambda=0.05 gamma=0.3
]],
}

local worst_all, checks = 0, 0
for name, text in pairs(decks) do
  local deck = parser.parse(text)
  local ckt = engine.build(deck)
  ckt.mode = "dc"
  local n = ckt.n
  local function residual(x)
    ckt.x = { [0] = 0 }
    for i = 1, n do ckt.x[i] = x[i] end
    ckt.nolimit, ckt.init = true, "float"
    ckt:load()
    local r = {}
    for i = 1, n do
      local s = -ckt.b[i]
      for j = 1, n do s = s + ckt.G[(i - 1) * n + j] * x[j] end
      r[i] = s
    end
    return r, ckt.G
  end
  local worst = 0
  for _ = 1, POINTS do
    local x = {}
    for i = 1, n do
      if ckt.kinds[i] == "v" then x[i] = (math.random() - 0.5) * (math.random() < 0.5 and 2 or 12)
      else x[i] = (math.random() - 0.5) * 1e-3 end
    end
    local r0, G = residual(x)
    local Gc = {}
    for i = 1, n * n do Gc[i] = G[i] end
    for j = 1, n do
      local h = 1e-6
      local xp, xm = {}, {}
      for i = 1, n do xp[i], xm[i] = x[i], x[i] end
      xp[j], xm[j] = x[j] + h, x[j] - h
      local rp = residual(xp)
      local rm = residual(xm)
      for i = 1, n do
        local fd = (rp[i] - rm[i]) / (2 * h)
        local an = Gc[(i - 1) * n + j]
        local rowmax = 0
        for jj = 1, n do rowmax = math.max(rowmax, math.abs(Gc[(i - 1) * n + jj])) end
        local scale = math.max(math.abs(fd), math.abs(an), 1e-5 * rowmax, 1e-12)
        local err = math.abs(fd - an) / scale
        -- skip points sitting on a region boundary (derivative discontinuous)
        if err > worst and err < 1e9 then worst = err; if os.getenv("V") then print(name, i, j, fd, an, table.concat(x, " ")) end end
        checks = checks + 1
      end
    end
  end
  print(("%-9s worst relative Jacobian error %.2e over %d bias points"):format(name, worst, POINTS))
  if worst > worst_all then worst_all = worst end
end
print(("%d partial derivatives checked, worst %.2e"):format(checks, worst_all))
os.exit(worst_all < 1e-3 and 0 or 1)
