-- ch93_draw.lua: the six 7-segment digits, two colons and the decimal point on the
-- screen device's canvas. No X-Plane calls: draw() hands each shape to a callback
-- (custom_device_CH93.lua turns it into XPLMPolygon).
--
-- Copyright (c) 2026 Laminar Research. Released under the X-Plane Add-on License 1.0 (see LICENSE).
--
-- The canvas is the 44.7 x 11.8 mm display window (CH93_screen.obj, UV 0..1) at
-- 10 px per mm. Digit size and pitch measured on the real -2 (from video,
-- 84 px digit height): 9.14 mm high (IM 4.1, 0.360"), about 5.3 mm wide, 7.3 mm pitch,
-- the colons' two dots in the gap at about 1/3 and 2/3 of the height.

local D = {}

D.W, D.H = 447, 118            -- canvas, px
D.DIGIT_W, D.DIGIT_H = 50.6, 91
D.PITCH = 71.5
D.STROKE = 12.2                -- segment thickness
D.SLANT_DEG = 6.0              -- italic: every point is sheared to the right by this
D.TAN = math.tan(math.rad(D.SLANT_DEG))
D.DOT = 12.3                   -- colon dot and decimal point, diameter
D.X0 = (D.W - (5 * D.PITCH + D.DIGIT_W)) / 2
D.Y0 = (D.H - D.DIGIT_H) / 2

-- white LED; unlit segments faintly visible (about 4 %)
D.ON = { 1.0, 0.98, 0.94 }
D.OFF = { 0.030, 0.029, 0.027 }

-- Shape numbers measured on photos of a real -2 (
-- proportions are fractions of the digit height, the photo digit being 89 px high):
--   thickness 0.13, digit width 0.556, pitch 0.78, dot 0.135 (round); italic 6.0 deg
--   (vertical bars lean 6.0-6.3 deg, horizontal ones 0.0 +-1: a shear, not a rotation).
-- Segment shape (drawn to match the real unit): a six-sided
-- "gold bar". Long edge on the outside of the digit, a shorter parallel edge inside, and
-- each end is TWO edges: a short one from the outer corner out to a tip (about a quarter
-- of the thickness in), then a long 45 deg one back to the inner corner. Neighbouring
-- segments meet tip to tip across the digit's diagonals and their long end edges run
-- parallel with a thin even gap (the real unit's segments "interlock" at 90 deg).
-- All six outer segments are this one bar (rotated / mirrored); g is the same bar with
-- its tips at mid-thickness (a plain hexagon).
D.TIP_D = 0.27                 -- tip depth from the outer edge, in thicknesses
D.TIP_P = 1.0                  -- how far the tip sticks out past the outer corner, in tip depths (1 = 45 deg)
D.GAP = 1.4                    -- distance between neighbouring segments, px
D.G_TIP = 0.30                 -- g's tips this far in from the digit's left/right edge, in thicknesses
D.DOT_SIDES = 12               -- round dot as a 12-gon

-- segments a b c d e f g
D.GLYPHS = {
    ["0"] = "abcdef", ["1"] = "bc", ["2"] = "abdeg", ["3"] = "abcdg", ["4"] = "bcfg",
    ["5"] = "acdfg", ["6"] = "acdefg", ["7"] = "abc", ["8"] = "abcdefg", ["9"] = "abcdfg",
    [" "] = "", ["-"] = "g", ["H"] = "bcefg", ["r"] = "eg", ["U"] = "bcdef", ["P"] = "abefg",
    ["d"] = "bcdeg", ["n"] = "ceg", ["c"] = "deg", ["C"] = "adef", ["F"] = "aefg",
    ["E"] = "adefg", ["S"] = "acdfg", ["o"] = "cdeg",
}

-- Shapes in canvas pixels, y up (X-Plane's panel coordinates), each a flat list
-- { x1, y1, x2, y2, ... } of a convex polygon, counter-clockwise.
-- Built in the digit's own frame first (x right, y DOWN, 0,0 = top-left of the upright
-- digit), then sheared about the digit's mid height and moved to the canvas.
local function place(pts, x0, y0)
    local ymid = D.DIGIT_H / 2
    local out = {}
    for i = 1, #pts, 2 do
        local x, y = pts[i], pts[i + 1]
        out[i] = x0 + x + (ymid - y) * D.TAN
        out[i + 1] = D.H - (y0 + y)
    end
    -- make sure it is counter-clockwise (shoelace > 0)
    local area = 0
    local n = #out / 2
    for i = 1, n do
        local j = i % n + 1
        area = area + out[2 * i - 1] * out[2 * j] - out[2 * j - 1] * out[2 * i]
    end
    if area < 0 then
        local rev = {}
        for i = n, 1, -1 do
            rev[#rev + 1] = out[2 * i - 1]
            rev[#rev + 1] = out[2 * i]
        end
        out = rev
    end
    return out
end

-- The bar in its own frame: u along the bar (u0 .. u1 = the long outer edge), v across it
-- (0 = outer edge, t = inner edge). Counter-clockwise when v points down on the page.
local function bar(u0, u1, d, p)
    local t = D.STROKE
    local inner = t - d                       -- the long 45 deg edge runs this far in u
    return {
        { u0, 0 }, { u0 - p, d }, { u0 - p + inner, t },
        { u1 + p - inner, t }, { u1 + p, d }, { u1, 0 },
    }
end

local function flat(list, map)
    local out = {}
    for _, q in ipairs(list) do
        local x, y = map(q[1], q[2])
        out[#out + 1] = x
        out[#out + 1] = y
    end
    return out
end

local function digit_segments(x0, y0)
    local W, H, t = D.DIGIT_W, D.DIGIT_H, D.STROKE
    local ymid = H / 2
    local d = D.TIP_D * t
    local p = D.TIP_P * d
    local xa = p + d + D.GAP / math.sqrt(2)           -- where the outer edge starts, from the digit's corner
    local xg = D.G_TIP * t
    -- outer edge of b/c/e/f ends this far from the middle (so b, c and g's tip keep GAP)
    local yb = ymid + xg - d - p - D.GAP * math.sqrt(2)
    local hbar = bar(xa, W - xa, d, p)
    local vbar = bar(xa, yb, d, p)
    local function P(list, map) return place(flat(list, map), x0, y0) end
    local g = {
        xg, ymid, xg + t / 2, ymid - t / 2, W - xg - t / 2, ymid - t / 2,
        W - xg, ymid, W - xg - t / 2, ymid + t / 2, xg + t / 2, ymid + t / 2,
    }
    return {
        a = P(hbar, function(u, v) return u, v end),
        d = P(hbar, function(u, v) return u, H - v end),
        f = P(vbar, function(u, v) return v, u end),
        b = P(vbar, function(u, v) return W - v, u end),
        e = P(vbar, function(u, v) return v, H - u end),
        c = P(vbar, function(u, v) return W - v, H - u end),
        g = place(g, x0, y0),
    }
end

local SEG_ORDER = { "a", "b", "c", "d", "e", "f", "g" }

-- round dot (12-gon) centred at digit-frame (cx, cy) relative to the digit row origin
local function dot(cx, cy)
    local r, pts = D.DOT / 2, {}
    for k = 0, D.DOT_SIDES - 1 do
        local a = (k + 0.5) * 2 * math.pi / D.DOT_SIDES
        pts[#pts + 1] = cx + r * math.cos(a)
        pts[#pts + 1] = cy + r * math.sin(a)
    end
    return place(pts, 0, D.Y0)
end

D.SHAPES = { digits = {}, dp = {}, colon = {} }
for i = 1, 6 do
    local x0 = D.X0 + (i - 1) * D.PITCH
    D.SHAPES.digits[i] = digit_segments(x0, D.Y0)
    -- decimal point: in the gap after the digit, sitting on the baseline
    local gap_c = x0 + D.DIGIT_W + (D.PITCH - D.DIGIT_W) / 2
    D.SHAPES.dp[i] = dot(gap_c, D.DIGIT_H - D.DOT / 2)
end
-- colon: the two dots centred in the gap, at 0.5 -+ 0.236 of the digit height
for n, after in ipairs({ 2, 4 }) do
    local gap_c = D.X0 + (after - 1) * D.PITCH + D.DIGIT_W + (D.PITCH - D.DIGIT_W) / 2
    D.SHAPES.colon[n] = {
        dot(gap_c, D.DIGIT_H * 0.264),
        dot(gap_c, D.DIGIT_H * 0.736),
    }
end

-- Only the 5th digit's decimal point is drawn: the one FLIGHT and VOLTS use. Whether
-- the real display has the others is not known (no photo of the display test) [assumed].
D.DP_SHOWN = { false, false, false, false, true, false }

-----------------------------------------------------------------------------
-- Glow: a lit segment lights its unlit neighbours a little, and a lit colon dot lights
-- the bars next to it (on the real unit the unlit bars beside the colon, and
-- the unlit bars touching a lit one, are visibly brighter than the ones far from anything).
-- Measured on a daylight photo (11:45:15; these shapes registered onto the photo and
-- each unlit segment read): an unlit bar with nothing lit near
-- it sits at about 0.01 of a lit bar's brightness, a bar touching a lit one about +0.10, a
-- bar next to a lit colon dot about +0.17 and yellower. Falloff is by the distance between
-- the two polygons, so the coupling is a table computed once here.
-----------------------------------------------------------------------------
D.GLOW_GAIN = 0.75             -- one knob for all glow strengths, set by eye in X-Plane
D.GLOW_SEG = 0.16 * D.GLOW_GAIN              -- from a lit segment, at distance 0
D.GLOW_SEG_REACH = 3.0         -- px, e-folding distance
D.GLOW_DOT = 0.35 * D.GLOW_GAIN              -- from a lit colon dot / decimal point
D.GLOW_DOT_REACH = 6.0
D.GLOW_MAX = 0.24 * D.GLOW_GAIN              -- soft ceiling for the glow on one unlit shape
D.GLOW_FLAT_BELOW = 0.004      -- spread of glow along a bar below this: draw the bar in one piece
D.GLOW_SEG_TINT = { 1.0, 0.98, 0.92 }
D.GLOW_DOT_TINT = { 1.0, 0.97, 0.55 }   -- the colon's light is warmer (photos of the real unit)

-- every shape that is drawn, in draw order: { pts, kind = "seg" | "dot", digit, seg | which }
local SHAPES_LIST = {}
for i = 1, 6 do
    for _, sname in ipairs(SEG_ORDER) do
        SHAPES_LIST[#SHAPES_LIST + 1] = { pts = D.SHAPES.digits[i][sname], kind = "seg", digit = i, seg = sname }
    end
    if D.DP_SHOWN[i] then
        SHAPES_LIST[#SHAPES_LIST + 1] = { pts = D.SHAPES.dp[i], kind = "dot", dp = i }
    end
end
for n = 1, 2 do
    for j = 1, 2 do
        SHAPES_LIST[#SHAPES_LIST + 1] = { pts = D.SHAPES.colon[n][j], kind = "dot", colon = n }
    end
end

local function seg_dist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy + 1e-12)
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + t * dx - px, ay + t * dy - py
    return math.sqrt(qx * qx + qy * qy)
end

-- smallest distance between two convex polygons (vertex-to-edge both ways; they never overlap)
local function poly_dist(P, Q)
    local best = 1e9
    for pass = 1, 2 do
        local A, B = P, Q
        if pass == 2 then A, B = Q, P end
        local nb = #B / 2
        for i = 1, #A, 2 do
            for j = 1, nb do
                local k = j % nb + 1
                local d = seg_dist(A[i], A[i + 1], B[2 * j - 1], B[2 * j], B[2 * k - 1], B[2 * k])
                if d < best then best = d end
            end
        end
    end
    return best
end

-- Gradient along a bar: an unlit bar is cut into GLOW_SLICES thin slices across its long
-- direction and each slice gets its own glow, so the end that touches a lit bar is brighter
-- than the far end. XPLMPolygon fills one flat colour, hence the slices.
D.GLOW_SLICES = 16
D.GLOW_FAR_KEEP = 0.55         -- the far end of a bar keeps this share of the glow at its bright end
D.GLOW_SMOOTH = 3              -- [1 2 1]/4 smoothing passes along the slices

-- keep the part of a convex polygon (flat x,y list) on one side of the line x*ux + y*uy = c
local function clip_half(pts, ux, uy, c, keep_ge)
    local out, n = {}, #pts / 2
    local sg = keep_ge and 1 or -1
    for i = 1, n do
        local j = i % n + 1
        local px, py, qx, qy = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
        local dp = (px * ux + py * uy - c) * sg
        local dq = (qx * ux + qy * uy - c) * sg
        if dp >= 0 then out[#out + 1] = px; out[#out + 1] = py end
        if (dp >= 0) ~= (dq >= 0) then
            local t = dp / (dp - dq)
            out[#out + 1] = px + t * (qx - px); out[#out + 1] = py + t * (qy - py)
        end
    end
    return out
end

-- a convex polygon's longest vertex-to-vertex direction (unit ux, uy) and its extent along it
local function poly_axis(pts)
    local nv, best, ux, uy = #pts / 2, -1, 1, 0
    for i = 1, nv do
        for j = i + 1, nv do
            local dx, dy = pts[2 * j - 1] - pts[2 * i - 1], pts[2 * j] - pts[2 * i]
            local l = dx * dx + dy * dy
            if l > best then best, ux, uy = l, dx, dy end
        end
    end
    local len = math.sqrt(best)
    ux, uy = ux / len, uy / len
    local tmin, tmax = 1e9, -1e9
    for i = 1, nv do
        local t = pts[2 * i - 1] * ux + pts[2 * i] * uy
        if t < tmin then tmin = t end
        if t > tmax then tmax = t end
    end
    return ux, uy, tmin, tmax
end

-- n slices of a convex polygon, equal width along its longest vertex-to-vertex direction
local function slice_poly(pts, n)
    if n <= 1 then return { pts } end
    local ux, uy, tmin, tmax = poly_axis(pts)
    local out = {}
    for k = 1, n do
        local lo = tmin + (tmax - tmin) * (k - 1) / n
        local hi = tmin + (tmax - tmin) * k / n
        local poly = clip_half(pts, ux, uy, lo, true)
        if k < n then poly = clip_half(poly, ux, uy, hi, false) end
        out[#out + 1] = poly
    end
    return out
end

local function bbox_gap(P, Q)
    local function bb(A)
        local x0, y0, x1, y1 = 1e9, 1e9, -1e9, -1e9
        for i = 1, #A, 2 do
            if A[i] < x0 then x0 = A[i] end
            if A[i] > x1 then x1 = A[i] end
            if A[i + 1] < y0 then y0 = A[i + 1] end
            if A[i + 1] > y1 then y1 = A[i + 1] end
        end
        return x0, y0, x1, y1
    end
    local ax0, ay0, ax1, ay1 = bb(P)
    local bx0, by0, bx1, by1 = bb(Q)
    local dx = math.max(bx0 - ax1, ax0 - bx1, 0)
    local dy = math.max(by0 - ay1, ay0 - by1, 0)
    return math.sqrt(dx * dx + dy * dy)
end

-- SLICES[i] = polygons of shape i (dots stay whole)
-- COUPLING[i][k] = list of { j, weight, is_dot } for slice k of shape i (unlit) from source j (lit)
local SLICES, COUPLING, WHOLE = {}, {}, {}
local FAR = math.max(D.GLOW_SEG_REACH * 11, D.GLOW_DOT_REACH * 4.5)
for i, ti in ipairs(SHAPES_LIST) do
    SLICES[i] = slice_poly(ti.pts, ti.kind == "seg" and D.GLOW_SLICES or 1)
    COUPLING[i] = {}
    local wl = {}
    for j, tj in ipairs(SHAPES_LIST) do
        if i ~= j and bbox_gap(ti.pts, tj.pts) < FAR then
            local d = poly_dist(ti.pts, tj.pts)
            local w
            if tj.kind == "seg" then w = D.GLOW_SEG * math.exp(-d / D.GLOW_SEG_REACH)
            else w = D.GLOW_DOT * math.exp(-d / D.GLOW_DOT_REACH) end
            if w > 0.004 then wl[#wl + 1] = { j, w, tj.kind == "dot" } end
        end
    end
    WHOLE[i] = wl
    for k, sp in ipairs(SLICES[i]) do
        local list = {}
        for j, tj in ipairs(SHAPES_LIST) do
            if i ~= j and bbox_gap(sp, tj.pts) < FAR then
                local d = poly_dist(sp, tj.pts)
                local w
                if tj.kind == "seg" then
                    w = D.GLOW_SEG * math.exp(-d / D.GLOW_SEG_REACH)
                else
                    w = D.GLOW_DOT * math.exp(-d / D.GLOW_DOT_REACH)
                end
                if w > 0.004 then list[#list + 1] = { j, w, tj.kind == "dot" } end
            end
        end
        COUPLING[i][k] = list
    end
end
D.GLOW_COUPLING = COUPLING            -- for the tests
D.SHAPES_LIST = SHAPES_LIST
D.GLOW_SLICE_POLYS = SLICES

local cache_key, cache_rgb = nil, nil

-- the lit flags of SHAPES_LIST in order, from a ch93_logic view
local function lit_flags(view)
    local flags, n = {}, 0
    for i = 1, 6 do
        local lit = D.GLYPHS[view.d[i]] or ""
        for _, sname in ipairs(SEG_ORDER) do
            n = n + 1
            flags[n] = string.find(lit, sname, 1, true) ~= nil
        end
        if D.DP_SHOWN[i] then n = n + 1; flags[n] = view.dp[i] and true or false end
    end
    for _, c in ipairs({ view.c1, view.c2 }) do
        n = n + 1; flags[n] = c and true or false
        n = n + 1; flags[n] = c and true or false
    end
    return flags
end

-- colours of every unlit shape (lit ones are D.ON); recomputed only when the lit pattern
-- changes. rgb[i] = { flat = {r,g,b} } when the glow is even along the bar, else
-- { slices = { {r,g,b}, ... } } one per slice.
local function glow_colours(flags)
    local key = {}
    for i = 1, #flags do key[i] = flags[i] and "1" or "0" end
    key = table.concat(key)
    if key == cache_key then return cache_rgb end
    local st, dt, off = D.GLOW_SEG_TINT, D.GLOW_DOT_TINT, D.OFF
    local rgb = {}
    for i = 1, #flags do
        if not flags[i] then
            -- the bar's glow level F (nearest distance to each lit neighbour, soft-capped; this is
            -- what the photos were measured against) is the bright end; the shape along the bar
            -- comes from the slices' own distances, smoothed, and never drops below
            -- GLOW_FAR_KEEP of F, so the far end stays brighter than the ambient bar
            local gs, gd = 0, 0
            for _, c in ipairs(WHOLE[i]) do
                if flags[c[1]] then
                    if c[3] then gd = gd + c[2] else gs = gs + c[2] end
                end
            end
            local g = gs + gd
            if g > 0 then
                local scale = D.GLOW_MAX * (1 - math.exp(-g / D.GLOW_MAX)) / g   -- soft cap
                gs, gd = gs * scale, gd * scale
            end
            local n, P, pmax = #COUPLING[i], {}, 1e-9
            for k, list in ipairs(COUPLING[i]) do
                local p = 0
                for _, c in ipairs(list) do
                    if flags[c[1]] then p = p + c[2] end
                end
                P[k] = p
                if p > pmax then pmax = p end
            end
            for k = 1, n do P[k] = P[k] / pmax end
            for _ = 1, D.GLOW_SMOOTH do
                local B = {}
                for k = 1, n do
                    B[k] = 0.25 * P[k > 1 and k - 1 or 1] + 0.5 * P[k] + 0.25 * P[k < n and k + 1 or n]
                end
                P = B
            end
            local pm = 1e-9
            for k = 1, n do if P[k] > pm then pm = P[k] end end
            local cols, lo, hi = {}, 1e9, -1e9
            for k = 1, n do
                local f = D.GLOW_FAR_KEEP + (1 - D.GLOW_FAR_KEEP) * P[k] / pm
                cols[k] = {
                    off[1] + f * (gs * st[1] + gd * dt[1]),
                    off[2] + f * (gs * st[2] + gd * dt[2]),
                    off[3] + f * (gs * st[3] + gd * dt[3]),
                }
                if cols[k][1] < lo then lo = cols[k][1] end
                if cols[k][1] > hi then hi = cols[k][1] end
            end
            if hi - lo < D.GLOW_FLAT_BELOW then
                local m = cols[1]
                if #cols > 1 then
                    m = { 0, 0, 0 }
                    for _, c in ipairs(cols) do
                        m[1] = m[1] + c[1] / #cols; m[2] = m[2] + c[2] / #cols; m[3] = m[3] + c[3] / #cols
                    end
                end
                rgb[i] = { flat = m }
            else
                rgb[i] = { slices = cols }
            end
        end
    end
    cache_key, cache_rgb = key, rgb
    return rgb
end

-- view: ch93_logic view(). emit(points, lit, r, g, b): a lit shape once (r, g, b = nil, it is
-- D.ON); an unlit one with the faint "off" plus the glow its lit neighbours give it, once
-- when the glow is even along it, else once per slice (a gradient along the bar).
function D.draw(view, emit)
    local flags = lit_flags(view)
    local rgb = glow_colours(flags)
    for i, sh in ipairs(SHAPES_LIST) do
        if flags[i] then
            emit(sh.pts, true)
        else
            local c = rgb[i]
            if c.flat then
                emit(sh.pts, false, c.flat[1], c.flat[2], c.flat[3])
            else
                for k, sp in ipairs(SLICES[i]) do
                    local cc = c.slices[k]
                    emit(sp, false, cc[1], cc[2], cc[3])
                end
            end
        end
    end
end

-----------------------------------------------------------------------------
-- Antialiased drawing. XPLMPolygon fills with hard, aliased
-- edges, and the screen
-- texture is shown 1.5-2.5x enlarged in the cockpit, so every slanted edge was a staircase.
-- Here each shape is drawn as
--   core: the outline pulled in by AA_W / 2, opaque;
--   ring: a strip from the core out to the outline pushed out by AA_W / 2, its alpha going
--         1 -> 0 (per-vertex colours, XPLMQuadstripc), i.e. a soft edge centred on the true
--         outline, the same shape as before;
-- and the device draws at SS framebuffer pixels per canvas pixel (XPLMTransformScale), so
-- the soft edge stays thin when the texture is enlarged. An unlit bar with a glow gradient
-- is no longer cut into flat slices: its colour is given at AA_PIECES + 1 knots along the
-- bar (sampled from the same slice colours as D.draw) and the GPU blends between them.
-- Lit shapes can also spill a faint light past their outline (BLOOM_*): drawn first, under
-- everything, from the core outline out (so it runs on under the soft ring, no dark seam).
-- D.draw (hard polygons) stays as the fallback and for the tests / preview.
-----------------------------------------------------------------------------
D.SS = 3                       -- framebuffer pixels per canvas pixel (canvas 447 x 118 -> 1341 x 354)
D.AA_W = 0.6                   -- soft edge width, canvas px (0.06 mm), centred on the outline
D.AA_PIECES = 8                -- colour knots along a bar with a glow gradient, minus one
D.BLOOM_W = 2.0                -- lit shapes: light spilling past the outline, canvas px
D.BLOOM_A = 0.0                -- its alpha at the outline, fading to 0 (0 = no bloom: the grey rim
                               -- it made around the bars looked like a dark outline)
-- Inner shadow (the bars should read as physical diffuser blocks sunk in the lens, not
-- as a screen picture): inside every segment and dot a band INSET_W wide darkens towards the
-- outline, strongest on the edges facing the light (from above, the wall above the recess throws
-- the shadow) and INSET_A_MIN on the others. Black with alpha, so it scales lit and unlit alike.
D.INSET_W = 3.0                -- canvas px (0.3 mm)
D.INSET_A = 0.65               -- darkening at the outline on edges facing the light
D.INSET_A_MIN = 0.25           -- ... on edges facing away
D.INSET_LIGHT = { 0.0, 1.0 }   -- towards the light, canvas x right / y up (straight above, as for the other Laminar instruments)
-- Wide glow (the real unit's light spreads into the smoked lens round the lit
-- bars; the old narrow BLOOM read as a grey rim): soft capsule rings round every lit shape, from
-- inside the bar out to HALO_W past it, alpha HALO_A falling off as (1 - f) ^ HALO_POW.
-- Drawn last, over everything, so the unlit bars next to a lit one catch a little of its light too.
-- The canvas is added onto the lit face texture in the cockpit (black adds nothing), so this reads
-- as light in the lens, not as a grey band.
D.HALO_W = 10                  -- canvas px (1.0 mm) past the bar
D.HALO_A = 0.05                -- alpha at the bar (more washes the window grey)
D.HALO_RINGS = 5
D.HALO_CAP = 8                 -- segments per half circle
D.HALO_POW = 2                 -- falloff exponent

-- outline moved out by dist (in by -dist); convex, counter-clockwise, y up
local function offset_poly(pts, dist)
    local n = #pts / 2
    local nx, ny = {}, {}
    for i = 1, n do
        local j = i % n + 1
        local dx, dy = pts[2 * j - 1] - pts[2 * i - 1], pts[2 * j] - pts[2 * i]
        local l = math.sqrt(dx * dx + dy * dy)
        if l < 1e-12 then l = 1e-12 end
        nx[i], ny[i] = dy / l, -dx / l          -- outward normal of edge i -> i+1
    end
    local out = {}
    for i = 1, n do
        local p = (i - 2) % n + 1               -- edge coming into vertex i
        local d = 1 + nx[p] * nx[i] + ny[p] * ny[i]
        if d < 1e-6 then d = 1e-6 end
        local k = dist / d
        out[2 * i - 1] = pts[2 * i - 1] + k * (nx[p] + nx[i])
        out[2 * i] = pts[2 * i] + k * (ny[p] + ny[i])
    end
    return out
end

-- the outline with a vertex added wherever an edge crosses one of the lines x*ux + y*uy = t
-- (ts ascending); also returns each vertex's t
local function insert_knots(pts, ux, uy, ts)
    local n, out, tv = #pts / 2, {}, {}
    for i = 1, n do
        local j = i % n + 1
        local px, py, qx, qy = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
        local tp, tq = px * ux + py * uy, qx * ux + qy * uy
        out[#out + 1] = px; out[#out + 1] = py; tv[#tv + 1] = tp
        local span = tq - tp
        if math.abs(span) > 1e-9 then
            local a, b, step = 1, #ts, 1
            if span < 0 then a, b, step = #ts, 1, -1 end
            for k = a, b, step do
                local f = (ts[k] - tp) / span
                if f > 1e-6 and f < 1 - 1e-6 then
                    out[#out + 1] = px + f * (qx - px); out[#out + 1] = py + f * (qy - py)
                    tv[#tv + 1] = ts[k]
                end
            end
        end
    end
    return out, tv
end

local function lerp_knots(ts, cs, t)
    if t <= ts[1] then return cs[1] end
    local n = #ts
    if t >= ts[n] then return cs[n] end
    for k = 2, n do
        if t <= ts[k] then
            local f = (t - ts[k - 1]) / (ts[k] - ts[k - 1])
            local a, b = cs[k - 1], cs[k]
            return { a[1] + f * (b[1] - a[1]), a[2] + f * (b[2] - a[2]), a[3] + f * (b[3] - a[3]) }
        end
    end
    return cs[n]
end

-- vertex lists are flat { x, y, r, g, b, a, ... }
local function add_v(list, x, y, c, a)
    local n = #list
    list[n + 1] = x; list[n + 2] = y; list[n + 3] = c[1]; list[n + 4] = c[2]; list[n + 5] = c[3]; list[n + 6] = a
end

-- quad strip between two outlines with the same vertex count, closed; c = one colour
-- { r, g, b } or a list of them, one per vertex
local function ring_strip(inner, outer, c, ain, aout)
    local v, n = {}, #inner / 2
    local per_vertex = type(c[1]) == "table"
    for k = 0, n do
        local i = k % n + 1
        local ci = per_vertex and c[i] or c
        add_v(v, inner[2 * i - 1], inner[2 * i], ci, ain)
        add_v(v, outer[2 * i - 1], outer[2 * i], ci, aout)
    end
    return v
end

-- convex counter-clockwise capsule round the segment a-b (a == b: a circle), radius r
local function capsule(ax, ay, bx, by, r, n)
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-6 then dx, dy = 1, 0 else dx, dy = dx / len, dy / len end
    local nx, ny = -dy, dx
    local pts = {}
    for _, cap in ipairs({ { bx, by, -0.5 }, { ax, ay, 0.5 } }) do
        for k = 0, n do
            local th = math.pi * (cap[3] + k / n)
            local c, s_ = math.cos(th), math.sin(th)
            pts[#pts + 1] = cap[1] + r * (c * dx + s_ * nx)
            pts[#pts + 1] = cap[2] + r * (c * dy + s_ * ny)
        end
    end
    return pts
end

-- halo rings of one shape: { { inner, outer, alpha_in, alpha_out }, ... }
local function halo_rings(sh)
    local P, n = sh.pts, #sh.pts / 2
    local ax, ay, bx, by, r0
    if sh.kind == "seg" then
        local ux, uy, tmin, tmax = poly_axis(P)
        local vx, vy = -uy, ux
        local cs, w = 0, 0
        for i = 1, n do cs = cs + P[2 * i - 1] * vx + P[2 * i] * vy end
        cs = cs / n
        for i = 1, n do w = math.max(w, math.abs(P[2 * i - 1] * vx + P[2 * i] * vy - cs)) end
        local t0, t1 = tmin + w, tmax - w
        if t1 < t0 then t0, t1 = (tmin + tmax) / 2, (tmin + tmax) / 2 end
        ax, ay = t0 * ux + cs * vx, t0 * uy + cs * vy
        bx, by = t1 * ux + cs * vx, t1 * uy + cs * vy
        r0 = w
    else
        local cx, cy = 0, 0
        for i = 1, n do cx = cx + P[2 * i - 1]; cy = cy + P[2 * i] end
        cx, cy = cx / n, cy / n
        r0 = 0
        for i = 1, n do r0 = math.max(r0, math.sqrt((P[2 * i - 1] - cx) ^ 2 + (P[2 * i] - cy) ^ 2)) end
        ax, ay, bx, by = cx, cy, cx, cy
    end
    local rings, K = {}, D.HALO_RINGS
    local prev = capsule(ax, ay, bx, by, 0.5 * r0, D.HALO_CAP)
    local aprev = D.HALO_A
    for k = 1, K do
        local f = k / K
        local cur = capsule(ax, ay, bx, by, r0 + D.HALO_W * f, D.HALO_CAP)
        local a = D.HALO_A * (1 - f) ^ (D.HALO_POW or 2)
        rings[k] = { prev, cur, aprev, a }
        prev, aprev = cur, a
    end
    return rings
end

-- precomputed per shape: the outline, knots along it, inner / outer outlines
local AA = {}
do
    local h = D.AA_W / 2
    for i, sh in ipairs(SHAPES_LIST) do
        local e = { pts = sh.pts }
        e.inner = offset_poly(sh.pts, -h)
        e.outer = offset_poly(sh.pts, h)
        if D.INSET_W > 0 then e.deep = offset_poly(sh.pts, -h - D.INSET_W) end
        if D.BLOOM_W > 0 then e.bloom = offset_poly(sh.pts, h + D.BLOOM_W) end
        if D.HALO_A > 0 and D.HALO_W > 0 then e.halo = halo_rings(sh) end
        if sh.kind == "seg" then
            local ux, uy, tmin, tmax = poly_axis(sh.pts)
            local ts = {}
            for k = 0, D.AA_PIECES do ts[k + 1] = tmin + (tmax - tmin) * k / D.AA_PIECES end
            local kp, kt = insert_knots(sh.pts, ux, uy, ts)
            e.ux, e.uy, e.ts, e.tmin, e.tmax = ux, uy, ts, tmin, tmax
            e.kpts, e.kt = kp, kt
            e.kinner = offset_poly(kp, -h)
            e.kouter = offset_poly(kp, h)
        end
        AA[i] = e
    end
end
D.AA_SHAPES = AA                      -- for the tests

local ON_RGB = D.ON
local BLACK_RGB = { 0, 0, 0 }

-- inner shadow strip, drawn over the core and the soft ring: one quad per edge from the outer
-- outline (alpha by the edge's facing) in to the deep outline (alpha 0), so the soft edge is
-- darkened with the core and no bright line is left between them (outside the outline it only
-- darkens black). Consecutive edges meet in a zero-width quad: each edge keeps its own strength
-- and the corners show a crisp mitre, like a bevel.
local function inset_strip(e)
    if e.deep == nil or (D.INSET_A <= 0 and D.INSET_A_MIN <= 0) then return nil end
    local P, Q, n = e.outer, e.deep, #e.outer / 2
    local lx, ly = D.INSET_LIGHT[1], D.INSET_LIGHT[2]
    local v = {}
    for i = 1, n do
        local j = i % n + 1
        local dx, dy = P[2 * j - 1] - P[2 * i - 1], P[2 * j] - P[2 * i]
        local l = math.sqrt(dx * dx + dy * dy)
        if l < 1e-12 then l = 1e-12 end
        local facing = (dy * lx - dx * ly) / l          -- outward normal . light
        if facing < 0 then facing = 0 end
        local a = D.INSET_A_MIN + (D.INSET_A - D.INSET_A_MIN) * facing
        add_v(v, P[2 * i - 1], P[2 * i], BLACK_RGB, a)
        add_v(v, Q[2 * i - 1], Q[2 * i], BLACK_RGB, 0)
        add_v(v, P[2 * j - 1], P[2 * j], BLACK_RGB, a)
        add_v(v, Q[2 * j - 1], Q[2 * j], BLACK_RGB, 0)
    end
    return v
end

-- one shape, flat colour c: core + soft ring + inner shadow
local function aa_flat(out, e, c)
    local core = {}
    for k = 1, #e.inner, 2 do add_v(core, e.inner[k], e.inner[k + 1], c, 1) end
    out[#out + 1] = { "fan", core }
    out[#out + 1] = { "strip", ring_strip(e.inner, e.outer, c, 1, 0) }
    local sh = inset_strip(e)
    if sh then out[#out + 1] = { "strip", sh } end
end

-- an unlit bar whose colour runs along it: knot colours from the slice colours
local function aa_gradient(out, e, slice_cols)
    local n = #slice_cols
    local L = e.tmax - e.tmin
    local ks = {}
    for k, t in ipairs(e.ts) do
        -- slice m's colour sits at its centre; linear between centres, flat past the end ones
        local x = (t - e.tmin) / L * n + 0.5
        local m = math.floor(x)
        local f = x - m
        if m < 1 then m, f = 1, 0 elseif m >= n then m, f = n, 0 end
        local a, b = slice_cols[m], slice_cols[math.min(m + 1, n)]
        ks[k] = { a[1] + f * (b[1] - a[1]), a[2] + f * (b[2] - a[2]), a[3] + f * (b[3] - a[3]) }
    end
    -- core, one convex piece between each pair of knots
    for k = 1, #e.ts - 1 do
        local piece = clip_half(e.kinner, e.ux, e.uy, e.ts[k], true)
        if k < #e.ts - 1 then piece = clip_half(piece, e.ux, e.uy, e.ts[k + 1], false) end
        if #piece >= 6 then
            local v = {}
            for j = 1, #piece, 2 do
                local t = piece[j] * e.ux + piece[j + 1] * e.uy
                add_v(v, piece[j], piece[j + 1], lerp_knots(e.ts, ks, t), 1)
            end
            out[#out + 1] = { "fan", v }
        end
    end
    -- ring: every outline vertex (knot crossings included) coloured by its own t
    local cv = {}
    for j, t in ipairs(e.kt) do cv[j] = lerp_knots(e.ts, ks, t) end
    out[#out + 1] = { "strip", ring_strip(e.kinner, e.kouter, cv, 1, 0) }
    local sh = inset_strip(e)
    if sh then out[#out + 1] = { "strip", sh } end
end

local aa_key, aa_list = nil, nil

-- view: ch93_logic view(). emit(kind, v): kind "fan" = a convex polygon (XPLMPolygonc), "strip" =
-- a quad strip (XPLMQuadstripc); v = flat { x, y, r, g, b, a, ... } in canvas px, y up. The lists
-- are rebuilt only when the lit pattern changes; the same tables come back until then.
function D.draw_aa(view, emit)
    local flags = lit_flags(view)
    local rgb = glow_colours(flags)
    if cache_key ~= aa_key or aa_list == nil then
        local out = {}
        if D.BLOOM_A > 0 and D.BLOOM_W > 0 then
            for i in ipairs(SHAPES_LIST) do
                if flags[i] then
                    out[#out + 1] = { "strip", ring_strip(AA[i].inner, AA[i].bloom, ON_RGB, D.BLOOM_A, 0) }
                end
            end
        end
        for i in ipairs(SHAPES_LIST) do
            local e = AA[i]
            if flags[i] then
                aa_flat(out, e, ON_RGB)
            elseif rgb[i].flat then
                aa_flat(out, e, rgb[i].flat)
            else
                aa_gradient(out, e, rgb[i].slices)
            end
        end
        if D.HALO_A > 0 and D.HALO_W > 0 then
            for i in ipairs(SHAPES_LIST) do
                if flags[i] then
                    for _, rg in ipairs(AA[i].halo) do
                        out[#out + 1] = { "strip", ring_strip(rg[1], rg[2], ON_RGB, rg[3], rg[4]) }
                    end
                end
            end
        end
        aa_key, aa_list = cache_key, out
    end
    for _, it in ipairs(aa_list) do emit(it[1], it[2]) end
end

return D
