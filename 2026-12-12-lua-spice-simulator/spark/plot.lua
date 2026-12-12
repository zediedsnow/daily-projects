-- spark.plot: dependency-free SVG line charts of analysis results.
local num = require("spark.num")
local Pl = {}

local PALETTE = { "#2f6fdf", "#e0612f", "#1a9a6b", "#b23fb8", "#c99a12", "#4d4d4d" }

local function esc(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end

local function label(t, step)
  -- plain numbers for everyday ranges, engineering suffixes otherwise
  if t == 0 then return "0" end
  local a = math.abs(t)
  if a >= 1e-2 and a < 1e5 and step >= 1e-3 then return (("%.6g"):format(t)) end
  return num.eng(t, 3)
end

local function nice_ticks(lo, hi, n)
  if hi <= lo then hi = lo + 1; lo = lo - 1 end
  local span = hi - lo
  local raw = span / n
  local mag = 10 ^ math.floor(math.log(raw, 10))
  local step = mag
  for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do
    if m * mag >= raw then step = m * mag; break end
  end
  local t0 = math.ceil(lo / step - 1e-9) * step
  local ticks = {}
  local t = t0
  while t <= hi + step * 1e-9 do
    ticks[#ticks + 1] = math.abs(t) < step * 1e-9 and 0 or t
    t = t + step
  end
  return ticks, step
end
Pl.label = label

-- panels: list of { title, xlabel, ylabel, xlog, series = { {label, xs, ys} } }
function Pl.svg(panels, opts)
  opts = opts or {}
  local W = opts.width or 900
  local PH = opts.panel_height or 300
  local H = PH * #panels + 50
  local out = {}
  local function w(s) out[#out + 1] = s end
  w(('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" font-family="Helvetica, Arial, sans-serif">')
    :format(W, H, W, H))
  w(('<rect width="%d" height="%d" fill="#fbfaf7"/>'):format(W, H))
  if opts.title then
    w(('<text x="24" y="32" font-size="19" font-weight="600" fill="#1d1d1d">%s</text>'):format(esc(opts.title)))
  end
  for pi, p in ipairs(panels) do
    local top = 50 + (pi - 1) * PH
    local L, R, T, B = 78, W - 24, top + 34, top + PH - 44
    local xmin, xmax, ymin, ymax = math.huge, -math.huge, math.huge, -math.huge
    for _, s in ipairs(p.series) do
      for k = 1, #s.xs do
        local x = p.xlog and math.log(s.xs[k], 10) or s.xs[k]
        local y = s.ys[k]
        if y == y and math.abs(y) < 1e300 then
          xmin, xmax = math.min(xmin, x), math.max(xmax, x)
          ymin, ymax = math.min(ymin, y), math.max(ymax, y)
        end
      end
    end
    local pad = (ymax - ymin) * 0.06
    if pad == 0 then pad = math.max(math.abs(ymax) * 0.1, 1e-12) end
    ymin, ymax = ymin - pad, ymax + pad
    local function X(x) return L + (x - xmin) / (xmax - xmin) * (R - L) end
    local function Y(y) return B - (y - ymin) / (ymax - ymin) * (B - T) end
    w(('<text x="%d" y="%d" font-size="14" font-weight="600" fill="#333">%s</text>'):format(L, top + 22, esc(p.title or "")))
    w(('<rect x="%d" y="%d" width="%d" height="%d" fill="#ffffff" stroke="#d8d4cc"/>'):format(L, T, R - L, B - T))
    -- y grid
    local yt, ystep = nice_ticks(ymin, ymax, 6)
    for _, t in ipairs(yt) do
      local y = Y(t)
      w(('<line x1="%d" y1="%.1f" x2="%d" y2="%.1f" stroke="#eeebe5"/>'):format(L, y, R, y))
      w(('<text x="%d" y="%.1f" font-size="11" fill="#666" text-anchor="end">%s</text>'):format(L - 6, y + 4, label(t, ystep)))
    end
    -- x grid
    if p.xlog then
      for d = math.floor(xmin), math.ceil(xmax) do
        if d >= xmin - 1e-9 and d <= xmax + 1e-9 then
          local x = X(d)
          w(('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#e4e0d8"/>'):format(x, T, x, B))
          w(('<text x="%.1f" y="%d" font-size="11" fill="#666" text-anchor="middle">%s</text>'):format(x, B + 16, num.eng(10 ^ d, 3)))
        end
        for m = 2, 9 do
          local lx = d + math.log(m, 10)
          if lx > xmin and lx < xmax then
            local x = X(lx)
            w(('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#f3f1ec"/>'):format(x, T, x, B))
          end
        end
      end
    else
      local xt, xstep = nice_ticks(xmin, xmax, 8)
      for _, t in ipairs(xt) do
        local x = X(t)
        if x >= L - 0.5 and x <= R + 0.5 then
          w(('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#eeebe5"/>'):format(x, T, x, B))
          w(('<text x="%.1f" y="%d" font-size="11" fill="#666" text-anchor="middle">%s</text>'):format(x, B + 16, label(t, xstep)))
        end
      end
    end
    w(('<text x="%d" y="%d" font-size="12" fill="#444" text-anchor="middle">%s</text>'):format((L + R) // 2, B + 34, esc(p.xlabel or "")))
    w(('<text x="18" y="%d" font-size="12" fill="#444" text-anchor="middle" transform="rotate(-90 18 %d)">%s</text>')
      :format((T + B) // 2, (T + B) // 2, esc(p.ylabel or "")))
    -- series
    for si, s in ipairs(p.series) do
      local col = s.color or PALETTE[(si - 1) % #PALETTE + 1]
      local pts = {}
      for k = 1, #s.xs do
        local x = p.xlog and math.log(s.xs[k], 10) or s.xs[k]
        local y = s.ys[k]
        if y == y and math.abs(y) < 1e300 then pts[#pts + 1] = ("%.2f,%.2f"):format(X(x), Y(y)) end
      end
      w(('<polyline fill="none" stroke="%s" stroke-width="%s" stroke-linejoin="round" %s points="%s"/>')
        :format(col, s.width or 1.8, s.dash and ('stroke-dasharray="' .. s.dash .. '"') or "", table.concat(pts, " ")))
      -- legend
      local lx = R - 10 - (#p.series - si + 1) * 150
      w(('<line x1="%d" y1="%d" x2="%d" y2="%d" stroke="%s" stroke-width="3" %s/>'):format(lx, top + 18, lx + 18, top + 18, col,
        s.dash and ('stroke-dasharray="' .. s.dash .. '"') or ""))
      w(('<text x="%d" y="%d" font-size="12" fill="#333">%s</text>'):format(lx + 24, top + 22, esc(s.label)))
    end
  end
  w("</svg>")
  return table.concat(out, "\n")
end

return Pl
