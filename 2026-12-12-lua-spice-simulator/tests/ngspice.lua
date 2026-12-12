-- Helpers for differential testing against ngspice: run a deck through
-- `ngspice -b`, read its ASCII rawfiles, and compare with spark's results.
local N = {}

local tmpdir = os.getenv("SPARK_TMP") or "/tmp"
local counter = 0

-- Parse an ASCII rawfile that may hold several plots.
function N.read_raw(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("a")
  f:close()
  local plots = {}
  for block in (text .. "Title:"):gmatch("(Title:.-)%f[%w]Title:") do
    local p = { vars = {}, values = {} }
    p.name = block:match("Plotname: ([^\n]*)")
    p.complex = block:match("Flags: (%a+)") == "complex"
    local nvars = tonumber(block:match("No%. Variables: (%d+)"))
    local vars = block:match("Variables:\n(.-)Values:")
    for name in vars:gmatch("\t%d+\t(%S+)") do p.vars[#p.vars + 1] = name end
    local vals = block:match("Values:\n(.*)$")
    local nums = {}
    if p.complex then
      for re, im in vals:gmatch("([-+%d%.eE]+),([-+%d%.eE]+)") do nums[#nums + 1] = { tonumber(re), tonumber(im) } end
    else
      for line in vals:gmatch("[^\n]+") do
        local v = line:match("([-+%d%.eE]+)%s*$")
        if v then nums[#nums + 1] = tonumber(v) end
      end
    end
    for i, name in ipairs(p.vars) do p.values[name] = {} end
    local k = 0
    for idx = 1, #nums do
      local var = p.vars[(idx - 1) % nvars + 1]
      local vlist = p.values[var]
      vlist[#vlist + 1] = nums[idx]
      k = k + 1
    end
    plots[#plots + 1] = p
  end
  return plots
end

-- Run ngspice on deck text (without .end) with the given control commands.
-- Each command's plot is written to its own rawfile. Returns list of plots.
function N.run(body, commands, options)
  counter = counter + 1
  local base = os.tmpname()
  local deck = { body }
  if options then deck[#deck + 1] = ".options " .. options end
  deck[#deck + 1] = ".control"
  deck[#deck + 1] = "set filetype=ascii"
  local raws = {}
  for i, c in ipairs(commands) do
    deck[#deck + 1] = c
    raws[i] = base .. "_" .. i .. ".raw"
    deck[#deck + 1] = "write " .. raws[i]
  end
  deck[#deck + 1] = ".endc"
  deck[#deck + 1] = ".end"
  local f = assert(io.open(base .. ".cir", "w"))
  f:write(table.concat(deck, "\n"), "\n")
  f:close()
  local p = io.popen("timeout 20 ngspice -b " .. base .. ".cir 2>&1")
  local log = p:read("a")
  p:close()
  local out = {}
  for i, r in ipairs(raws) do
    local plots = N.read_raw(r)
    out[i] = plots and plots[1] or false
    os.remove(r)
  end
  os.remove(base .. ".cir")
  os.remove(base)
  return out, log
end

-- Run "op" and "show all"; returns device -> parameter -> number.
function N.show(body, options)
  counter = counter + 1
  local base = os.tmpname()
  local f = assert(io.open(base .. ".cir", "w"))
  f:write(body, "\n", options and (".options " .. options .. "\n") or "", ".control\nop\nshow all\n.endc\n.end\n")
  f:close()
  local p = io.popen("timeout 20 ngspice -b " .. base .. ".cir 2>&1")
  local text = p:read("a")
  p:close()
  os.remove(base .. ".cir")
  os.remove(base)
  local out, cols = {}, nil
  for line in text:gmatch("[^\n]+") do
    local words = {}
    for w in line:gmatch("%S+") do words[#words + 1] = w end
    if words[1] == "device" then
      cols = {}
      for i = 2, #words do cols[#cols + 1] = words[i]; out[words[i]] = out[words[i]] or {} end
    elseif cols and #words == #cols + 1 then
      for i, d in ipairs(cols) do out[d][words[1]] = tonumber(words[i + 1]) end
    end
  end
  return out
end

-- Map ngspice vector names onto spark's: v(x1.n) stays, i(name) stays.
function N.compare(sp, ng, vtol, itol, rel)
  local worst, where = 0, nil
  local count = 0
  for _, name in ipairs(sp.names) do
    local a = sp.data[name]
    local b = ng.values[name]
    if b then
      for k = 1, math.min(#a, #b) do
        local x, y = a[k], b[k]
        local tol = name:sub(1, 1) == "i" and itol or vtol
        local d, m
        if type(x) == "table" then
          d = math.sqrt((x[1] - y[1]) ^ 2 + (x[2] - y[2]) ^ 2)
          m = math.max(math.sqrt(x[1] ^ 2 + x[2] ^ 2), math.sqrt(y[1] ^ 2 + y[2] ^ 2))
        else
          d, m = math.abs(x - y), math.max(math.abs(x), math.abs(y))
        end
        local err = d / (tol + rel * m)
        count = count + 1
        if err > worst then worst, where = err, { name = name, k = k, a = x, b = y } end
      end
      if #a ~= #b then return math.huge, { name = name, msg = ("length %d vs %d"):format(#a, #b) }, count end
    end
  end
  return worst, where, count
end

return N
