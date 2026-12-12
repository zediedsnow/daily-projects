-- spark.devices: device models and their MNA stamps.
--
-- Every device implements
--   setup(ckt)            allocate branch unknowns, internal nodes, state slots
--   load(ckt)             stamp the Newton linearisation at ckt.x (DC or transient)
--   acload(ckt, w)        stamp the small-signal model at the operating point
-- and optionally trunc(ckt) (local-truncation-error timestep), breaks(ckt, list).
--
-- Nonlinear models follow ngspice-42 equations (dioload.c, bjtload.c,
-- mos1load.c) so results can be checked against it number for number.
local D = {}

local CHARGE = 1.6021766208e-19
local BOLTZ = 1.38064852e-23
local REFTEMP = 300.15
local VT = BOLTZ * REFTEMP / CHARGE
D.VT = VT
local E = math.exp(1)
local exp, log, sqrt, abs, max, min = math.exp, math.log, math.sqrt, math.abs, math.max, math.min
local MAX_EXP_ARG = 709

local function model_of(deck, e, kinds)
  local m = deck.models[e.model]
  if not m then error(e.name .. ": unknown model '" .. tostring(e.model) .. "'", 0) end
  if not kinds[m.kind] then error(e.name .. ": model " .. m.name .. " has wrong type " .. m.kind, 0) end
  return m
end

local function param(m, key, default)
  local v = m.params[key]
  if v == nil then return default end
  return v
end

-- ngspice DEVpnjlim: limit junction voltage steps so exp() stays sane.
local function pnjlim(vnew, vold, vt, vcrit)
  if vnew > vcrit and abs(vnew - vold) > vt + vt then
    if vold > 0 then
      local arg = 1 + (vnew - vold) / vt
      if arg > 0 then vnew = vold + vt * log(arg) else vnew = vcrit end
    else
      vnew = vt * log(vnew / vt)
    end
    return vnew, true
  elseif vnew < 0 then
    local arg
    if vold > 0 then arg = -1 * vold - 1 else arg = 2 * vold - 1 end
    if vnew < arg then return arg, true end
  end
  return vnew, false
end
D.pnjlim = pnjlim

-- ngspice DEVfetlim / DEVlimvds for MOSFETs.
local function fetlim(vnew, vold, vto)
  local vtsthi = abs(2 * (vold - vto)) + 2
  local vtstlo = vtsthi / 2 + 2
  local vtox = vto + 3.5
  local delv = vnew - vold
  if vold >= vto then
    if vold >= vtox then
      if delv <= 0 then
        if vnew >= vtox then
          if -delv > vtstlo then vnew = vold - vtstlo end
        else
          vnew = max(vnew, vto + 2)
        end
      else
        if delv >= vtsthi then vnew = vold + vtsthi end
      end
    else
      if delv <= 0 then vnew = max(vnew, vto - 0.5) else vnew = min(vnew, vto + 4) end
    end
  else
    if delv <= 0 then
      if -delv > vtsthi then vnew = vold - vtsthi end
    else
      local vtemp = vto + 0.5
      if vnew <= vtemp then
        if delv > vtstlo then vnew = vold + vtstlo end
      else
        vnew = vtemp
      end
    end
  end
  return vnew
end

local function limvds(vnew, vold)
  if vold >= 3.5 then
    if vnew > vold then vnew = min(vnew, 3 * vold + 2)
    elseif vnew < 3.5 then vnew = max(vnew, 2) end
  else
    if vnew > vold then vnew = min(vnew, 4) else vnew = max(vnew, -0.5) end
  end
  return vnew
end

-- pn-junction current with ngspice's reverse-region cubic and gmin.
local function junction(v, isat, vte, gmin)
  local c, g
  if v >= -3 * vte then
    local ev = exp(min(MAX_EXP_ARG, v / vte))
    c, g = isat * (ev - 1), isat * ev / vte
  else
    local arg = 3 * vte / (v * E)
    arg = arg * arg * arg
    c, g = -isat * (1 + arg), isat * 3 * arg / v
  end
  return c + gmin * v, g + gmin
end

-- Depletion charge and capacitance with the FC*VJ linear extension.
local function depletion(v, cj0, vj, m, fc)
  if cj0 == 0 then return 0, 0 end
  local fcpb = fc * vj
  if v < fcpb then
    local arg = 1 - v / vj
    local sarg = exp(-m * log(arg))
    return vj * cj0 * (1 - arg * sarg) / (1 - m), cj0 * sarg
  else
    local f1 = vj * (1 - exp((1 - m) * log(1 - fc))) / (1 - m)
    local f2 = exp((1 + m) * log(1 - fc))
    local f3 = 1 - fc * (1 + m)
    local q = cj0 * f1 + cj0 / f2 * (f3 * (v - fcpb) + m / (2 * vj) * (v * v - fcpb * fcpb))
    return q, cj0 / f2 * (f3 + m * v / vj)
  end
end

