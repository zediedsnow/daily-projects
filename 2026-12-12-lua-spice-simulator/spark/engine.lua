-- spark.engine: modified nodal analysis, Newton-Raphson with junction
-- limiting, gmin and source stepping, DC sweep, AC small-signal, and
-- transient analysis with trapezoidal integration and LTE timestep control.
local num = require("spark.num")
local devices = require("spark.devices")
local abs, max, min, sqrt = math.abs, math.max, math.min, math.sqrt

local Ckt = {}
Ckt.__index = Ckt

local DEFAULTS = {
  reltol = 1e-3, abstol = 1e-12, vntol = 1e-6, chgtol = 1e-14, trtol = 7,
  gmin = 1e-12, itl1 = 100, itl4 = 10, maxord = 2,
}

------------------------------------------------------------------ building
function Ckt:node(name)
  if name == "0" or name == "gnd" then return 0 end
  local i = self.nodeidx[name]
  if not i then
    i = #self.names + 1
    self.names[i] = name
    self.kinds[i] = "v"
    self.nodeidx[name] = i
  end
  return i
end

function Ckt:internal(name)
  local i = #self.names + 1
  self.names[i] = name
  self.kinds[i] = "v"
  self.internalnode[i] = true
  return i
end

function Ckt:branch(name)
  local i = #self.names + 1
  self.names[i] = name .. "#branch"
  self.kinds[i] = "i"
  self.branchof[name] = i
  return i
end

function Ckt:states(k)
  local s = self.nstates + 1
  self.nstates = self.nstates + k
  return s
end

