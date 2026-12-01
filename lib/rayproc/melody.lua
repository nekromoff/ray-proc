-- Melody helpers shared by the lead and by counterpoint voices: the seed's
-- theme (where notes fall and which way they move) and how a mood reads it.
local max = math.max

local melody = {}

local MOVES = { -3, -2, -1, 0, 1, 2, 3 }
local MOVE_WEIGHTS = { 0.4, 1, 3, 1.2, 3, 1, 0.4 }

-- contour > 0 favours rising lines, < 0 falling; leap scales how often the
-- melody jumps instead of stepping.
function melody.moveWeights(contour, leap)
  local w = {}
  for i, move in ipairs(MOVES) do
    local x = MOVE_WEIGHTS[i]
    if move < 0 then x = x * (1 - 0.7 * contour) elseif move > 0 then x = x * (1 + 0.7 * contour) end
    if move >= 2 or move <= -2 then x = x * leap end
    w[i] = max(x, 0.01)
  end
  return w
end

-- The theme of a melody: for every 16th of its two motifs, how readily a note
-- falls there (r), which way it moves (u) and how early it joins in (lvl).
function melody.makeTheme(theme)
  local motifs = {}
  for m = 1, 2 do
    local slots = {}
    for s = 0, 31 do -- enough for any meter; a shorter bar reads the first steps
      slots[s] = { r = theme:float(), u = theme:float(), lvl = theme:range(0.2, 0.8) }
    end
    motifs[m] = slots
  end
  return motifs
end

-- The move that a draw u (0..1) selects under the given weights. One draw
-- maps to neighbouring moves under different weights, so a mood bends the
-- contour of a theme without scrambling it.
function melody.pickMove(weights, u)
  local total = 0
  for i = 1, #weights do total = total + weights[i] end
  local x = u * total
  for i = 1, #weights do
    x = x - weights[i]
    if x < 0 then return MOVES[i] end
  end
  return MOVES[#MOVES]
end

-- Read a motif out of the theme. A denser reading has every note of a sparser
-- one, and more.
function melody.readMotif(slots, density, sixteenths, weights, S, half)
  local motif = {}
  for s = 0, S - 1 do
    local slot = slots[s]
    local weight = (s == 0 or s == half) and 1 or (s % 4 == 0) and 0.75 or (s % 2 == 0) and 0.45 or (sixteenths and 0.12 or 0)
    if slot.r < weight * density * 1.4 then
      motif[#motif + 1] = { step = s, move = melody.pickMove(weights, slot.u), lvl = slot.lvl }
    end
  end
  if #motif == 0 then
    motif[1] = { step = 0, move = 0, lvl = 0 }
    motif[2] = { step = half, move = 1, lvl = 0 }
  end
  return motif
end

function melody.snapToAllowed(deg, allowed, direction)
  if not allowed or allowed[deg % 7] then return deg end
  if allowed[(deg + direction) % 7] then return deg + direction end
  if allowed[(deg - direction) % 7] then return deg - direction end
  return deg
end

return melody
