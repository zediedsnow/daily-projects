-- spark.parser: reads a SPICE netlist into a flat description.
-- Handles continuation lines, comments, engineering numbers, .model,
-- .subckt/.ends (flattened with hierarchical names), sources with
-- DC/AC/SIN/PULSE/PWL/EXP specs and the usual dot-commands.
local num = require("spark.num")
local P = {}

local function err(lineno, msg)
  error(string.format("netlist line %d: %s", lineno or 0, msg), 0)
end

-- Split a logical line into tokens. Parentheses, commas and '=' separate.
local function tokenize(line)
  local t = {}
  line = line:gsub("[(),]", " "):gsub("%s*=%s*", " = ")
  for w in line:gmatch("%S+") do t[#t + 1] = w end
  return t
end

-- Collect key=value pairs out of a token list (from index i).
local function kv(tokens, i, lineno)
  local out, pos = {}, {}
  while i <= #tokens do
    if tokens[i + 1] == "=" then
      local v = num.parse(tokens[i + 2] or "")
      if not v then err(lineno, "bad value for " .. tokens[i]) end
      out[tokens[i]] = v
      i = i + 3
    else
      pos[#pos + 1] = tokens[i]
      i = i + 1
    end
  end
  return out, pos
end

local function number(tok, lineno, what)
  local v = num.parse(tok or "")
  if not v then err(lineno, "expected a number for " .. what .. ", got '" .. tostring(tok) .. "'") end
  return v
end

-- Independent source specification: [dc] v [ac mag [phase]] [tran fn].
local function source_spec(tokens, i, lineno)
  local s = { dc = 0, acmag = 0, acphase = 0 }
  local fns = { sin = true, pulse = true, pwl = true, exp = true }
  while i <= #tokens do
    local w = tokens[i]
    if w == "dc" then
      s.dc = number(tokens[i + 1], lineno, "dc"); s.dcgiven = true; i = i + 2
    elseif w == "ac" then
      s.acmag = 1; i = i + 1
      local m = tokens[i] and num.parse(tokens[i])
      if m then s.acmag = m; i = i + 1
        local ph = tokens[i] and num.parse(tokens[i])
        if ph then s.acphase = ph; i = i + 1 end
      end
    elseif fns[w] then
      local args = {}
      i = i + 1
      while i <= #tokens and num.parse(tokens[i]) do
        args[#args + 1] = num.parse(tokens[i]); i = i + 1
      end
      s.fn, s.args = w, args
    else
      local v = num.parse(w)
      if not v then err(lineno, "unexpected token in source: " .. w) end
      s.dc = v; s.dcgiven = true; i = i + 1
    end
  end
  return s
end

-- Read logical lines: join '+' continuations, strip comments.
local function logical_lines(text)
  local raw = {}
  local n = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    line = line:gsub("\r", "")
    raw[#raw + 1] = { text = line, no = n }
  end
  local out = {}
  for idx, l in ipairs(raw) do
    local s = l.text
    if idx == 1 then
      out[#out + 1] = { text = s, no = l.no, title = true }
    else
      s = s:gsub("%s;.*$", ""):gsub("^;.*$", ""):gsub("%s%$%s.*$", "")
      local first = s:match("^%s*(%S)")
      if first == "*" or first == nil then
        -- comment / blank
      elseif first == "+" then
        if #out == 0 then err(l.no, "continuation with nothing to continue") end
        out[#out].text = out[#out].text .. " " .. s:gsub("^%s*%+", "")
      else
        out[#out + 1] = { text = s, no = l.no }
      end
    end
  end
  return out
end

function P.parse(text)
  local lines = logical_lines(text)
  local deck = {
    title = lines[1] and lines[1].text or "",
    elements = {}, models = {}, subckts = {}, analyses = {}, prints = {},
    options = {}, ics = {}, nodesets = {},
  }
  local scope = deck -- where elements go (top level or a subckt body)
  local stack = {}
  for i = 2, #lines do
    local L = lines[i]
    local line = L.text:lower()
    local tokens = tokenize(line)
    local head = tokens[1]
    local c = head:sub(1, 1)
    if c == "." then
      if head == ".end" then break
      elseif head == ".model" then
        local name, kind = tokens[2], tokens[3]
        if not kind then err(L.no, ".model needs a name and type") end
        local params = kv(tokens, 4, L.no)
        local level = params.level
        deck.models[name] = { name = name, kind = kind, params = params, level = level }
      elseif head == ".subckt" then
        local sub = { name = tokens[2], ports = {}, elements = {}, params = {} }
        for j = 3, #tokens do
          if tokens[j] == "params:" then break end
          sub.ports[#sub.ports + 1] = tokens[j]
        end
        stack[#stack + 1] = scope
        deck.subckts[sub.name] = sub
        scope = sub
      elseif head == ".ends" then
        if #stack == 0 then err(L.no, ".ends without .subckt") end
        scope = table.remove(stack)
      elseif head == ".op" then
        deck.analyses[#deck.analyses + 1] = { kind = "op" }
      elseif head == ".dc" then
        local a = { kind = "dc", sweeps = {} }
        local j = 2
        while tokens[j] do
          a.sweeps[#a.sweeps + 1] = { src = tokens[j],
            start = number(tokens[j + 1], L.no, "start"),
            stop = number(tokens[j + 2], L.no, "stop"),
            step = number(tokens[j + 3], L.no, "step") }
          j = j + 4
        end
        deck.analyses[#deck.analyses + 1] = a
      elseif head == ".ac" then
        deck.analyses[#deck.analyses + 1] = { kind = "ac", variation = tokens[2],
          points = number(tokens[3], L.no, "points"),
          fstart = number(tokens[4], L.no, "fstart"),
          fstop = number(tokens[5], L.no, "fstop") }
      elseif head == ".tran" then
        local a = { kind = "tran" }
        local nums = {}
        for j = 2, #tokens do
          if tokens[j] == "uic" then a.uic = true
          else nums[#nums + 1] = number(tokens[j], L.no, ".tran argument") end
        end
        a.tstep, a.tstop, a.tstart, a.tmax = nums[1], nums[2], nums[3] or 0, nums[4]
        if not a.tstop then err(L.no, ".tran needs tstep and tstop") end
        deck.analyses[#deck.analyses + 1] = a
      elseif head == ".print" or head == ".plot" then
        -- keep original spelling of the outputs, parsed later
        local kind = tokens[2]
        local outs = {}
        local rest = line:gsub("^%s*%S+%s+%S+", "")
        for o in rest:gmatch("%a+%b()") do outs[#outs + 1] = o end
        deck.prints[#deck.prints + 1] = { kind = kind, outputs = outs }
      elseif head == ".options" or head == ".option" or head == ".opt" then
        local o = kv(tokens, 2, L.no)
        for k, v in pairs(o) do deck.options[k] = v end
      elseif head == ".ic" or head == ".nodeset" then
        local target = head == ".ic" and deck.ics or deck.nodesets
        for node, val in line:gmatch("v%(%s*([^%s%)]+)%s*%)%s*=%s*(%S+)") do
          target[node] = number(val, L.no, head)
        end
      elseif head == ".temp" or head == ".control" or head == ".endc" or head == ".save" then
        -- accepted and ignored
      else
        err(L.no, "unsupported command " .. head)
      end
    else
      local e = { name = head, kind = c, line = L.no, tokens = tokens }
      if c == "r" or c == "c" or c == "l" then
        e.nodes = { tokens[2], tokens[3] }
        local params, pos = kv(tokens, 4, L.no)
        e.value = number(pos[1], L.no, head .. " value")
        e.params = params
      elseif c == "k" then
        e.l1, e.l2 = tokens[2], tokens[3]
        e.value = number(tokens[4], L.no, "coupling")
      elseif c == "v" or c == "i" then
        e.nodes = { tokens[2], tokens[3] }
        e.src = source_spec(tokens, 4, L.no)
      elseif c == "e" or c == "g" then
        e.nodes = { tokens[2], tokens[3], tokens[4], tokens[5] }
        e.value = number(tokens[6], L.no, head .. " gain")
      elseif c == "f" or c == "h" then
        e.nodes = { tokens[2], tokens[3] }
        e.ctrl = tokens[4]
        e.value = number(tokens[5], L.no, head .. " gain")
      elseif c == "d" then
        e.nodes = { tokens[2], tokens[3] }
        e.model = tokens[4]
        local params, pos = kv(tokens, 5, L.no)
        e.area = pos[1] and number(pos[1], L.no, "area") or params.area or 1
        e.off = false
      elseif c == "q" then
        -- Q c b e [s] model [area]; resolved once models are known
        e.raw = tokens
      elseif c == "m" then
        e.nodes = { tokens[2], tokens[3], tokens[4], tokens[5] }
        e.model = tokens[6]
        e.params = kv(tokens, 7, L.no)
      elseif c == "x" then
        local pos = {}
        for j = 2, #tokens do pos[#pos + 1] = tokens[j] end
        e.sub = table.remove(pos)
        e.nodes = pos
      else
        err(L.no, "unknown element type '" .. head .. "'")
      end
      scope.elements[#scope.elements + 1] = e
    end
  end
  if #stack > 0 then err(nil, "missing .ends") end
  P.flatten(deck)
  return deck
end

-- Expand subcircuit instances. Internal nodes and element names get the
-- hierarchical prefix "x1." just like ngspice's "x1.n"; ports map to the
-- caller's nodes.
local function copy(t)
  local o = {}
  for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end
  return o
end

function P.flatten(deck)
  local out = {}
  local function expand(elems, map, prefix, depth)
    if depth > 50 then error("subcircuit recursion too deep", 0) end
    local function node(n)
      if n == "0" or n == "gnd" then return "0" end
      if map[n] then return map[n] end
      return prefix .. n
    end
    for _, e0 in ipairs(elems) do
      if e0.kind == "x" then
        local sub = deck.subckts[e0.sub]
        if not sub then error("unknown subcircuit '" .. e0.sub .. "' (line " .. e0.line .. ")", 0) end
        if #sub.ports ~= #e0.nodes then
          error(string.format("%s: subcircuit %s has %d ports, %d given", e0.name, sub.name, #sub.ports, #e0.nodes), 0)
        end
        local m = {}
        for i, p in ipairs(sub.ports) do m[p] = node(e0.nodes[i]) end
        expand(sub.elements, m, prefix .. e0.name .. ".", depth + 1)
      else
        local e = copy(e0)
        e.name = prefix .. e0.name
        if e.nodes then for i, n in ipairs(e.nodes) do e.nodes[i] = node(n) end end
        if e.raw then
          for i = 2, #e.raw do e.raw[i] = e.raw[i] end
          e.rawprefix, e.rawmap = prefix, map
          e.nodefn = node
        end
        if e.ctrl then e.ctrl = prefix .. e.ctrl end
        if e.l1 then e.l1, e.l2 = prefix .. e.l1, prefix .. e.l2 end
        out[#out + 1] = e
      end
    end
  end
  expand(deck.elements, {}, "", 0)
  -- resolve BJTs now that models are known
  for _, e in ipairs(out) do
    if e.kind == "q" then
      local t = e.raw
      local node = e.nodefn or function(n) return n end
      local nodes, j = {}, 2
      while j <= #t and not deck.models[t[j]] do nodes[#nodes + 1] = t[j]; j = j + 1 end
      if j > #t then error(e.name .. ": no model found", 0) end
      if #nodes < 3 or #nodes > 4 then error(e.name .. ": needs 3 or 4 nodes", 0) end
      e.nodes = { node(nodes[1]), node(nodes[2]), node(nodes[3]) }
      e.model = t[j]
      local params, pos = kv(t, j + 1, e.line)
      e.area = pos[1] and num.parse(pos[1]) or params.area or 1
      e.raw, e.nodefn, e.rawmap = nil, nil, nil
    end
  end
  deck.elements = out
end

return P