local function build(deck)
  local ckt = setmetatable({
    deck = deck, names = {}, kinds = {}, nodeidx = {}, internalnode = {},
    branchof = {}, nstates = 0, devices = {}, byname = {},
    opts = {}, mode = "dc", init = "float", srcfact = 1, noncon = 0,
    diaggmin = 0, time = 0,
  }, Ckt)
  for k, v in pairs(DEFAULTS) do ckt.opts[k] = v end
  for k, v in pairs(deck.options) do ckt.opts[k] = v end
  ckt.gmin = ckt.opts.gmin
  -- declare user nodes in netlist order first so the numbering is stable
  for _, e in ipairs(deck.elements) do
    if e.nodes then for _, n in ipairs(e.nodes) do ckt:node(n) end end
  end
  for _, e in ipairs(deck.elements) do
    local d = devices.make(e)
    if ckt.byname[e.name] then error("duplicate element name " .. e.name, 0) end
    ckt.byname[e.name] = d
    ckt.devices[#ckt.devices + 1] = d
  end
  for _, d in ipairs(ckt.devices) do d:setup(ckt, deck) end
  for _, d in ipairs(ckt.devices) do if d.link then d:link(ckt) end end
  ckt.n = #ckt.names
  ckt.x = { [0] = 0 }
  for i = 1, ckt.n do ckt.x[i] = 0 end
  local function zeros() local t = {}; for i = 1, ckt.nstates + 1 do t[i] = 0 end; return t end
  ckt.s0, ckt.s1, ckt.s2, ckt.s3 = zeros(), zeros(), zeros(), zeros()
  ckt.zeros = zeros
  return ckt
end

------------------------------------------------------------------ stamping
function Ckt:add(i, j, v)
  if i > 0 and j > 0 then
    local o = (i - 1) * self.n + j
    self.G[o] = self.G[o] + v
  end
end
function Ckt:rhs(i, v) if i > 0 then self.b[i] = self.b[i] + v end end
function Ckt:cond(a, b, g)
  self:add(a, a, g); self:add(b, b, g); self:add(a, b, -g); self:add(b, a, -g)
end
-- Nonlinear branch current p->q = i0 + g*(v(n1,n2) - v0).
function Ckt:nlcurrent(p, q, i0, g, n1, n2, v0)
  if g ~= 0 then
    self:add(p, n1, g); self:add(p, n2, -g); self:add(q, n1, -g); self:add(q, n2, g)
  end
  local ieq = i0 - g * v0
  self:rhs(p, -ieq); self:rhs(q, ieq)
end
function Ckt:nlcurrent2(p, q, i0, a1, b1, g1, v1, a2, b2, g2, v2)
  self:add(p, a1, g1); self:add(p, b1, -g1); self:add(q, a1, -g1); self:add(q, b1, g1)
  self:add(p, a2, g2); self:add(p, b2, -g2); self:add(q, a2, -g2); self:add(q, b2, g2)
  local ieq = i0 - g1 * v1 - g2 * v2
  self:rhs(p, -ieq); self:rhs(q, ieq)
end
function Ckt:nlcurrent3(p, q, i0, a1, b1, g1, v1, a2, b2, g2, v2, a3, b3, g3, v3)
  self:add(p, a1, g1); self:add(p, b1, -g1); self:add(q, a1, -g1); self:add(q, b1, g1)
  self:add(p, a2, g2); self:add(p, b2, -g2); self:add(q, a2, -g2); self:add(q, b2, g2)
  self:add(p, a3, g3); self:add(p, b3, -g3); self:add(q, a3, -g3); self:add(q, b3, g3)
  local ieq = i0 - g1 * v1 - g2 * v2 - g3 * v3
  self:rhs(p, -ieq); self:rhs(q, ieq)
end

-- Numerical integration of a charge state (slot) and its current (slot+1).
function Ckt:integrate(slot, cap)
  local s0, s1 = self.s0, self.s1
  local cq
  if self.order == 1 then
    cq = self.ag0 * (s0[slot] - s1[slot])
  else
    cq = self.ag0 * (s0[slot] - s1[slot]) - s1[slot + 1]
  end
  s0[slot + 1] = cq
  return self.ag0 * cap, cq
end

-- Local truncation error timestep estimate for a charge state (ngspice CKTterr).
function Ckt:terr(slot)
  local o = self.opts
  local s = { self.s0, self.s1, self.s2, self.s3 }
  local volttol = o.abstol + o.reltol * max(abs(self.s0[slot + 1]), abs(self.s1[slot + 1]))
  local chargetol = max(abs(self.s0[slot]), abs(self.s1[slot]))
  chargetol = o.reltol * max(chargetol, o.chgtol) / self.deltaold[1]
  local tol = max(volttol, chargetol)
  local order = self.order
  local diff, dt = {}, {}
  for i = 1, order + 2 do diff[i] = s[i][slot] end
  for i = 1, order + 1 do dt[i] = self.deltaold[i] end
  local j = order
  while true do
    for i = 1, j + 1 do diff[i] = (diff[i] - diff[i + 1]) / dt[i] end
    j = j - 1
    if j < 0 then break end
    for i = 1, j + 1 do dt[i] = dt[i + 1] + self.deltaold[i] end
  end
  local factor = order == 1 and 0.5 or 1 / 12
  local del = o.trtol * tol / max(o.abstol, factor * abs(diff[1]))
  if order == 2 then del = sqrt(del) elseif order > 2 then del = del ^ (1 / order) end
  return del
end

-- AC stamping into the complex matrix.
function Ckt:acadd(i, j, re, im)
  if i > 0 and j > 0 then
    local o = (i - 1) * self.n + j
    self.Gr[o] = self.Gr[o] + re
    self.Gi[o] = self.Gi[o] + im
  end
end
function Ckt:accond(a, b, g, c)
  self:acadd(a, a, g, c); self:acadd(b, b, g, c)
  self:acadd(a, b, -g, -c); self:acadd(b, a, -g, -c)
end
-- transadmittance: current p->q = (g + jc) * v(n1,n2)
function Ckt:actrans(p, q, n1, n2, g, c)
  self:acadd(p, n1, g, c); self:acadd(p, n2, -g, -c)
  self:acadd(q, n1, -g, -c); self:acadd(q, n2, g, c)
end
function Ckt:acrhs(i, re, im)
  if i > 0 then self.br_[i] = self.br_[i] + re; self.bi_[i] = self.bi_[i] + im end
end

------------------------------------------------------------------ Newton
function Ckt:load()
  local n = self.n
  local G, b = {}, {}
  for i = 1, n * n do G[i] = 0 end
  for i = 1, n do b[i] = 0 end
  self.G, self.b = G, b
  self.noncon = 0
  for _, d in ipairs(self.devices) do d:load(self) end
  local pt = self.ptran
  if pt then
    -- pseudo-transient: a conductance g=C/h to the previous pseudo-time
    -- solution on every node, i.e. a backward-Euler step of node capacitors
    for i = 1, n do
      if self.kinds[i] == "v" then
        G[(i - 1) * n + i] = G[(i - 1) * n + i] + pt.g
        b[i] = b[i] + pt.g * pt.xprev[i]
      end
    end
  end
  if self.forced then
    -- .ic during the transient's operating point (and .nodeset in its first
    -- phase): tie the node to its value through 1e10 S, as ngspice does
    for i, v in pairs(self.forced) do
      G[(i - 1) * n + i] = G[(i - 1) * n + i] + 1e10
      b[i] = b[i] + 1e10 * v
    end
  end
  if self.diaggmin > 0 then
    for i = 1, n do
      if self.kinds[i] == "v" then G[(i - 1) * n + i] = G[(i - 1) * n + i] + self.diaggmin end
    end
  end
