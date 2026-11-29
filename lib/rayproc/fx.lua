-- Send effects: a tempo-synced ping-pong delay and a Freeverb-style reverb.
-- Both take a mono send buffer and add their stereo output into L / R.
local ffi = require("ffi")
local floor = math.floor

local fx = {}

------------------------------------------------------------------------------
local Delay = {}
Delay.__index = Delay

function fx.newDelay(sampleRate)
  local size = floor(sampleRate * 2.5)
  return setmetatable({
    sr = sampleRate, size = size,
    bl = ffi.new("double[?]", size), br = ffi.new("double[?]", size),
    idx = 0, time = floor(sampleRate * 0.3),
    feedback = 0.3, level = 0.3, lpl = 0, lpr = 0,
  }, Delay)
end

function Delay:setTime(seconds)
  local t = floor(seconds * self.sr)
  if t < 1 then t = 1 elseif t > self.size - 1 then t = self.size - 1 end
  self.time = t
end

function Delay:process(inp, L, R, n)
  local bl, br, size, time = self.bl, self.br, self.size, self.time
  local fb, level = self.feedback, self.level
  local idx, lpl, lpr = self.idx, self.lpl, self.lpr
  for i = 0, n - 1 do
    local r = idx - time
    if r < 0 then r = r + size end
    local yl, yr = bl[r], br[r]
    -- Echoes bounce left -> right -> left, losing highs on the way.
    lpl = lpl + (yl - lpl) * 0.45
    lpr = lpr + (yr - lpr) * 0.45
    bl[idx] = inp[i] + lpr * fb + 1e-18
    br[idx] = lpl * fb + 1e-18
    L[i] = L[i] + yl * level
    R[i] = R[i] + yr * level
    idx = idx + 1
    if idx >= size then idx = 0 end
  end
  self.idx, self.lpl, self.lpr = idx, lpl, lpr
end

function Delay:clear()
  ffi.fill(self.bl, self.size * 8)
  ffi.fill(self.br, self.size * 8)
  self.lpl, self.lpr = 0, 0
end

------------------------------------------------------------------------------
local Reverb = {}
Reverb.__index = Reverb

local COMBS = { 1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617 }
local ALLPASSES = { 556, 441, 341, 225 }
local STEREO_SPREAD = 23
local INPUT_GAIN = 0.045

local function line(length)
  return { buf = ffi.new("double[?]", length), len = length, idx = 0, store = 0 }
end

function fx.newReverb(sampleRate, chunk)
  local scale = sampleRate / 44100
  local self = setmetatable({
    combsL = {}, combsR = {}, apsL = {}, apsR = {},
    tl = ffi.new("double[?]", chunk), tr = ffi.new("double[?]", chunk),
    size = 0.8, damp = 0.3, level = 0.5,
  }, Reverb)
  for i, len in ipairs(COMBS) do
    self.combsL[i] = line(floor(len * scale))
    self.combsR[i] = line(floor((len + STEREO_SPREAD) * scale))
  end
  for i, len in ipairs(ALLPASSES) do
    self.apsL[i] = line(floor(len * scale))
    self.apsR[i] = line(floor((len + STEREO_SPREAD) * scale))
  end
  return self
end

local function comb(c, inp, out, n, feedback, damp)
  local buf, len, idx, store = c.buf, c.len, c.idx, c.store
  local keep = 1 - damp
  for i = 0, n - 1 do
    local y = buf[idx]
    store = y * keep + store * damp
    buf[idx] = inp[i] * INPUT_GAIN + store * feedback + 1e-18
    idx = idx + 1
    if idx >= len then idx = 0 end
    out[i] = out[i] + y
  end
  c.idx, c.store = idx, store
end

local function allpass(a, io, n)
  local buf, len, idx = a.buf, a.len, a.idx
  for i = 0, n - 1 do
    local y = buf[idx]
    local x = io[i]
    buf[idx] = x + y * 0.5
    io[i] = y - x
    idx = idx + 1
    if idx >= len then idx = 0 end
  end
  a.idx = idx
end

-- n must not exceed the chunk size given to newReverb.
function Reverb:process(inp, L, R, n)
  local tl, tr = self.tl, self.tr
  ffi.fill(tl, n * 8)
  ffi.fill(tr, n * 8)
  local feedback = 0.7 + 0.28 * self.size
  local damp = self.damp * 0.4
  for i = 1, #COMBS do
    comb(self.combsL[i], inp, tl, n, feedback, damp)
    comb(self.combsR[i], inp, tr, n, feedback, damp)
  end
  for i = 1, #ALLPASSES do
    allpass(self.apsL[i], tl, n)
    allpass(self.apsR[i], tr, n)
  end
  local level = self.level
  for i = 0, n - 1 do
    L[i] = L[i] + tl[i] * level
    R[i] = R[i] + tr[i] * level
  end
end

function Reverb:clear()
  for _, group in ipairs({ self.combsL, self.combsR, self.apsL, self.apsR }) do
    for _, l in ipairs(group) do
      ffi.fill(l.buf, l.len * 8)
      l.store = 0
    end
  end
end

return fx
