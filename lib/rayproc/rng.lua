-- Deterministic PRNG (xorshift32), seeded by hashing any mix of strings and
-- numbers. Independent of math.random so the same seed gives the same music
-- on every platform and in every thread.
local bit = require("bit")
local bxor, lshift, rshift, tobit = bit.bxor, bit.lshift, bit.rshift, bit.tobit
local floor = math.floor

local RNG = {}
RNG.__index = RNG

local function mix(h, byte)
  h = bxor(h, byte)
  return tobit(lshift(h, 24) + h * 403) -- h * 16777619 (FNV-1a prime), mod 2^32
end

local function hash(...)
  local h = tobit(2166136261)
  for i = 1, select("#", ...) do
    local s = tostring((select(i, ...)))
    for j = 1, #s do h = mix(h, s:byte(j)) end
    h = mix(h, 255) -- part separator
  end
  return h
end

function RNG.new(...)
  local s = hash(...)
  if s == 0 then s = 0x1234567 end
  local r = setmetatable({ s = s }, RNG)
  for _ = 1, 8 do r:float() end
  return r
end

-- Uniform float in [0, 1).
function RNG:float()
  local x = self.s
  x = bxor(x, lshift(x, 13))
  x = bxor(x, rshift(x, 17))
  x = bxor(x, lshift(x, 5))
  self.s = x
  return (x % 4294967296) / 4294967296
end

function RNG:range(a, b) return a + self:float() * (b - a) end
function RNG:int(a, b) return a + floor(self:float() * (b - a + 1)) end
function RNG:chance(p) return self:float() < p end
function RNG:pick(list) return list[self:int(1, #list)] end

-- Index into an array of weights.
function RNG:weighted(weights)
  local total = 0
  for i = 1, #weights do total = total + weights[i] end
  local x = self:float() * total
  for i = 1, #weights do
    x = x - weights[i]
    if x < 0 then return i end
  end
  return #weights
end

function RNG:shuffle(list)
  for i = #list, 2, -1 do
    local j = self:int(1, i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

return RNG