end

-- Returns true when converged. x is updated in place.
function Ckt:newton(maxiter, firstinit)
  local o = self.opts
  local x = self.x
  local n = self.n
  self.init = firstinit or "float"
  for iter = 1, maxiter do
    self:load()
    local xn, bad, noise = num.solve_refined(self.G, self.b, n, 2)
    if not xn then
      self.singular = self.names[bad]
      return false, iter
    end
    local conv = self.noncon == 0 and self.init == "float"
    if conv then
      for i = 1, n do
        local a, b = xn[i], x[i]
        local tol
        if self.kinds[i] == "v" then tol = o.reltol * max(abs(a), abs(b)) + o.vntol
        else tol = o.reltol * max(abs(a), abs(b)) + o.abstol end
        -- never ask for more digits than the linear solve can deliver
        if noise then tol = tol + 16 * abs(noise[i]) end
        if abs(a - b) > tol or a ~= a then conv = false; break end
      end
    end
    if self.damp and not conv then
      -- damped Newton: cap the largest node-voltage update
      local big = 0
      for i = 1, n do
        if self.kinds[i] == "v" then big = max(big, abs(xn[i] - x[i])) end
      end
      local alpha = big > self.damp and self.damp / big or 1
      for i = 1, n do x[i] = x[i] + alpha * (xn[i] - x[i]) end
    else
      for i = 1, n do x[i] = xn[i] end
    end
    self.iterations = (self.iterations or 0) + 1
    if conv then return true, iter end
    self.init = "float"
  end
  return false, maxiter
end

local function copy_into(dst, src) for i = 1, #src do dst[i] = src[i] end end

