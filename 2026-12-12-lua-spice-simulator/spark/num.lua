-- spark.num: SPICE number parsing and dense LU solvers (real and complex).
local M = {}

local suffix = {
  t = 1e12, g = 1e9, meg = 1e6, k = 1e3, mil = 25.4e-6,
  m = 1e-3, u = 1e-6, n = 1e-9, p = 1e-12, f = 1e-15, a = 1e-18,
}

-- Parse a SPICE number such as "4.7k", "10uF", "1meg", "2.2e-3", "-.5".
-- Trailing unit letters after the scale suffix are ignored, as in SPICE.
function M.parse(s)
  if type(s) == "number" then return s end
  s = s:lower()
  local mant, rest = s:match("^([+-]?%d*%.?%d*[eE][+-]?%d+)(.*)$")
  if not mant then mant, rest = s:match("^([+-]?%d*%.?%d+)(.*)$") end
  if not mant then mant, rest = s:match("^([+-]?%d+%.)(.*)$") end
  if not mant then return nil end
  local v = tonumber(mant)
  if not v then return nil end
  if rest ~= "" then
    if rest:sub(1, 3) == "meg" then v = v * 1e6
    elseif rest:sub(1, 3) == "mil" then v = v * 25.4e-6
    else
      local f = suffix[rest:sub(1, 1)]
      if f then v = v * f
      elseif not rest:match("^%a") then return nil end
    end
  end
  return v
end

-- Format a value with an engineering suffix, e.g. 0.0047 -> "4.7m".
function M.eng(v, digits)
  digits = digits or 4
  if v == 0 then return "0" end
  local a = math.abs(v)
  local tab = { {1e12,"T"},{1e9,"G"},{1e6,"Meg"},{1e3,"k"},{1,""},{1e-3,"m"},
                {1e-6,"u"},{1e-9,"n"},{1e-12,"p"},{1e-15,"f"} }
  for _, e in ipairs(tab) do
    if a >= e[1] * 0.9999995 then
      local s = string.format("%." .. digits .. "g", v / e[1])
      return s .. e[2]
    end
  end
  return string.format("%." .. digits .. "g", v)
end

-- In-place LU solve of A x = b (A flat row-major n*n, 1-based), partial pivoting.
-- Returns x (a new table) or nil, row when the matrix is singular.
function M.solve(A, b, n)
  local perm = {}
  for i = 1, n do perm[i] = i end
  for k = 1, n do
    -- pivot search in column k
    local p, best = k, math.abs(A[(k - 1) * n + k])
    for i = k + 1, n do
      local v = math.abs(A[(i - 1) * n + k])
      if v > best then p, best = i, v end
    end
    if best == 0 or best ~= best then return nil, perm[k] end
    if p ~= k then
      local ko, po = (k - 1) * n, (p - 1) * n
      for j = 1, n do A[ko + j], A[po + j] = A[po + j], A[ko + j] end
      b[k], b[p] = b[p], b[k]
      perm[k], perm[p] = perm[p], perm[k]
    end
    local ko = (k - 1) * n
    local piv = A[ko + k]
    for i = k + 1, n do
      local io = (i - 1) * n
      local f = A[io + k]
      if f ~= 0 then
        f = f / piv
        A[io + k] = f
        for j = k + 1, n do
          local akj = A[ko + j]
          if akj ~= 0 then A[io + j] = A[io + j] - f * akj end
        end
        b[i] = b[i] - f * b[k]
      end
    end
  end
  local x = {}
  for i = n, 1, -1 do
    local io = (i - 1) * n
    local s = b[i]
    for j = i + 1, n do s = s - A[io + j] * x[j] end
    x[i] = s / A[io + i]
  end
  return x
end

-- LU factorisation in place (row permutation in perm), then substitution.
function M.lu(A, n)
  local perm = {}
  for i = 1, n do perm[i] = i end
  for k = 1, n do
    local p, best = k, math.abs(A[(k - 1) * n + k])
    for i = k + 1, n do
      local v = math.abs(A[(i - 1) * n + k])
      if v > best then p, best = i, v end
    end
    if best == 0 or best ~= best then return nil, perm[k] end
    if p ~= k then
      local ko, po = (k - 1) * n, (p - 1) * n
      for j = 1, n do A[ko + j], A[po + j] = A[po + j], A[ko + j] end
      perm[k], perm[p] = perm[p], perm[k]
    end
    local ko = (k - 1) * n
    local piv = A[ko + k]
    for i = k + 1, n do
      local io = (i - 1) * n
      local f = A[io + k]
      if f ~= 0 then
        f = f / piv
        A[io + k] = f
        for j = k + 1, n do
          local akj = A[ko + j]
          if akj ~= 0 then A[io + j] = A[io + j] - f * akj end
        end
      end
    end
  end
  return perm
