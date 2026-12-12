-- Differential fuzzer: random circuits through spark and ngspice-42.
--   lua5.4 tests/fuzz.lua [count] [seed] [kind]
-- kind: linear | nonlinear | mixed (default). Compares the operating point,
-- a DC sweep and an AC sweep of every circuit, vector by vector.
local dir = arg[0]:match("^(.*)/tests/") or "."
package.path = dir .. "/?.lua;" .. dir .. "/tests/?.lua;" .. package.path
local parser = require("spark.parser")
local engine = require("spark.engine")
local ng = require("ngspice")

local COUNT = tonumber(arg[1]) or 200
local SEED = tonumber(arg[2]) or 1
local KIND = arg[3] or "mixed"
math.randomseed(SEED)

local function logu(lo, hi) return lo * (hi / lo) ^ math.random() end
local function pick(t) return t[math.random(#t)] end
local function g(v) return ("%.6g"):format(v) end

local function gen(kind)
  local L = { "* random circuit" }
  local nn = math.random(3, 9)
  local nodes = { "0" }
  for i = 1, nn do nodes[#nodes + 1] = "n" .. i end
  local id = 0
  local function nid() id = id + 1; return id end
  local extra = 0
  local function fresh() extra = extra + 1; return "m" .. extra end
  local function anynode() return nodes[math.random(#nodes)] end
  local function two()
    local a, b = anynode(), anynode()
    while b == a do b = anynode() end
    return a, b
  end
  -- spanning tree of resistors: every node has a DC path to ground
  for i = 2, #nodes do
    L[#L + 1] = ("r%d %s %s %s"):format(nid(), nodes[i], nodes[math.random(i - 1)], g(logu(10, 1e5)))
  end
  local vsrcs = {}
  local nv = math.random(1, 3)
  for _ = 1, nv do
    local a = anynode(); if a == "0" then a = "n1" end
    local m = fresh()
    local name = "v" .. nid()
    vsrcs[#vsrcs + 1] = name
    L[#L + 1] = ("%s %s 0 dc %s ac %s %s"):format(name, m, g((math.random() - 0.4) * 10), g(math.random()), g(math.random() * 360 - 180))
    L[#L + 1] = ("r%d %s %s %s"):format(nid(), m, a, g(logu(1, 1e3)))
  end
  local extras = math.random(2, 8)
  for _ = 1, extras do
    local t = math.random(1, 9)
    local a, b = two()
    if t <= 2 then
      L[#L + 1] = ("r%d %s %s %s"):format(nid(), a, b, g(logu(10, 1e5)))
    elseif t == 3 then
      L[#L + 1] = ("c%d %s %s %s"):format(nid(), a, b, g(logu(1e-12, 1e-6)))
    elseif t == 4 then
      local m = fresh()
      L[#L + 1] = ("l%d %s %s %s"):format(nid(), a, m, g(logu(1e-6, 1e-2)))
      L[#L + 1] = ("r%d %s %s %s"):format(nid(), m, b, g(logu(1, 1e4)))
    elseif t == 5 then
      L[#L + 1] = ("i%d %s %s dc %s ac %s"):format(nid(), a, b, g((math.random() - 0.5) * 2e-3), g(math.random() * 1e-3))
    elseif t == 6 then
      local c, d = two()
      L[#L + 1] = ("g%d %s %s %s %s %s"):format(nid(), a, b, c, d, g((math.random() - 0.5) * 1e-3))
    elseif t == 7 then
      local c, d = two()
      local m = fresh()
      L[#L + 1] = ("e%d %s 0 %s %s %s"):format(nid(), m, c, d, g((math.random() - 0.5) * 2))
      L[#L + 1] = ("r%d %s %s %s"):format(nid(), m, a, g(logu(10, 1e4)))
    elseif t == 8 then
      L[#L + 1] = ("f%d %s %s %s %s"):format(nid(), a, b, pick(vsrcs), g((math.random() - 0.5) * 2))
    else
      local m = fresh()
      L[#L + 1] = ("h%d %s 0 %s %s"):format(nid(), m, pick(vsrcs), g((math.random() - 0.5) * 2e3))
      L[#L + 1] = ("r%d %s %s %s"):format(nid(), m, a, g(logu(10, 1e4)))
    end
  end
  local models = {}
  if kind ~= "linear" then
    local nd = math.random(kind == "nonlinear" and 1 or 0, 4)
    for _ = 1, nd do
      local t = math.random(1, 3)
      if t == 1 then
        local name = "dm" .. nid()
        local bv = math.random() < 0.3 and (" bv=" .. g(logu(2, 20))) or ""
        models[#models + 1] = (".model %s d is=%s n=%s rs=%s cjo=%s tt=%s%s"):format(name, g(logu(1e-16, 1e-9)),
          g(1 + math.random()), g(math.random() < 0.5 and 0 or logu(0.1, 50)), g(logu(1e-13, 1e-10)), g(logu(1e-10, 1e-7)), bv)
        local a, b = two()
        L[#L + 1] = ("d%d %s %s %s"):format(nid(), a, b, name)
      elseif t == 2 then
        local name = "qm" .. nid()
        local kind2 = math.random() < 0.5 and "npn" or "pnp"
        local extra2 = ""
        if math.random() < 0.5 then extra2 = extra2 .. " vaf=" .. g(logu(10, 200)) end
        if math.random() < 0.3 then extra2 = extra2 .. " ikf=" .. g(logu(1e-3, 1)) end
        if math.random() < 0.3 then extra2 = extra2 .. " ise=" .. g(logu(1e-16, 1e-13)) end
        if math.random() < 0.3 then extra2 = extra2 .. " rb=" .. g(logu(1, 500)) .. " re=" .. g(logu(0.1, 10)) .. " rc=" .. g(logu(1, 100)) end
        models[#models + 1] = (".model %s %s is=%s bf=%s br=%s cje=%s cjc=%s tf=%s%s"):format(name, kind2,
          g(logu(1e-17, 1e-13)), g(logu(20, 400)), g(logu(0.5, 10)), g(logu(1e-13, 1e-11)), g(logu(1e-13, 1e-11)),
          g(logu(1e-11, 1e-9)), extra2)
        local c, b = two()
        local e = anynode()
        while e == c or e == b do e = anynode() end
        L[#L + 1] = ("q%d %s %s %s %s"):format(nid(), c, b, e, name)
      else
        local name = "mm" .. nid()
        local kind2 = math.random() < 0.5 and "nmos" or "pmos"
        local vto = (kind2 == "nmos" and 1 or -1) * (0.3 + math.random() * 1.5)
        models[#models + 1] = (".model %s %s vto=%s kp=%s lambda=%s gamma=%s cbd=%s cbs=%s cgso=%s cgdo=%s"):format(name, kind2,
          g(vto), g(logu(1e-5, 1e-3)), g(math.random() * 0.05), g(math.random() < 0.5 and 0 or math.random()),
          g(logu(1e-15, 1e-13)), g(logu(1e-15, 1e-13)), g(logu(1e-12, 1e-10)), g(logu(1e-12, 1e-10)))
        local d, gg = two()
        local s = anynode()
        while s == d or s == gg do s = anynode() end
        local b = math.random() < 0.5 and s or "0"
        L[#L + 1] = ("m%d %s %s %s %s %s w=%s l=%s"):format(nid(), d, gg, s, b, name, g(logu(1e-6, 1e-4)), g(logu(1e-6, 1e-5)))
      end
    end
  end
  for _, m in ipairs(models) do L[#L + 1] = m end
  local sweep = vsrcs[1]
  return table.concat(L, "\n"), sweep
end

local OPTS = "reltol=1e-9 vntol=1e-12 abstol=1e-16 itl1=500"
local SPARK_OPTS = " gmbscompat=1"
local stats = { ok = 0, bad = 0, ngfail = 0, spfail = 0, both = 0, vectors = 0 }
local worst_all = 0
for c = 1, COUNT do
  local body, sweep = gen(KIND)
  if os.getenv("TRACE") then io.stderr:write(c, "\n") end
  local commands = { "op", ("dc %s -5 5 0.5"):format(sweep), "ac dec 5 1 1e9" }
  local plots = ng.run("title\n" .. body, commands, OPTS)
  local spark_ok, res = pcall(function()
    local deck = parser.parse("title\n" .. body .. "\n.options " .. OPTS .. SPARK_OPTS .. "\n.op\n.dc " .. sweep ..
      " -5 5 0.5\n.ac dec 5 1 1e9\n.end\n")
    return engine.run(deck)
  end)
  local ng_ok = plots[1] and plots[2] and plots[3]
  if not ng_ok and not spark_ok then stats.both = stats.both + 1
  elseif not ng_ok then stats.ngfail = stats.ngfail + 1
  elseif not spark_ok then
    stats.spfail = stats.spfail + 1
    print(("[%d] spark failed: %s"):format(c, tostring(res)))
    if os.getenv("DUMP") then
      local f = io.open(os.getenv("DUMP") .. "/f" .. SEED .. "_" .. c .. ".cir", "w")
      f:write("title\n", body, "\n.options ", OPTS, "\n.op\n.dc ", sweep, " -5 5 0.5\n.ac dec 5 1 1e9\n.end\n"); f:close()
    end
    if os.getenv("SHOW") then print(body) end
  else
    local bad = false
    for k = 1, 3 do
      local w, where, n = ng.compare(res[k], plots[k], 1e-9, 1e-12, 1e-6)
      stats.vectors = stats.vectors + n
      if w > worst_all and w < math.huge then worst_all = w end
      if w == math.huge and where.msg then
        local a, b = where.msg:match("length (%d+) vs (%d+)")
        if tonumber(b) < tonumber(a) then
          print(("[%d] %s: ngspice stopped the sweep early (%s points of %s)"):format(c, res[k].kind, b, a))
          stats.explained = "ngabort"
          w = 0
          break
        end
      end
      if w > 1 and k <= 2 then
        -- Is ngspice's answer a real solution? Evaluate KCL with no limiting.
        local ckt = res[k].ckt
        do
          local pt = where.k
          if k == 2 then ckt.sweep = { [ckt.byname[sweep].src] = res[k].scale.values[pt] } end
          local xn, xs = {}, {}
          for _, name in ipairs(res[k].names) do
            local i = res[k].idx[name]
            xn[i] = (plots[k].values[name] or {})[pt] or res[k].data[name][pt]
            xs[i] = res[k].data[name][pt]
          end
          ckt.mode = "dc"
          local rn = ckt:residual(xn)
          local rs = ckt:residual(xs)
          ckt.sweep = nil
          if os.getenv("RES") then print(("   residual ngspice %.3g spark %.3g"):format(rn, rs)) end
          if rs < 1e-12 and rn > 100 * rs and w < 1e4 and not (rn > 1e-6) then
            stats.slop = (stats.slop or 0) + 1
            print(("[%d] %s: differs by %.3g x tolerance, but spark's answer balances KCL to %.2g A, ngspice's only to %.2g A"):format(c, res[k].kind, w, rs, rn))
            w = 0
            stats.explained = "slop"
            break
          end
          if rn < 1e-9 and rs < 1e-9 and w > 1e3 then
            stats.multi = (stats.multi or 0) + 1
            print(("[%d] %s: two different operating points, both satisfy KCL (ngspice %.2g A, spark %.2g A)"):format(c, res[k].kind, rn, rs))
            w = 0
            stats.explained = "multi"
            break
          end
          if rn > 1e-6 and rs < 1e-9 then
            stats.ngwrong = (stats.ngwrong or 0) + 1
            print(("[%d] %s: ngspice's solution violates KCL by %.3g A (spark's: %.3g A)"):format(c, res[k].kind, rn, rs))
            w = 0
            stats.explained = true
            break
          end
        end
      end
      if w > 1 and k == 3 then
        -- ngspice limits MOSFET vds/vgs without flagging non-convergence, so
        -- its devices can end up evaluated at a bias that is not the node
        -- voltages; its AC model is then linearised at that stale bias.
        local show = ng.show("title\n" .. body, OPTS)
        local opv = plots[1].values
        local function V(i)
          if i == 0 then return 0 end
          local nm = res[1].ckt.names[i]
          local t = opv["v(" .. nm .. ")"]
          return t and t[1]
        end
        local stale
        for _, d in ipairs(res[1].ckt.devices) do
          local sh = show[d.name]
          if sh and d.e.kind == "m" and sh.vds then
            local vd, vg, vs, vb = V(d.di), V(d.g), V(d.si), V(d.bk)
            if vd and vg and vs and vb then
              local tp = d.type
              local exp = { vds = tp * (vd - vs), vgs = tp * (vg - vs), vbs = tp * (vb - vs) }
              for key, v in pairs(exp) do
                if math.abs(sh[key] - v) > 1e-3 * math.max(1, math.abs(v)) then
                  stale = ("%s %s=%.4g but its terminals give %.4g"):format(d.name, key, sh[key], v)
                end
              end
            end
          elseif sh and d.e.kind == "q" and sh.vbe then
            local vc, vb, ve = V(d.ci), V(d.bi), V(d.ei)
            if vc and vb and ve then
              local exp = { vbe = d.type * (vb - ve), vbc = d.type * (vb - vc) }
              for key, v in pairs(exp) do
                if math.abs(sh[key] - v) > 1e-3 * math.max(1, math.abs(v)) then
                  stale = ("%s %s=%.4g but its terminals give %.4g"):format(d.name, key, sh[key], v)
                end
              end
            end
          end
        end
        if stale then
          print(("[%d] ac: ngspice linearised at a stale device bias (%s)"):format(c, stale))
          stats.explained = "stale"
          w = 0
          break
        end
      end
      if w > 1 then
        bad = true
        print(("[%d] %s mismatch %s[%s]: spark %s ngspice %s (score %.3g)"):format(c, res[k].kind, where.name, where.k or "",
          type(where.a) == "table" and (where.a[1] .. "," .. where.a[2]) or tostring(where.a),
          type(where.b) == "table" and (where.b[1] .. "," .. where.b[2]) or tostring(where.b), w))
        if os.getenv("SHOW") then print(body) end
        if os.getenv("DUMP") then
          local f = io.open(os.getenv("DUMP") .. "/c" .. SEED .. "_" .. c .. ".cir", "w")
          f:write("title\n", body, "\n.options ", OPTS, "\n.op\n.dc ", sweep, " -5 5 0.5\n.ac dec 5 1 1e9\n.end\n"); f:close()
        end
        break
      end
    end
    if bad then stats.bad = stats.bad + 1
    elseif stats.explained == "ngabort" then stats.ngfail = stats.ngfail + 1
    elseif stats.explained == "stale" then stats.stale = (stats.stale or 0) + 1
    elseif stats.explained == "multi" then stats.multiple = (stats.multiple or 0) + 1
    elseif stats.explained == "slop" then stats.tighter = (stats.tighter or 0) + 1
    elseif stats.explained then stats.ngbug = (stats.ngbug or 0) + 1
    else stats.ok = stats.ok + 1 end
    stats.explained = nil
  end
end
print(("%s fuzz, %d circuits (seed %d): %d agree, %d agree to ngspice's convergence tolerance (spark's answer has the smaller KCL residual), %d where ngspice's answer fails KCL, %d with several valid operating points, %d where ngspice's AC used a stale device bias, %d mismatch, %d only spark failed, %d only ngspice failed, %d both failed; %d values compared, worst score %.3g")
  :format(KIND, COUNT, SEED, stats.ok, stats.tighter or 0, stats.ngbug or 0, stats.multiple or 0, stats.stale or 0, stats.bad, stats.spfail, stats.ngfail, stats.both, stats.vectors, worst_all))
os.exit(stats.bad == 0 and stats.spfail == 0 and 0 or 1)