-- DC operating point with the ngspice fallback ladder:
-- plain Newton, then gmin stepping, then source stepping.
function Ckt:op(guess)
  self.mode = self.mode == "tran" and "tran" or "dc"
  if not guess and next(self.deck.nodesets) and not self.forced then
    -- .nodeset: solve once with the nodes tied, then release them
    local f = {}
    for node, v in pairs(self.deck.nodesets) do
      local i = self.nodeidx[node]
      if i then f[i] = v end
    end
    self.forced = f
    local ok = pcall(self.op, self, false)
    self.forced = nil
    if ok and self:newton(self.opts.itl1) then return true, "newton from .nodeset" end
  end
  local x0 = {}
  copy_into(x0, self.x)
  local ok = self:newton(self.opts.itl1, guess and "float" or "junction")
  if ok then return true, "newton" end
  -- gmin stepping: first a shunt on every node diagonal, then "true" gmin
  -- stepping where the junction gmin of every device is raised, each with an
  -- adaptive step that backs off when Newton fails.
  local function ladder(set, g0, final)
    -- follows ngspice's new_gmin(): an adaptive factor that grows after easy
    -- steps and shrinks (fourth root) after failures, retrying from the last
    -- converged point.
    for i = 1, self.n do self.x[i] = 0 end
    copy_into(self.s0, self.zeros())
    local factor = 10
    local old = g0
    local g = old / factor
    local first = true
    local xs, ss = {}, {}
    local have = false
    while true do
      set(g)
      local conv, iters = self:newton(50, first and "junction" or nil)
      if conv then
        first = false
        have = true
        if g <= final then break end
        copy_into(xs, self.x); copy_into(ss, self.s0)
        if iters <= 12 then factor = min(factor * sqrt(factor), 10) end
        if iters > 37 then factor = sqrt(factor) end
        old = g
        if g < factor * max(final, 1e-30) then
          g = final
        else
          g = g / factor
          if final == 0 and g < 1e-14 then g = 0 end
        end
      else
        if factor < 1.00005 then set(final); return false end
        factor = sqrt(sqrt(factor))
        g = old / factor
        if have then copy_into(self.x, xs); copy_into(self.s0, ss)
        else
          for i = 1, self.n do self.x[i] = 0 end
          copy_into(self.s0, self.zeros())
          first = true
        end
      end
    end
    set(final)
    return self:newton(self.opts.itl1)
  end
  local gmin0 = self.opts.gmin
  -- damped Newton from scratch
  for i = 1, self.n do self.x[i] = 0 end
  copy_into(self.s0, self.zeros())
  self.damp = 0.5
  ok = self:newton(self.opts.itl1 * 4, "junction")
  self.damp = nil
  if ok then return true, "damped Newton" end
  if ladder(function(g) self.diaggmin = g end, 1e-2, 0) then return true, "gmin stepping" end
  if ladder(function(g) self.gmin = g end, 1e-2, gmin0) then return true, "true gmin stepping" end
  self.gmin = gmin0
  -- pseudo-transient continuation: put a capacitor on every node and march
  -- in pseudo-time towards the steady state, growing the step when Newton
  -- converges easily; the steady state of that trajectory is the DC solution.
  do
    for i = 1, self.n do self.x[i] = 0 end
    copy_into(self.s0, self.zeros())
    local pt = { g = 1, xprev = {} }
    copy_into(pt.xprev, self.x)
    self.ptran = pt
    local first = true
    local ss = {}
    copy_into(ss, self.s0)
    local done = false
    for _ = 1, 5000 do
      local conv, iters = self:newton(40, first and "junction" or nil)
      if conv then
        first = false
        local moved = 0
        for i = 1, self.n do
          if self.kinds[i] == "v" then moved = max(moved, abs(self.x[i] - pt.xprev[i])) end
        end
        copy_into(pt.xprev, self.x); copy_into(ss, self.s0)
        if iters <= 8 then pt.g = pt.g / 4 elseif iters <= 20 then pt.g = pt.g / 1.5 end
        if pt.g < 1e-16 or (pt.g < 1e-9 and moved < 1e-9) then done = true; break end
      else
        copy_into(self.x, pt.xprev); copy_into(self.s0, ss)
        pt.g = pt.g * 8
        if pt.g > 1e8 then break end
      end
    end
    self.ptran = nil
    if done and self:newton(self.opts.itl1) then return true, "pseudo-transient" end
  end
  -- source stepping
  for i = 1, self.n do self.x[i] = 0 end
  copy_into(self.s0, self.zeros())
  local f, step = 0, 0.1
  self.srcfact = 0
  ok = self:newton(self.opts.itl1, "junction")
  while ok and f < 1 do
    local nf = min(1, f + step)
    local xs, ss = {}, {}
    copy_into(xs, self.x); copy_into(ss, self.s0)
    self.srcfact = nf
    if self:newton(self.opts.itl1) then
      f = nf
      step = min(step * 1.5, 0.5)
    else
      copy_into(self.x, xs); copy_into(self.s0, ss)
      step = step / 4
      if step < 1e-7 then ok = false end
    end
  end
  self.srcfact = 1
  if ok then return true, "source stepping" end
  local why = self.singular and (" (singular matrix at " .. self.singular .. ")") or ""
  error("DC operating point did not converge" .. why, 0)
end

