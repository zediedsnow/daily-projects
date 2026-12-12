-- spark.output: evaluate .print expressions and format result tables.
local num = require("spark.num")
local O = {}

-- Parse "v(a)", "v(a,b)", "vdb(out)", "i(v1)", "ip(l1)" ... into an evaluator.
function O.expr(res, text)
  local fn, args = text:lower():match("^(%a+)%((.-)%)$")
  if not fn then error("bad output expression " .. text, 0) end
  local a, b = args:match("^%s*([^,%s]+)%s*,?%s*([^,%s]*)%s*$")
  local kind, part = fn:sub(1, 1), fn:sub(2)
  local function vec(name)
    local d = res.data[name]
    if not d then error("no such output " .. name, 0) end
    return d
  end
  local va, vb
  if kind == "v" then
    va = vec("v(" .. a .. ")")
    if b ~= "" and b ~= "0" then vb = vec("v(" .. b .. ")") end
  elseif kind == "i" then
    va = vec("i(" .. a .. ")")
  else
    error("bad output expression " .. text, 0)
  end
  local complex = res.kind == "ac"
  if part == "" then part = complex and "m" or "r" end
  return function(k)
    if not complex then
      local v = va[k]
      if vb then v = v - vb[k] end
      return v
    end
    local re, im = va[k][1], va[k][2]
    if vb then re, im = re - vb[k][1], im - vb[k][2] end
    if part == "r" then return re
    elseif part == "i" then return im
    elseif part == "m" then return math.sqrt(re * re + im * im)
    elseif part == "db" then return 20 * math.log(math.sqrt(re * re + im * im), 10)
    elseif part == "p" then return math.atan(im, re) * 180 / math.pi
    end
    error("bad output part " .. part, 0)
  end, text:lower()
end

-- Outputs requested for this analysis kind, or every node voltage.
function O.columns(deck, res)
  local cols = {}
  for _, p in ipairs(deck.prints) do
    if p.kind == res.kind then
      for _, o in ipairs(p.outputs) do
        local f, label = O.expr(res, o)
        cols[#cols + 1] = { f = f, label = label }
      end
    end
  end
  if #cols == 0 then
    for _, name in ipairs(res.names) do
      if res.kind ~= "ac" or name:sub(1, 1) == "v" then
        local f, label = O.expr(res, res.kind == "ac" and name:gsub("^v%(", "vm(") or name)
        cols[#cols + 1] = { f = f, label = label }
      end
    end
  end
  return cols
end

-- Linear interpolation of transient results onto a uniform time grid.
function O.resample(res, step, tstop)
  local t = res.scale.values
  local grid, idx = {}, {}
  local k = 1
  local n = math.floor(tstop / step + 0.5)
  for s = 0, n do
    local tt = math.min(s * step, tstop)
    while k < #t - 1 and t[k + 1] < tt do k = k + 1 end
    local t0, t1 = t[k], t[k + 1] or t[k]
    local w = t1 > t0 and (tt - t0) / (t1 - t0) or 0
    grid[#grid + 1] = tt
    idx[#idx + 1] = { k, math.max(0, math.min(1, w)) }
  end
  return grid, idx
end

function O.table(deck, res, out)
  out = out or io.stdout
  local cols = O.columns(deck, res)
  local an = res.analysis
  local title = ({ op = "Operating point", dc = "DC transfer curve", ac = "AC analysis",
    tran = "Transient analysis" })[res.kind]
  out:write(("%s  --  %s\n"):format(title, deck.title))
  if res.kind == "op" then
    for _, c in ipairs(cols) do
      out:write(("  %-24s %14.7g\n"):format(c.label, c.f(1)))
    end
    return
  end
  local header = { res.scale.name }
  for _, c in ipairs(cols) do header[#header + 1] = c.label end
  local hp = {}
  for i, h in ipairs(header) do hp[i] = ("%14s"):format(h) end
  out:write(table.concat(hp, "  "), "\n")
  local rows = {}
  if res.kind == "tran" then
    local grid, idx = O.resample(res, an.tstep, an.tstop)
    for s, tt in ipairs(grid) do
      local k, w = idx[s][1], idx[s][2]
      local row = { tt }
      for _, c in ipairs(cols) do
        local a, b = c.f(k), c.f(math.min(k + 1, #res.scale.values))
        row[#row + 1] = a + (b - a) * w
      end
      rows[#rows + 1] = row
    end
  else
    for k, v in ipairs(res.scale.values) do
      local row = { v }
      for _, c in ipairs(cols) do row[#row + 1] = c.f(k) end
      rows[#rows + 1] = row
    end
  end
  for _, row in ipairs(rows) do
    local parts = {}
    for i, v in ipairs(row) do parts[i] = ("%14.6g"):format(v) end
    out:write(table.concat(parts, "  "), "\n")
  end
  if res.stats then
    out:write(("  (%d timepoints accepted, %d rejected by LTE, %d Newton failures, %d iterations)\n")
      :format(res.stats.steps, res.stats.rejected, res.stats.failed, res.stats.iterations))
  end
end

-- Dump every vector at full precision (used by the ngspice comparison tests).
function O.raw(res, out)
  out = out or io.stdout
  out:write("# ", res.kind, "\n")
  local names = res.names
  local hdr = { res.scale and res.scale.name or "point" }
  for _, n in ipairs(names) do hdr[#hdr + 1] = n end
  out:write(table.concat(hdr, "\t"), "\n")
  local count = res.scale and #res.scale.values or 1
  for k = 1, count do
    local row = { res.scale and ("%.17g"):format(res.scale.values[k]) or "0" }
    for _, n in ipairs(names) do
      local v = res.data[n][k]
      if type(v) == "table" then row[#row + 1] = ("%.17g,%.17g"):format(v[1], v[2])
      else row[#row + 1] = ("%.17g"):format(v) end
    end
    out:write(table.concat(row, "\t"), "\n")
  end
end

return O