---------------------------------------------------------------------------
-- Independent source waveforms
---------------------------------------------------------------------------
local function wave(src, t, ckt)
  local fn, a = src.fn, src.args
  if not fn then return src.dc end
  local tstep = ckt.tstep or 1
  local tstop = ckt.tstop or 1
  if fn == "pulse" then
    local v1, v2 = a[1] or 0, a[2] or 0
    local td, tr, tf = a[3] or 0, a[4] or 0, a[5] or 0
    if tr == 0 then tr = tstep end
    if tf == 0 then tf = tstep end
    local pw, per = a[6] or tstop, a[7] or tstop
    if pw == 0 then pw = tstop end
    if per == 0 then per = tstop end
    if t < td then return v1 end
    local tt = t - td
    if per > 0 and tt >= per then tt = tt - per * math.floor(tt / per) end
    if tt < tr then return v1 + (v2 - v1) * tt / tr
    elseif tt < tr + pw then return v2
    elseif tt < tr + pw + tf then return v2 + (v1 - v2) * (tt - tr - pw) / tf
    else return v1 end
  elseif fn == "sin" then
    local vo, va = a[1] or 0, a[2] or 0
    local freq = a[3] or (1 / tstop)
    if freq == 0 then freq = 1 / tstop end
    local td, theta, phase = a[4] or 0, a[5] or 0, (a[6] or 0) * math.pi / 180
    if t <= td then return vo + va * math.sin(phase) end
    local tt = t - td
    return vo + va * exp(-tt * theta) * math.sin(2 * math.pi * freq * tt + phase)
  elseif fn == "pwl" then
    local n = #a // 2
    if n == 0 then return 0 end
    if t <= a[1] then return a[2] end
    for k = 1, n - 1 do
      local t1, v1, t2, v2 = a[2 * k - 1], a[2 * k], a[2 * k + 1], a[2 * k + 2]
      if t <= t2 then
        if t2 == t1 then return v2 end
        return v1 + (v2 - v1) * (t - t1) / (t2 - t1)
      end
    end
    return a[2 * n]
  elseif fn == "exp" then
    local v1, v2 = a[1] or 0, a[2] or 0
    local td1 = a[3] or 0
    local tau1 = a[4] or tstep
    local td2 = a[5] or (td1 + tstep)
    local tau2 = a[6] or tstep
    if t <= td1 then return v1 end
    local v = v1 + (v2 - v1) * (1 - exp(-(t - td1) / tau1))
    if t > td2 then v = v + (v1 - v2) * (1 - exp(-(t - td2) / tau2)) end
    return v
  end
  return src.dc
end
D.wave = wave

local function source_value(src, ckt)
  if ckt.mode == "tran" then return wave(src, ckt.time, ckt) * ckt.srcfact end
  local v
  if src.dcgiven or not src.fn then v = src.dc else v = wave(src, 0, ckt) end
  if ckt.sweep and ckt.sweep[src] then v = ckt.sweep[src] end
  return v * ckt.srcfact
end