-- KCL residual of a candidate DC solution, evaluated with no limiting:
-- the largest current (A) that fails to balance at any node.
function Ckt:residual(x)
  local saved = self.x
  self.x = { [0] = 0 }
  for i = 1, self.n do self.x[i] = x[i] or 0 end
  x = self.x
  self.nolimit, self.init = true, "float"
  local n = self.n
  -- internal (parasitic-resistance) nodes are not in other simulators'
  -- output: solve for them with the external nodes held fixed
  local inner = {}
  for i = 1, n do if self.internalnode[i] then inner[#inner + 1] = i; if x[i] == nil then self.x[i] = 0 end end end
  if #inner > 0 then
    for _ = 1, 200 do
      self:load()
      local m = #inner
      local J, r = {}, {}
      local big = 0
      for a, i in ipairs(inner) do
        local ri = -self.b[i]
        local o = (i - 1) * n
        for j = 1, n do ri = ri + self.G[o + j] * self.x[j] end
        r[a] = -ri
        big = max(big, abs(ri))
        for c, j in ipairs(inner) do J[(a - 1) * m + c] = self.G[o + j] end
      end
      if big < 1e-18 then break end
      local dx = num.solve(J, r, m)
      if not dx then break end
      for a, i in ipairs(inner) do
        local d = dx[a]
        if d > 0.1 then d = 0.1 elseif d < -0.1 then d = -0.1 end
        self.x[i] = self.x[i] + d
      end
    end
    x = self.x
  end
  self:load()
  self.nolimit = false
  local worst, at = 0, nil
  for i = 1, n do
    if self.kinds[i] == "v" then
      local r = -self.b[i]
      local o = (i - 1) * n
      for j = 1, n do r = r + self.G[o + j] * x[j] end
      if math.abs(r) > worst then worst, at = math.abs(r), self.names[i] end
    end
  end
  self.x = saved
  return worst, at
end

------------------------------------------------------------------ results
-- Collect solution vectors by output name: v(node) and i(element).
function Ckt:vectors()
  local list = {}
  for i = 1, self.n do
    if not self.internalnode[i] then
      if self.kinds[i] == "v" then list[#list + 1] = { name = "v(" .. self.names[i] .. ")", idx = i }
      else
        local el = self.names[i]:gsub("#branch$", "")
        list[#list + 1] = { name = "i(" .. el .. ")", idx = i }
      end
    end
  end
  return list
end

local function new_result(ckt, kind, scale)
  local r = { kind = kind, scale = scale, names = {}, data = {}, idx = {} }
  for _, v in ipairs(ckt:vectors()) do
    r.names[#r.names + 1] = v.name
    r.data[v.name] = {}
    r.idx[v.name] = v.idx
  end
  return r
end

local function record(r, ckt, xr, xi)
  for _, name in ipairs(r.names) do
    local i = r.idx[name]
    local d = r.data[name]
    if xi then d[#d + 1] = { xr[i], xi[i] } else d[#d + 1] = xr[i] end
  end
end

------------------------------------------------------------------ analyses
local A = {}

function A.op(ckt)
  ckt.mode = "dc"
  local _, how = ckt:op()
  local r = new_result(ckt, "op")
  record(r, ckt, ckt.x)
  r.how = how
  return r
end

function A.dc(ckt, an)
  ckt.mode = "dc"
  local sw = an.sweeps
  local function src_of(name)
    local d = ckt.byname[name]
    if not d or not d.src then error(".dc: " .. name .. " is not an independent source", 0) end
    return d.src
  end
  local s1 = src_of(sw[1].src)
  local s2 = sw[2] and src_of(sw[2].src)
  local function values(s)
    local v, out = s.start, {}
    local n = math.floor((s.stop - s.start) / s.step + 1e-9)
    for k = 0, n do out[#out + 1] = s.start + k * s.step end
    if #out == 0 then out[1] = v end
    return out
  end
  local r = new_result(ckt, "dc", { name = sw[1].src, values = {} })
  r.outer = s2 and { name = sw[2].src, values = {} } or nil
  ckt.sweep = {}
  local first = true
  local outer = s2 and values(sw[2]) or { false }
  local prev
  for _, ov in ipairs(outer) do
    if s2 then ckt.sweep[s2] = ov end
    prev = nil
    for _, v in ipairs(values(sw[1])) do
      ckt.sweep[s1] = v
      local ok = false
      if not first then
        local xs, ss = {}, {}
        copy_into(xs, ckt.x); copy_into(ss, ckt.s0)
        ok = ckt:newton(ckt.opts.itl1 // 2)
        if not ok and prev then
          -- continuation: walk from the last converged value in smaller steps
          copy_into(ckt.x, xs); copy_into(ckt.s0, ss)
          local from, to = prev, v
          local frac, done = 0, 0
          local step = 0.5
          while step > 1 / 4096 do
            local f = math.min(1, frac + step)
            ckt.sweep[s1] = from + (to - from) * f
            copy_into(xs, ckt.x); copy_into(ss, ckt.s0)
            if ckt:newton(ckt.opts.itl1 // 2) then
              frac = f
              if frac >= 1 then ok = true; break end
              step = step * 2
            else
              copy_into(ckt.x, xs); copy_into(ckt.s0, ss)
              step = step / 2
            end
          end
          ckt.sweep[s1] = v
        end
      end
      if not ok then
        local okop, msg = pcall(ckt.op, ckt, not first)
        if not okop then error(("%s at %s = %g"):format(msg, sw[1].src, v), 0) end
      end
      first = false
      prev = v
      r.scale.values[#r.scale.values + 1] = v
      if s2 then r.outer.values[#r.outer.values + 1] = ov end
      record(r, ckt, ckt.x)
    end
  end
  ckt.sweep = nil
  return r
end

-- Build the small-signal linearisation at the current operating point.
function Ckt:smallsignal()
  local m = self.mode
  self.mode = "smsig"
  self:load()
  self.mode = m
end

function A.ac(ckt, an)
  ckt.mode = "dc"
  ckt:op()
  ckt:smallsignal()
  local freqs = {}
  local v = an.variation
  if v == "dec" or v == "oct" then
    local base = v == "dec" and 10 or 2
    local ratio = base ^ (1 / an.points)
    local f = an.fstart
    local k = 0
    while f <= an.fstop * (1 + 1e-9) do
      freqs[#freqs + 1] = f
      k = k + 1
      f = an.fstart * ratio ^ k
    end
  elseif v == "lin" then
    local n = an.points
    for k = 0, n - 1 do
      freqs[#freqs + 1] = n == 1 and an.fstart or an.fstart + (an.fstop - an.fstart) * k / (n - 1)
    end
  else
    error(".ac: variation must be dec, oct or lin", 0)
  end
  local r = new_result(ckt, "ac", { name = "frequency", values = freqs })
  local n = ckt.n
  for _, f in ipairs(freqs) do
    local w = 2 * math.pi * f
    local Gr, Gi, br, bi = {}, {}, {}, {}
    for i = 1, n * n do Gr[i], Gi[i] = 0, 0 end
    for i = 1, n do br[i], bi[i] = 0, 0 end
    ckt.Gr, ckt.Gi, ckt.br_, ckt.bi_ = Gr, Gi, br, bi
    for _, d in ipairs(ckt.devices) do d:acload(ckt, w) end
    local xr, xi = num.csolve(Gr, Gi, br, bi, n)
    if not xr then error(".ac: singular matrix at f=" .. f, 0) end
    record(r, ckt, xr, xi)
  end
  return r
end

function A.tran(ckt, an)
  local o = ckt.opts
  local tstop, tstep = an.tstop, an.tstep
  ckt.tstep, ckt.tstop = tstep, tstop
  local tmax = an.tmax or min(tstep, (tstop - an.tstart) / 50)
  if o.tmax then tmax = min(tmax, o.tmax) end
  local delmin = 1e-11 * tmax
  ckt.uic = an.uic
  -- initial conditions
  ckt.time = 0
  if an.uic then
    ckt.mode = "tran"
    for i = 1, ckt.n do ckt.x[i] = 0 end
    for node, v in pairs(ckt.deck.ics) do
      local i = ckt.nodeidx[node]
      if i then ckt.x[i] = v end
    end
  else
    ckt.mode = "dc"
    local forced
    for node, v in pairs(ckt.deck.ics) do
      local i = ckt.nodeidx[node]
      if i then forced = forced or {}; forced[i] = v end
    end
    ckt.forced = forced
    ckt:op()
    ckt.forced = nil
  end
  copy_into(ckt.s1, ckt.s0)
  ckt.mode = "tran"
  ckt.order, ckt.ag0 = 1, 1
  ckt.deltaold = {}
  ckt.init = "tran"
  ckt:load()
  ckt.init = "float"
  copy_into(ckt.s0, ckt.s1)
  copy_into(ckt.s2, ckt.s1)
  copy_into(ckt.s3, ckt.s1)
  -- breakpoints
  local bps = { tstop }
  for _, d in ipairs(ckt.devices) do if d.breaks then d:breaks(ckt, bps) end end
  table.sort(bps)
  local uniq = {}
  for _, t in ipairs(bps) do
    if t > 0 and t <= tstop and (#uniq == 0 or t - uniq[#uniq] > delmin) then uniq[#uniq + 1] = t end
  end
  bps = uniq
  local bpi = 1
  local r = new_result(ckt, "tran", { name = "time", values = { 0 } })
  record(r, ckt, ckt.x)
  local delta = min(tstop / 100, tstep) / 10
  delta = min(delta, tmax)
  for i = 1, 4 do ckt.deltaold[i] = delta end
  local time = 0
  local order = 1
  local xprev = {}
  local steps, rejected, failed = 0, 0, 0
  local afterbp = true
  ckt.iterations = 0
  while time < tstop * (1 - 1e-12) do
    while bpi <= #bps and bps[bpi] <= time + delmin do bpi = bpi + 1 end
    local nextbp = bps[bpi] or tstop
    local hitbp = false
    if time + delta >= nextbp - delmin then
      delta = nextbp - time
      hitbp = true
    elseif time + 1.9 * delta > nextbp then
      -- equalise the last two steps before a breakpoint
      delta = (nextbp - time) / 2
    end
    ckt.order = order
    ckt.ag0 = order == 1 and 1 / delta or 2 / delta
    ckt.deltaold[1] = delta
    ckt.time = time + delta
    copy_into(xprev, ckt.x)
    copy_into(ckt.s0, ckt.s1)
    local ok = ckt:newton(o.itl4)
    if not ok then
      failed = failed + 1
      copy_into(ckt.x, xprev)
      delta = delta / 8
      order = 1
      if delta < delmin then
        error(string.format("timestep too small at t=%g", time), 0)
      end
    else
      local newdelta = min(2 * delta, tmax)
      -- like ngspice, no truncation-error check on the very first timepoint:
      -- the history behind it is synthetic
      if steps == 0 then newdelta = delta end
      for _, d in ipairs(steps == 0 and {} or ckt.devices) do
        if d.trunc then
          local h = d:trunc(ckt)
          if h < newdelta then newdelta = h end
        end
      end
      if newdelta > 0.9 * delta or afterbp or delta <= delmin * 2 then
        -- accept
        time = time + delta
        steps = steps + 1
        ckt.s3, ckt.s2, ckt.s1, ckt.s0 = ckt.s2, ckt.s1, ckt.s0, ckt.s3
        copy_into(ckt.s0, ckt.s1)
        for i = 4, 2, -1 do ckt.deltaold[i] = ckt.deltaold[i - 1] end
        r.scale.values[#r.scale.values + 1] = time
        record(r, ckt, ckt.x)
        afterbp = false
        if hitbp then
          order = 1
          afterbp = true
          local gap = (bps[bpi + 1] or tstop) - time
          if gap <= 0 then gap = tstop end
          delta = min(newdelta, 0.1 * min(delta, gap))
          delta = max(delta, delmin * 10)
        else
          order = min(o.maxord, 2)
          delta = max(newdelta, delmin * 2)
        end
      else
        rejected = rejected + 1
        copy_into(ckt.x, xprev)
        delta = newdelta
      end
    end
  end
  r.stats = { steps = steps, rejected = rejected, failed = failed, iterations = ckt.iterations }
  return r
end

local M = {}
M.build = build
M.analyses = A

-- Run every analysis in a deck; returns the list of results.
function M.run(deck)
  local results = {}
  if #deck.analyses == 0 then deck.analyses[1] = { kind = "op" } end
  for _, an in ipairs(deck.analyses) do
    local ckt = build(deck)
    local fn = A[an.kind]
    local res = fn(ckt, an)
    res.analysis = an
    res.ckt = ckt
    results[#results + 1] = res
  end
  return results
end

return M