end

function M.lusolve(LU, perm, b, n)
  local y = {}
  for i = 1, n do
    local io = (i - 1) * n
    local s = b[perm[i]]
    for j = 1, i - 1 do s = s - LU[io + j] * y[j] end
    y[i] = s
  end
  local x = {}
  for i = n, 1, -1 do
    local io = (i - 1) * n
    local s = y[i]
    for j = i + 1, n do s = s - LU[io + j] * x[j] end
    x[i] = s / LU[io + i]
  end
  return x
end

-- Solve with one or two steps of iterative refinement against the original
-- matrix: SPICE matrices mix conductances of 1e-12 and 1e12 siemens, and the
-- refinement recovers the digits plain elimination loses there.
function M.solve_refined(A, b, n, steps)
  local LU = {}
  for i = 1, n * n do LU[i] = A[i] end
  local perm, bad = M.lu(LU, n)
  if not perm then return nil, bad end
  local x = M.lusolve(LU, perm, b, n)
  local last
  for _ = 1, steps or 2 do
    local r = {}
    local big = 0
    for i = 1, n do
      local io = (i - 1) * n
      local s = b[i]
      for j = 1, n do
        local a = A[io + j]
        if a ~= 0 then s = s - a * x[j] end
      end
      r[i] = s
      if s ~= 0 then big = 1 end
    end
    if big == 0 then last = nil; break end
    local d = M.lusolve(LU, perm, r, n)
    for i = 1, n do x[i] = x[i] + d[i] end
    last = d
  end
  -- the size of the final correction estimates the rounding noise in x
  return x, nil, last
end

-- Complex version: A = Ar + j Ai, b = br + j bi. Returns xr, xi.
function M.csolve(Ar, Ai, br, bi, n)
  for k = 1, n do
    local p, best = k, -1
    for i = k, n do
      local o = (i - 1) * n + k
      local v = Ar[o] * Ar[o] + Ai[o] * Ai[o]
      if v > best then p, best = i, v end
    end
    if best == 0 or best ~= best then return nil end
    if p ~= k then
      local ko, po = (k - 1) * n, (p - 1) * n
      for j = 1, n do
        Ar[ko + j], Ar[po + j] = Ar[po + j], Ar[ko + j]
        Ai[ko + j], Ai[po + j] = Ai[po + j], Ai[ko + j]
      end
      br[k], br[p] = br[p], br[k]
      bi[k], bi[p] = bi[p], bi[k]
    end
    local ko = (k - 1) * n
    local pr, pi = Ar[ko + k], Ai[ko + k]
    local d = pr * pr + pi * pi
    for i = k + 1, n do
      local io = (i - 1) * n
      local ar, ai = Ar[io + k], Ai[io + k]
      if ar ~= 0 or ai ~= 0 then
        local fr = (ar * pr + ai * pi) / d
        local fi = (ai * pr - ar * pi) / d
        Ar[io + k], Ai[io + k] = fr, fi
        for j = k + 1, n do
          local cr, ci = Ar[ko + j], Ai[ko + j]
          if cr ~= 0 or ci ~= 0 then
            Ar[io + j] = Ar[io + j] - (fr * cr - fi * ci)
            Ai[io + j] = Ai[io + j] - (fr * ci + fi * cr)
          end
        end
        local kr, ki = br[k], bi[k]
        br[i] = br[i] - (fr * kr - fi * ki)
        bi[i] = bi[i] - (fr * ki + fi * kr)
      end
    end
  end
  local xr, xi = {}, {}
  for i = n, 1, -1 do
    local io = (i - 1) * n
    local sr, si = br[i], bi[i]
    for j = i + 1, n do
      local ar, ai = Ar[io + j], Ai[io + j]
      sr = sr - (ar * xr[j] - ai * xi[j])
      si = si - (ar * xi[j] + ai * xr[j])
    end
    local pr, pi = Ar[io + i], Ai[io + i]
    local d = pr * pr + pi * pi
    xr[i] = (sr * pr + si * pi) / d
    xi[i] = (si * pr - sr * pi) / d
  end
  return xr, xi
end

return M