local function source_breaks(src, ckt, list)
  local fn, a = src.fn, src.args
  if fn == "pulse" then
    local tstep, tstop = ckt.tstep, ckt.tstop
    local td, tr, tf = a[3] or 0, a[4] or 0, a[5] or 0
    if tr == 0 then tr = tstep end
    if tf == 0 then tf = tstep end
    local pw, per = a[6] or tstop, a[7] or tstop
    if pw == 0 then pw = tstop end
    if per == 0 then per = tstop end
    local base = td
    local count = 0
    while base <= tstop and count < 100000 do
      list[#list + 1] = base
      list[#list + 1] = base + tr
      list[#list + 1] = base + tr + pw
      list[#list + 1] = base + tr + pw + tf
      if per <= 0 then break end
      base = base + per
      count = count + 1
    end
  elseif fn == "pwl" then
    for k = 1, #a, 2 do list[#list + 1] = a[k] end
  elseif fn == "sin" then
    if (a[4] or 0) > 0 then list[#list + 1] = a[4] end
  elseif fn == "exp" then
    list[#list + 1] = a[3] or 0
    list[#list + 1] = a[5] or ((a[3] or 0) + ckt.tstep)
  end
end

---------------------------------------------------------------------------
-- Linear elements
---------------------------------------------------------------------------
local Resistor = {}
Resistor.__index = Resistor
function Resistor:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  if self.e.value == 0 then error(self.e.name .. ": zero resistance", 0) end
  self.g = 1 / self.e.value
end
function Resistor:load(ckt) ckt:cond(self.a, self.b, self.g) end
function Resistor:acload(ckt) ckt:accond(self.a, self.b, self.g, 0) end
function Resistor:current(ckt, x) return (x[self.a] - x[self.b]) * self.g end

local Capacitor = {}
Capacitor.__index = Capacitor
function Capacitor:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  self.c = self.e.value
  self.ic = self.e.params and self.e.params.ic
  self.q = ckt:states(2)
end
function Capacitor:load(ckt)
  if ckt.mode ~= "tran" then return end
  local x = ckt.x
  local v = x[self.a] - x[self.b]
  if ckt.init == "tran" and ckt.uic and self.ic then v = self.ic end
  local s0 = ckt.s0
  s0[self.q] = self.c * v
  if ckt.init == "tran" then
    ckt.s1[self.q] = s0[self.q]
    return
  end
  local geq, cq = ckt:integrate(self.q, self.c)
  ckt:nlcurrent(self.a, self.b, cq, geq, self.a, self.b, v)
end
function Capacitor:acload(ckt, w) ckt:accond(self.a, self.b, 0, w * self.c) end
function Capacitor:trunc(ckt) return ckt:terr(self.q) end

local Inductor = {}
Inductor.__index = Inductor
function Inductor:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  self.br = ckt:branch(self.e.name)
  self.l = self.e.value
  self.ic = self.e.params and self.e.params.ic
  self.q = ckt:states(2)
  self.mut = {}
end
function Inductor:load(ckt)
  local a, b, j = self.a, self.b, self.br
  ckt:add(a, j, 1); ckt:add(b, j, -1)
  ckt:add(j, a, 1); ckt:add(j, b, -1)
  if ckt.mode ~= "tran" then return end
  local x = ckt.x
  local i = x[j]
  if ckt.init == "tran" and ckt.uic and self.ic then i = self.ic end
  local flux = self.l * i
  for _, m in ipairs(self.mut) do flux = flux + m.m * x[m.other.br] end
  local s0 = ckt.s0
  s0[self.q] = flux
  if ckt.init == "tran" then ckt.s1[self.q] = flux; return end
  local ag0 = ckt.ag0
  local _, veq = ckt:integrate(self.q, self.l)
  -- branch equation: va - vb - dflux/dt = 0, linearised in the branch currents
  ckt:add(j, j, -ag0 * self.l)
  local rhs = veq - ag0 * self.l * i
  for _, m in ipairs(self.mut) do
    ckt:add(j, m.other.br, -ag0 * m.m)
    rhs = rhs - ag0 * m.m * x[m.other.br]
  end
  ckt:rhs(j, rhs)
end
function Inductor:acload(ckt, w)
  local a, b, j = self.a, self.b, self.br
  ckt:acadd(a, j, 1, 0); ckt:acadd(b, j, -1, 0)
  ckt:acadd(j, a, 1, 0); ckt:acadd(j, b, -1, 0)
  ckt:acadd(j, j, 0, -w * self.l)
  for _, m in ipairs(self.mut) do ckt:acadd(j, m.other.br, 0, -w * m.m) end
end
function Inductor:trunc(ckt) return ckt:terr(self.q) end

local Mutual = {}
Mutual.__index = Mutual
function Mutual:setup(ckt) end
function Mutual:link(ckt)
  local l1, l2 = ckt.byname[self.e.l1], ckt.byname[self.e.l2]
  if not l1 or not l2 or getmetatable(l1) ~= Inductor or getmetatable(l2) ~= Inductor then
    error(self.e.name .. ": coupling needs two inductors", 0)
  end
  local k = self.e.value
  if abs(k) > 1 then error(self.e.name .. ": |k| must be <= 1", 0) end
  local m = k * sqrt(l1.l * l2.l)
  l1.mut[#l1.mut + 1] = { other = l2, m = m }
  l2.mut[#l2.mut + 1] = { other = l1, m = m }
end
function Mutual:load() end
function Mutual:acload() end

local VSource = {}
VSource.__index = VSource
function VSource:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  self.br = ckt:branch(self.e.name)
  self.src = self.e.src
end
function VSource:load(ckt)
  local a, b, j = self.a, self.b, self.br
  ckt:add(a, j, 1); ckt:add(b, j, -1)
  ckt:add(j, a, 1); ckt:add(j, b, -1)
  ckt:rhs(j, source_value(self.src, ckt))
end
function VSource:acload(ckt)
  local a, b, j = self.a, self.b, self.br
  ckt:acadd(a, j, 1, 0); ckt:acadd(b, j, -1, 0)
  ckt:acadd(j, a, 1, 0); ckt:acadd(j, b, -1, 0)
  local ph = self.src.acphase * math.pi / 180
  ckt:acrhs(j, self.src.acmag * math.cos(ph), self.src.acmag * math.sin(ph))
end
function VSource:breaks(ckt, list) source_breaks(self.src, ckt, list) end

local ISource = {}
ISource.__index = ISource
function ISource:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  self.src = self.e.src
end
function ISource:load(ckt)
  local v = source_value(self.src, ckt)
  ckt:rhs(self.a, -v); ckt:rhs(self.b, v)
end
function ISource:acload(ckt)
  local ph = self.src.acphase * math.pi / 180
  local re, im = self.src.acmag * math.cos(ph), self.src.acmag * math.sin(ph)
  ckt:acrhs(self.a, -re, -im); ckt:acrhs(self.b, re, im)
end
function ISource:breaks(ckt, list) source_breaks(self.src, ckt, list) end

-- E: VCVS
local VCVS = {}
VCVS.__index = VCVS
function VCVS:setup(ckt)
  local n = self.e.nodes
  self.a, self.b, self.ca, self.cb = ckt:node(n[1]), ckt:node(n[2]), ckt:node(n[3]), ckt:node(n[4])
  self.br = ckt:branch(self.e.name)
end
function VCVS:stamp(add, k)
  local j = self.br
  add(self.a, j, 1); add(self.b, j, -1)
  add(j, self.a, 1); add(j, self.b, -1)
  add(j, self.ca, -k); add(j, self.cb, k)
end
function VCVS:load(ckt) self:stamp(function(i, j, v) ckt:add(i, j, v) end, self.e.value) end
function VCVS:acload(ckt) self:stamp(function(i, j, v) ckt:acadd(i, j, v, 0) end, self.e.value) end

-- G: VCCS
local VCCS = {}
VCCS.__index = VCCS
VCCS.setup = function(self, ckt)
  local n = self.e.nodes
  self.a, self.b, self.ca, self.cb = ckt:node(n[1]), ckt:node(n[2]), ckt:node(n[3]), ckt:node(n[4])
end
function VCCS:stamp(add, g)
  add(self.a, self.ca, g); add(self.a, self.cb, -g)
  add(self.b, self.ca, -g); add(self.b, self.cb, g)
end
function VCCS:load(ckt) self:stamp(function(i, j, v) ckt:add(i, j, v) end, self.e.value) end
function VCCS:acload(ckt) self:stamp(function(i, j, v) ckt:acadd(i, j, v, 0) end, self.e.value) end

-- F: CCCS, H: CCVS (controlled by a voltage source's branch current)
local CCCS = {}
CCCS.__index = CCCS
function CCCS:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
end
function CCCS:link(ckt)
  local c = ckt.byname[self.e.ctrl]
  if not c or not c.br then error(self.e.name .. ": controlling source " .. self.e.ctrl .. " not found", 0) end
  self.cbr = c.br
end
function CCCS:stamp(add, k) add(self.a, self.cbr, k); add(self.b, self.cbr, -k) end
function CCCS:load(ckt) self:stamp(function(i, j, v) ckt:add(i, j, v) end, self.e.value) end
function CCCS:acload(ckt) self:stamp(function(i, j, v) ckt:acadd(i, j, v, 0) end, self.e.value) end

local CCVS = {}
CCVS.__index = CCVS
function CCVS:setup(ckt)
  self.a, self.b = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  self.br = ckt:branch(self.e.name)
end
CCVS.link = CCCS.link
function CCVS:stamp(add, r)
  local j = self.br
  add(self.a, j, 1); add(self.b, j, -1)
  add(j, self.a, 1); add(j, self.b, -1)
  add(j, self.cbr, -r)
end
function CCVS:load(ckt) self:stamp(function(i, j, v) ckt:add(i, j, v) end, self.e.value) end
function CCVS:acload(ckt) self:stamp(function(i, j, v) ckt:acadd(i, j, v, 0) end, self.e.value) end

---------------------------------------------------------------------------
-- Diode
---------------------------------------------------------------------------
local Diode = {}
Diode.__index = Diode
function Diode:setup(ckt, deck)
  local m = model_of(deck, self.e, { d = true })
  local area = self.e.area
  self.is = param(m, "is", 1e-14) * area
  self.n = param(m, "n", 1)
  self.rs = param(m, "rs", 0) / area
  self.cjo = param(m, "cjo", param(m, "cj0", 0)) * area
  self.vj = param(m, "vj", 1)
  self.mj = param(m, "m", 0.5)
  self.fc = param(m, "fc", 0.5)
  self.tt = param(m, "tt", 0)
  self.bv = m.params.bv
  self.ibv = param(m, "ibv", 1e-3) * area
  self.vte = self.n * VT
  self.vcrit = self.vte * log(self.vte / (sqrt(2) * self.is))
  self.a, self.k = ckt:node(self.e.nodes[1]), ckt:node(self.e.nodes[2])
  if self.rs > 0 then self.ai = ckt:internal(self.e.name .. "#anode") else self.ai = self.a end
  if self.bv then
    -- SPICE3 diotemp: adjust BV so the breakdown current at -BV is IBV
    local bv, vt, csat = self.bv, self.vte, self.is
    local cbv = self.ibv
    local xbv
    if cbv < csat * bv / vt then
      xbv = bv
    else
      local tol = 1e-3 * cbv
      xbv = bv - vt * log(1 + cbv / csat)
      for _ = 1, 25 do
        xbv = bv - vt * log(cbv / csat + 1 - xbv / vt)
        local xcbv = csat * (exp((bv - xbv) / vt) - 1 + xbv / vt)
        if abs(xcbv - cbv) <= tol then break end
      end
    end
    self.tbv = xbv
  end
  self.st = ckt:states(3) -- vd, q, cq
end
function Diode:load(ckt)
  local x, s0 = ckt.x, ckt.s0
  local vd
  local st = self.st
  if ckt.init == "junction" then
    vd = self.vcrit
  elseif ckt.init == "tran" then
    vd = ckt.uic and (x[self.ai] - x[self.k]) or ckt.s1[st]
  elseif ckt.nolimit then
    vd = x[self.ai] - x[self.k]
  else
    vd = x[self.ai] - x[self.k]
    local vold = s0[st]
    local lim
    if self.tbv and vd < min(0, -self.tbv + 10 * self.vte) then
      local vt = -(vd + self.tbv)
      vt, lim = pnjlim(vt, -(vold + self.tbv), self.vte, self.vcrit)
      vd = -(vt + self.tbv)
    else
      vd, lim = pnjlim(vd, vold, self.vte, self.vcrit)
    end
    if lim then ckt.noncon = ckt.noncon + 1 end
  end
  local cd, gd
  local csat, vte, gmin = self.is, self.vte, ckt.gmin
  if vd >= -3 * vte then
    local ev = exp(min(MAX_EXP_ARG, vd / vte))
    cd, gd = csat * (ev - 1), csat * ev / vte
  elseif not self.tbv or vd >= -self.tbv then
    local arg = 3 * vte / (vd * E)
    arg = arg * arg * arg
    cd, gd = -csat * (1 + arg), csat * 3 * arg / vd
  else
    local ev = exp(-(self.tbv + vd) / vte)
    cd, gd = -csat * ev, csat * ev / vte
  end
  cd, gd = cd + gmin * vd, gd + gmin
  s0[st] = vd
  self.gd = gd
  if self.rs > 0 then ckt:cond(self.a, self.ai, 1 / self.rs) end
  -- junction + diffusion charge
  if ckt.mode == "tran" or ckt.mode == "smsig" then
    local q, c = depletion(vd, self.cjo, self.vj, self.mj, self.fc)
    q = q + self.tt * cd
    c = c + self.tt * gd
    self.cap = c
    if ckt.mode == "tran" then
      s0[st + 1] = q
      if ckt.init == "tran" then
        ckt.s1[st + 1] = q
      else
        local geq, cq = ckt:integrate(st + 1, c)
        cd, gd = cd + cq, gd + geq
      end
    end
  end
  ckt:nlcurrent(self.ai, self.k, cd, gd, self.ai, self.k, vd)
end
function Diode:acload(ckt, w)
  if self.rs > 0 then ckt:accond(self.a, self.ai, 1 / self.rs, 0) end
  ckt:accond(self.ai, self.k, self.gd, w * (self.cap or 0))
end
function Diode:trunc(ckt)
  if self.cjo == 0 and self.tt == 0 then return math.huge end
  return ckt:terr(self.st + 1)
end
function Diode:current(ckt, x) return nil end

---------------------------------------------------------------------------
-- BJT: Gummel-Poon (ngspice bjtload.c), no excess phase / quasi-saturation
---------------------------------------------------------------------------
local BJT = {}
BJT.__index = BJT
function BJT:setup(ckt, deck)
  local m = model_of(deck, self.e, { npn = true, pnp = true })
  local area = self.e.area
  self.type = m.kind == "npn" and 1 or -1
  self.is = param(m, "is", 1e-16) * area
  self.bf = param(m, "bf", 100)
  self.br = param(m, "br", 1)
  self.nf = param(m, "nf", 1)
  self.nr = param(m, "nr", 1)
  local vaf, var = param(m, "vaf", param(m, "va", 0)), param(m, "var", param(m, "vb", 0))
  self.ivaf = vaf ~= 0 and 1 / vaf or 0
  self.ivar = var ~= 0 and 1 / var or 0
  local ikf, ikr = param(m, "ikf", param(m, "ik", 0)), param(m, "ikr", 0)
  self.oik = ikf ~= 0 and 1 / (ikf * area) or 0
  self.oikr = ikr ~= 0 and 1 / (ikr * area) or 0
  self.ise = param(m, "ise", 0) * area
  self.ne = param(m, "ne", 1.5)
  self.isc = param(m, "isc", 0) * area
  self.nc = param(m, "nc", 2)
  self.rb = param(m, "rb", 0) / area
  self.rc = param(m, "rc", 0) / area
  self.re = param(m, "re", 0) / area
  self.cje = param(m, "cje", 0) * area
  self.vje = param(m, "vje", param(m, "pe", 0.75))
  self.mje = param(m, "mje", param(m, "me", 0.33))
  self.cjc = param(m, "cjc", 0) * area
  self.vjc = param(m, "vjc", param(m, "pc", 0.75))
  self.mjc = param(m, "mjc", param(m, "mc", 0.33))
  self.fc = param(m, "fc", 0.5)
  self.tf = param(m, "tf", 0)
  self.tr = param(m, "tr", 0)
  local n = self.e.nodes
  self.c, self.b, self.ee = ckt:node(n[1]), ckt:node(n[2]), ckt:node(n[3])
  self.ci = self.rc > 0 and ckt:internal(self.e.name .. "#collector") or self.c
  self.bi = self.rb > 0 and ckt:internal(self.e.name .. "#base") or self.b
  self.ei = self.re > 0 and ckt:internal(self.e.name .. "#emitter") or self.ee
  self.vcrit = VT * log(VT / (sqrt(2) * self.is))
  self.st = ckt:states(6) -- vbe, vbc, qbe, cqbe, qbc, cqbc
end
function BJT:load(ckt)
  local x, s0, st, tp = ckt.x, ckt.s0, self.st, self.type
  local vbe, vbc
  if ckt.init == "junction" then
    vbe, vbc = self.vcrit, 0
  elseif ckt.init == "tran" and not ckt.uic then
    vbe, vbc = ckt.s1[st], ckt.s1[st + 1]
  elseif ckt.init == "tran" or ckt.nolimit then
    vbe = tp * (x[self.bi] - x[self.ei])
    vbc = tp * (x[self.bi] - x[self.ci])
  else
    vbe = tp * (x[self.bi] - x[self.ei])
    vbc = tp * (x[self.bi] - x[self.ci])
    local l1, l2
    vbe, l1 = pnjlim(vbe, s0[st], VT * self.nf, self.vcrit)
    vbc, l2 = pnjlim(vbc, s0[st + 1], VT * self.nr, self.vcrit)
    if l1 or l2 then ckt.noncon = ckt.noncon + 1 end
  end
  s0[st], s0[st + 1] = vbe, vbc
  local gmin = ckt.gmin
  local vtn = VT * self.nf
  local cbe, gbe = junction(vbe, self.is, vtn, 0)
  local cben, gben = 0, 0
  if self.ise ~= 0 then cben, gben = junction(vbe, self.ise, self.ne * VT, 0) end
  cben, gben = cben + gmin * vbe, gben + gmin
  local vtr = VT * self.nr
  local cbc, gbc = junction(vbc, self.is, vtr, 0)
  local cbcn, gbcn = 0, 0
  if self.isc ~= 0 then cbcn, gbcn = junction(vbc, self.isc, self.nc * VT, 0) end
  cbcn, gbcn = cbcn + gmin * vbc, gbcn + gmin
  -- base charge
  local q1 = 1 / (1 - self.ivaf * vbc - self.ivar * vbe)
  local qb, dqbdve, dqbdvc
  if self.oik == 0 and self.oikr == 0 then
    qb = q1
    dqbdve = q1 * qb * self.ivar
    dqbdvc = q1 * qb * self.ivaf
  else
    local q2 = self.oik * cbe + self.oikr * cbc
    local arg = max(0, 1 + 4 * q2)
    local sqarg = 1
    if arg ~= 0 then sqarg = sqrt(arg) end
    qb = q1 * (1 + sqarg) / 2
    dqbdve = q1 * (qb * self.ivar + self.oik * gbe / sqarg)
    dqbdvc = q1 * (qb * self.ivaf + self.oikr * gbc / sqarg)
  end
  local cc = (cbe - cbc) / qb - cbc / self.br - cbcn
  local cb = cbe / self.bf + cben + cbc / self.br + cbcn
  local gpi = gbe / self.bf + gben
  local gmu = gbc / self.br + gbcn
  local go = (gbc + (cbe - cbc) * dqbdvc / qb) / qb
  local gm = (gbe - (cbe - cbc) * dqbdve / qb) / qb - go
  -- charges
  local cqbe, cqbc = 0, 0
  local gcbe, gcbc, gcx = 0, 0, 0
  if ckt.mode == "tran" or ckt.mode == "smsig" then
    local cbe_d, gbe_d, geqcb = cbe, gbe, 0
    if self.tf ~= 0 and vbe > 0 then
      cbe_d = cbe / qb
      gbe_d = (gbe - cbe_d * dqbdve) / qb
      geqcb = self.tf * (-cbe_d * dqbdvc) / qb
    end
    local qd, cd = depletion(vbe, self.cje, self.vje, self.mje, self.fc)
    local qbe = self.tf * cbe_d + qd
    local capbe = self.tf * gbe_d + cd
    local qd2, cd2 = depletion(vbc, self.cjc, self.vjc, self.mjc, self.fc)
    local qbc = self.tr * cbc + qd2
    local capbc = self.tr * gbc + cd2
    self.capbe, self.capbc, self.geqcb = capbe, capbc, geqcb
    if ckt.mode == "tran" then
      s0[st + 2], s0[st + 4] = qbe, qbc
      if ckt.init == "tran" then
        ckt.s1[st + 2], ckt.s1[st + 4] = qbe, qbc
      else
        local g1; g1, cqbe = ckt:integrate(st + 2, capbe)
        local g2; g2, cqbc = ckt:integrate(st + 4, capbc)
        gcbe, gcbc, gcx = g1, g2, geqcb * ckt.ag0
      end
    end
  end
  self.gpi, self.gmu, self.gm, self.go = gpi, gmu, gm, go
  -- parasitic resistances
  if self.rc > 0 then ckt:cond(self.c, self.ci, 1 / self.rc) end
  if self.rb > 0 then ckt:cond(self.b, self.bi, 1 / self.rb) end
  if self.re > 0 then ckt:cond(self.ee, self.ei, 1 / self.re) end
  local C, B, Em = self.ci, self.bi, self.ei
  local vbe_a, vbc_a = tp * vbe, tp * vbc
  -- collector current c'->e': derivatives gm+go wrt vbe, -(go) wrt vbc ... plus mu
  local it = (cbe - cbc) / qb
  self.cc, self.cb = cc, cb
  ckt:nlcurrent2(C, Em, tp * it, B, Em, gm + go, vbe_a, B, C, -go, vbc_a)
  -- base->emitter current (diode-like) and base->collector current
  ckt:nlcurrent(B, Em, tp * (cbe / self.bf + cben + cqbe), gpi + gcbe, B, Em, vbe_a)
  if gcx ~= 0 then
    -- d(cqbe)/dvbc cross term
    ckt:nlcurrent(B, Em, 0, gcx, B, C, vbc_a)
  end
  ckt:nlcurrent(B, C, tp * (cbc / self.br + cbcn + cqbc), gmu + gcbc, B, C, vbc_a)
end
function BJT:acload(ckt, w)
  if self.rc > 0 then ckt:accond(self.c, self.ci, 1 / self.rc, 0) end
  if self.rb > 0 then ckt:accond(self.b, self.bi, 1 / self.rb, 0) end
  if self.re > 0 then ckt:accond(self.ee, self.ei, 1 / self.re, 0) end
  local C, B, Em = self.ci, self.bi, self.ei
  ckt:actrans(C, Em, B, Em, self.gm + self.go, 0)
  ckt:actrans(C, Em, B, C, -self.go, 0)
  ckt:actrans(B, Em, B, Em, self.gpi, w * (self.capbe or 0))
  ckt:actrans(B, Em, B, C, 0, w * (self.geqcb or 0))
  ckt:actrans(B, C, B, C, self.gmu, w * (self.capbc or 0))
end
function BJT:trunc(ckt)
  local h = math.huge
  if self.cje ~= 0 or self.tf ~= 0 then h = min(h, ckt:terr(self.st + 2)) end
  if self.cjc ~= 0 or self.tr ~= 0 then h = min(h, ckt:terr(self.st + 4)) end
  return h
end

---------------------------------------------------------------------------
-- MOSFET level 1 (Shichman-Hodges, ngspice mos1load.c); overlap and bulk
-- junction capacitances, no Meyer gate capacitance (TOX unsupported).
---------------------------------------------------------------------------
local MOS = {}
MOS.__index = MOS
function MOS:setup(ckt, deck)
  local m = model_of(deck, self.e, { nmos = true, pmos = true })
  if (m.level or 1) ~= 1 then error(self.e.name .. ": only MOSFET level 1 is supported", 0) end
  if m.params.tox then error(self.e.name .. ": TOX (Meyer capacitances) not supported", 0) end
  local p = self.e.params or {}
  self.type = m.kind == "nmos" and 1 or -1
  self.w = p.w or 1e-4
  self.l = p.l or 1e-4
  local ld = param(m, "ld", 0)
  self.leff = self.l - 2 * ld
  self.vto = param(m, "vto", param(m, "vt0", 0))
  self.kp = param(m, "kp", 2e-5)
  self.gamma = param(m, "gamma", 0)
  self.phi = param(m, "phi", 0.6)
  self.lambda = param(m, "lambda", 0)
  self.isat = param(m, "is", 1e-14)
  self.rd = param(m, "rd", 0)
  self.rs = param(m, "rs", 0)
  self.cbd = param(m, "cbd", 0)
  self.cbs = param(m, "cbs", 0)
  self.pb = param(m, "pb", 0.8)
  self.mj = param(m, "mj", 0.5)
  self.fc = param(m, "fc", 0.5)
  self.cgso = param(m, "cgso", 0) * self.w
  self.cgdo = param(m, "cgdo", 0) * self.w
  self.cgbo = param(m, "cgbo", 0) * self.leff
  self.beta = self.kp * self.w / self.leff
  self.sphi = sqrt(self.phi)
  self.vbi = self.vto - self.type * self.gamma * self.sphi
  local n = self.e.nodes
  self.d, self.g, self.s, self.bk = ckt:node(n[1]), ckt:node(n[2]), ckt:node(n[3]), ckt:node(n[4])
  self.di = self.rd > 0 and ckt:internal(self.e.name .. "#drain") or self.d
  self.si = self.rs > 0 and ckt:internal(self.e.name .. "#source") or self.s
  -- states: vbs, vgs, vds, qgs, cqgs, qgd, cqgd, qgb, cqgb, qbd, cqbd, qbs, cqbs
  self.st = ckt:states(13)
  self.mode_ = 1
end
function MOS:load(ckt)
  local x, s0, st, tp = ckt.x, ckt.s0, self.st, self.type
  local D_, G_, S_, B_ = self.di, self.g, self.si, self.bk
  local vbs, vgs, vds
  if ckt.init == "junction" then
    vbs, vgs, vds = -1, tp * self.vto, 0
    if self.vto == 0 and false then vgs = 0 end
  elseif ckt.init == "tran" and not ckt.uic then
    vbs, vgs, vds = ckt.s1[st], ckt.s1[st + 1], ckt.s1[st + 2]
  elseif ckt.init == "tran" or ckt.nolimit then
    vbs = tp * (x[B_] - x[S_])
    vgs = tp * (x[G_] - x[S_])
    vds = tp * (x[D_] - x[S_])
  else
    vbs = tp * (x[B_] - x[S_])
    vgs = tp * (x[G_] - x[S_])
    vds = tp * (x[D_] - x[S_])
    local vbsold, vgsold, vdsold = s0[st], s0[st + 1], s0[st + 2]
    local vbdold = vbsold - vdsold
    local vgdold = vgsold - vdsold
    local von = tp * (self.von or self.vto)
    local vgs0, vds0, vbs0 = vgs, vds, vbs
    local vbd0 = vbs - vds
    if vdsold >= 0 then
      vgs = fetlim(vgs, vgsold, von)
      vds = vgs - (vgs0 - vds0)  -- vgd preserved
      vds = limvds(vds, vdsold)
    else
      local vgd = vgs - vds
      vgd = fetlim(vgd, vgdold, von)
      vds = vgs - vgd
      vds = -limvds(-vds, -vdsold)
      vgs = vgd + vds
    end
    local vt = VT
    local vcrit = vt * log(vt / (sqrt(2) * self.isat))
    local lim
    if vds >= 0 then
      vbs, lim = pnjlim(vbs, vbsold, vt, vcrit)
    else
      local vbd
      vbd, lim = pnjlim(vbd0, vbdold, vt, vcrit)
      vbs = vbd + vds
    end
    local eps = 1e-12 * (abs(vgs0) + abs(vds0) + 1)
    if lim or abs(vgs - vgs0) > eps or abs(vds - vds0) > eps then ckt.noncon = ckt.noncon + 1 end
  end
  s0[st], s0[st + 1], s0[st + 2] = vbs, vgs, vds
  local vbd = vbs - vds
  local gmin = ckt.gmin
  -- bulk junctions
  local cbs, gbs, cbd, gbd
  if vbs <= -3 * VT then gbs = gmin; cbs = gbs * vbs - self.isat
  else local ev = exp(min(MAX_EXP_ARG, vbs / VT)); gbs = self.isat * ev / VT + gmin; cbs = self.isat * (ev - 1) + gmin * vbs end
  if vbd <= -3 * VT then gbd = gmin; cbd = gbd * vbd - self.isat
  else local ev = exp(min(MAX_EXP_ARG, vbd / VT)); gbd = self.isat * ev / VT + gmin; cbd = self.isat * (ev - 1) + gmin * vbd end
  -- drain current
  local mode = vds >= 0 and 1 or -1
  local vgsx, vbsx, vdsx
  if mode == 1 then vgsx, vbsx, vdsx = vgs, vbs, vds else vgsx, vbsx, vdsx = vgs - vds, vbd, -vds end
  local sarg
  if vbsx <= 0 then sarg = sqrt(self.phi - vbsx)
  else
    sarg = self.sphi - vbsx / (self.sphi + self.sphi)
    sarg = max(0, sarg)
  end
  local von = self.vbi * tp + self.gamma * sarg
  local vgst = vgsx - von
  local cdrain, gm, gds, gmbs = 0, 0, 0, 0
  if vgst > 0 then
    -- d(von)/d(vbs): ngspice uses gamma/(2*sarg) everywhere, which is not
    -- the slope of its own threshold curve under forward body bias. spark
    -- uses the exact slope (same DC solution, better Newton steps, AC that
    -- is the true derivative); ".options gmbscompat=1" reproduces ngspice.
    local arg = 0
    if sarg > 0 then
      if vbsx <= 0 or ckt.opts.gmbscompat then arg = self.gamma / (sarg + sarg)
      else arg = self.gamma / (self.sphi + self.sphi) end
    end
    local betap = self.beta * (1 + self.lambda * vdsx)
    if vgst <= vdsx then
      cdrain = betap * vgst * vgst * 0.5
      gm = betap * vgst
      gds = self.lambda * self.beta * vgst * vgst * 0.5
      gmbs = gm * arg
    else
      cdrain = betap * vdsx * (vgst - 0.5 * vdsx)
      gm = betap * vdsx
      gds = betap * (vgst - vdsx) + self.lambda * self.beta * vdsx * (vgst - 0.5 * vdsx)
      gmbs = gm * arg
    end
  end
  self.von = tp * von
  self.gm, self.gds, self.gmbs, self.gbd, self.gbs, self.mode_ = gm, gds, gmbs, gbd, gbs, mode
  -- capacitances (overlap + bulk junction depletion)
  local cqgs, cqgd, cqgb, cqbd, cqbs = 0, 0, 0, 0, 0
  local ggs, ggd, ggb, gqbd, gqbs = 0, 0, 0, 0, 0
  local qbd, capbd = depletion(vbd, self.cbd, self.pb, self.mj, self.fc)
  local qbs, capbs = depletion(vbs, self.cbs, self.pb, self.mj, self.fc)
  self.capbd, self.capbs = capbd, capbs
  if ckt.mode == "tran" then
    local vgd = vgs - vds
    local vgb = vgs - vbs
    s0[st + 3] = self.cgso * vgs
    s0[st + 5] = self.cgdo * vgd
    s0[st + 7] = self.cgbo * vgb
    s0[st + 9] = qbd
    s0[st + 11] = qbs
    if ckt.init == "tran" then
      for k = 3, 11, 2 do ckt.s1[st + k] = s0[st + k] end
    else
      ggs, cqgs = ckt:integrate(st + 3, self.cgso)
      ggd, cqgd = ckt:integrate(st + 5, self.cgdo)
      ggb, cqgb = ckt:integrate(st + 7, self.cgbo)
      gqbd, cqbd = ckt:integrate(st + 9, capbd)
      gqbs, cqbs = ckt:integrate(st + 11, capbs)
    end
  end
  if self.rd > 0 then ckt:cond(self.d, self.di, 1 / self.rd) end
  if self.rs > 0 then ckt:cond(self.s, self.si, 1 / self.rs) end
  local vgs_a, vds_a, vbs_a = tp * vgs, tp * vds, tp * vbs
  local vbd_a, vgd_a = tp * vbd, tp * (vgs - vds)
  if mode == 1 then
    -- I(d->s) = tp*cdrain(vgs, vds, vbs)
    ckt:nlcurrent3(D_, S_, tp * cdrain, G_, S_, gm, vgs_a, D_, S_, gds, vds_a, B_, S_, gmbs, vbs_a)
  else
    -- I(s->d) = tp*cdrain(vgd, vsd, vbd)
    ckt:nlcurrent3(S_, D_, tp * cdrain, G_, D_, gm, vgd_a, S_, D_, gds, -vds_a, B_, D_, gmbs, vbd_a)
  end
  ckt:nlcurrent(B_, S_, tp * (cbs + cqbs), gbs + gqbs, B_, S_, vbs_a)
  ckt:nlcurrent(B_, D_, tp * (cbd + cqbd), gbd + gqbd, B_, D_, vbd_a)
  if ckt.mode == "tran" and ckt.init ~= "tran" then
    ckt:nlcurrent(G_, S_, tp * cqgs, ggs, G_, S_, vgs_a)
    ckt:nlcurrent(G_, D_, tp * cqgd, ggd, G_, D_, vgd_a)
    ckt:nlcurrent(G_, B_, tp * cqgb, ggb, G_, B_, tp * (vgs - vbs))
  end
end
function MOS:acload(ckt, w)
  if self.rd > 0 then ckt:accond(self.d, self.di, 1 / self.rd, 0) end
  if self.rs > 0 then ckt:accond(self.s, self.si, 1 / self.rs, 0) end
  local D_, G_, S_, B_ = self.di, self.g, self.si, self.bk
  if self.mode_ == 1 then
    ckt:actrans(D_, S_, G_, S_, self.gm, 0)
    ckt:actrans(D_, S_, D_, S_, self.gds, 0)
    ckt:actrans(D_, S_, B_, S_, self.gmbs, 0)
  else
    ckt:actrans(S_, D_, G_, D_, self.gm, 0)
    ckt:actrans(S_, D_, S_, D_, self.gds, 0)
    ckt:actrans(S_, D_, B_, D_, self.gmbs, 0)
  end
  ckt:accond(B_, S_, self.gbs, w * self.capbs)
  ckt:accond(B_, D_, self.gbd, w * self.capbd)
  ckt:accond(G_, S_, 0, w * self.cgso)
  ckt:accond(G_, D_, 0, w * self.cgdo)
  ckt:accond(G_, B_, 0, w * self.cgbo)
end
function MOS:trunc(ckt)
  -- like ngspice's mos1trun.c only the gate charges steer the timestep
  local h = math.huge
  local caps = { self.cgso, self.cgdo, self.cgbo }
  for k = 1, 3 do
    if caps[k] ~= 0 then h = min(h, ckt:terr(self.st + 1 + 2 * k)) end
  end
  return h
end

local classes = {
  r = Resistor, c = Capacitor, l = Inductor, k = Mutual, v = VSource, i = ISource,
  e = VCVS, g = VCCS, f = CCCS, h = CCVS, d = Diode, q = BJT, m = MOS,
}

function D.make(e)
  local cls = classes[e.kind]
  if not cls then error("unsupported element " .. e.name, 0) end
  return setmetatable({ e = e, name = e.name }, cls)
end

D.classes = classes
return D
