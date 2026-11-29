-- Polyphonic subtractive / FM synth. One voice = one oscillator (plus optional
-- noise) -> state-variable filter -> envelope -> stereo + effect sends.
-- Unison is done by stacking detuned voices. Pure Lua + FFI buffers; no LÖVE.
local base = (...):match("^(.*)%.[^%.]+$")
local theory = require(base .. ".theory")
local sin, cos, exp, tan, abs, floor, sqrt, max, pi = math.sin, math.cos, math.exp, math.tan, math.abs, math.floor, math.sqrt, math.max, math.pi
local TWO_PI = 2 * pi
local BLOCK = 64 -- samples between control-rate updates (pitch, filter)
local LN_60DB = 6.9078

local WAVES = { sine = 1, tri = 2, saw = 3, pulse = 4, square = 4, fm = 5, noise = 6 }
local FILTERS = { lp = 1, hp = 2, bp = 3 }

local Synth = {}
Synth.__index = Synth

function Synth.new(sampleRate, maxVoices)
  return setmetatable({
    sr = sampleRate,
    max = maxVoices or 64,
    voices = {}, n = 0, pool = {},
    compiled = setmetatable({}, { __mode = "k" }),
    brightness = 1, -- global multiplier on filter cutoffs and FM depth
    detune = 1,     -- global multiplier on unison detune (higher = more unstable)
    seed = 20011,
  }, Synth)
end

-- Per-sample multiplier that decays by 60 dB in `seconds`.
local function decayCoef(seconds, sr)
  return exp(-LN_60DB / (max(seconds, 0.0005) * sr))
end

function Synth:compile(p)
  local c = self.compiled[p]
  if c then return c end
  local sr = self.sr
  local wave = WAVES[p.wave or "sine"] or 1
  c = {
    wave = wave, width = p.width or 0.5,
    unison = p.unison or 1, detune = p.detune or 0, spread = p.spread or 0,
    randomPhase = p.randomPhase or false,
    freq = p.freq or false,
    aInc = 1 / (max(p.attack or 0.005, 0.0005) * sr),
    dCoef = decayCoef(p.decay or 0.2, sr),
    sus = p.sustain or 0.7,
    rCoef = decayCoef(p.release or 0.2, sr),
    filter = FILTERS[p.filter] or 0,
    cutoff = p.cutoff or 2000,
    k = 1.414 - (p.resonance or 0) * 1.3,
    envAmount = p.envAmount or 0,
    keytrack = p.keytrack or 0,
    pitchDrop = p.pitchDrop or 0,
    peRate = LN_60DB / (max(p.pitchDecay or 0.05, 0.001) * sr),
    fmRatio = p.fmRatio or 2, fmIndex = p.fmIndex or 1,
    feRate = LN_60DB / (max(p.fmDecay or 0.5, 0.001) * sr),
    noise = (wave == 6) and 1 or (p.noise or 0),
    hold = p.noiseHold and max(1, sr / p.noiseHold) or 1,
    vibRate = TWO_PI * (p.vibRate or 0) / sr,
    vibDepth = (p.vibDepth or 0) / 100,
    vibDelay = (p.vibDelay or 0) * sr,
    gain = p.gain or 0.3, pan = p.pan or 0,
    delay = p.delay or 0, reverb = p.reverb or 0,
  }
  self.compiled[p] = c
  return c
end

function Synth:random()
  self.seed = (self.seed * 16807) % 2147483647
  return self.seed / 2147483647
end

function Synth:alloc()
  local voices = self.voices
  if self.n >= self.max then
    -- Steal the quietest releasing voice, or failing that the oldest.
    local best, bestScore = 1, math.huge
    for i = 1, self.n do
      local v = voices[i]
      local score = (v.stage == 3) and v.env or (2 - v.age * 1e-9)
      if score < bestScore then best, bestScore = i, score end
    end
    return voices[best]
  end
  local v = table.remove(self.pool) or {}
  self.n = self.n + 1
  voices[self.n] = v
  return v
end

-- patch: a patch table; midi: note number; vel: 0..1; dur: gate length in
-- samples; gain, pan: track adjustments; wait: samples before the note starts.
function Synth:noteOn(patch, midi, vel, dur, gain, pan, wait)
  local c = self:compile(patch)
  local n = c.unison
  local amp = vel * c.gain * (gain or 1) / sqrt(n)
  for u = 1, n do
    local v = self:alloc()
    local position = (n > 1) and ((u - 1) / (n - 1) * 2 - 1) or 0
    local freq = c.freq or theory.midiToFreq(midi)
    if n > 1 then freq = freq * 2 ^ (position * c.detune * self.detune / 1200) end
    v.c = c
    v.freq = freq
    v.inc = freq * 2 ^ (c.pitchDrop / 12) / self.sr
    v.ph = c.randomPhase and self:random() or 0
    v.mph = 0
    v.env, v.stage = 0, 1
    v.gate = max(1, floor(dur))
    v.wait = floor(wait or 0)
    v.pe, v.fe = 1, 1
    v.ic1, v.ic2 = 0, 0
    v.lfo, v.age = 0, 0
    v.seed = floor(self:random() * 2147483000) + 1
    v.nv, v.hc = 0, 0
    v.cut = c.cutoff * (freq / 261.63) ^ c.keytrack
    local p = (pan or 0) + c.pan + position * c.spread
    if p < -1 then p = -1 elseif p > 1 then p = 1 end
    local angle = (p + 1) * pi / 4
    v.gl, v.gr = amp * cos(angle) * 1.4142, amp * sin(angle) * 1.4142
    v.sd, v.sv = amp * c.delay, amp * c.reverb
  end
end

local function blep(t, dt)
  if t < dt then
    t = t / dt
    return t + t - t * t - 1
  elseif t > 1 - dt then
    t = (t - 1) / dt
    return t * t + t + t + 1
  end
  return 0
end

-- Scratch buffer for one control block of one voice.
local ffi = require("ffi")
local T = ffi.new("double[?]", BLOCK)

-- Adds n samples of one voice into the buffers. Returns true when finished.
-- Each control block is done in passes, each a tight loop the JIT compiles
-- for its own case: the oscillator (one loop per wave), noise, the filter
-- (one loop per type), then envelope and mix (sends that are off are skipped).
local function renderVoice(v, L, R, D, V, n, sr, bright)
  local pos = 0
  if v.wait > 0 then
    if v.wait >= n then
      v.wait = v.wait - n
      return false
    end
    pos, v.wait = v.wait, 0
  end
  local c = v.c
  local wave, width, fmRatio = c.wave, c.width, c.fmRatio
  local aInc, dCoef, sus, rCoef = c.aInc, c.dCoef, c.sus, c.rCoef
  local ftype, k = c.filter, c.k
  local noise, hold = c.noise, c.hold
  local oscMix = 1 - noise
  local gl, gr, sd, sv = v.gl, v.gr, v.sd, v.sv
  local ph, mph, inc = v.ph, v.mph, v.inc
  local env, stage, gate = v.env, v.stage, v.gate
  local ic1, ic2 = v.ic1, v.ic2
  local seed, nv, hc = v.seed, v.nv, v.hc
  local dead = false

  while pos < n do
    local m = n - pos
    if m > BLOCK then m = BLOCK end

    -- Control rate: pitch (glides linearly across the block), FM depth, filter.
    local semis = 0
    if c.pitchDrop ~= 0 then
      v.pe = v.pe * exp(-m * c.peRate)
      semis = c.pitchDrop * v.pe
    end
    if c.vibDepth ~= 0 and v.age >= c.vibDelay then semis = semis + c.vibDepth * sin(v.lfo) end
    v.lfo = v.lfo + c.vibRate * m
    v.age = v.age + m
    local target = v.freq / sr
    if semis ~= 0 then target = target * 2 ^ (semis / 12) end
    local dInc = (target - inc) / m

    -- Oscillator.
    if wave == 1 then
      for j = 0, m - 1 do
        ph = ph + inc
        if ph >= 1 then ph = ph - 1 end
        inc = inc + dInc
        T[j] = sin(TWO_PI * ph)
      end
    elseif wave == 2 then
      for j = 0, m - 1 do
        ph = ph + inc
        if ph >= 1 then ph = ph - 1 end
        inc = inc + dInc
        T[j] = 4 * abs(ph - 0.5) - 1
      end
    elseif wave == 3 then
      for j = 0, m - 1 do
        ph = ph + inc
        if ph >= 1 then ph = ph - 1 end
        inc = inc + dInc
        T[j] = 2 * ph - 1 - blep(ph, inc)
      end
    elseif wave == 4 then
      for j = 0, m - 1 do
        ph = ph + inc
        if ph >= 1 then ph = ph - 1 end
        inc = inc + dInc
        local ph2 = ph + 1 - width
        if ph2 >= 1 then ph2 = ph2 - 1 end
        T[j] = ((ph < width) and 1 or -1) + blep(ph, inc) - blep(ph2, inc)
      end
    elseif wave == 5 then
      local fmI = c.fmIndex * v.fe * bright
      v.fe = v.fe * exp(-m * c.feRate)
      for j = 0, m - 1 do
        ph = ph + inc
        if ph >= 1 then ph = ph - 1 end
        inc = inc + dInc
        mph = mph + inc * fmRatio
        if mph >= 1 then mph = mph - floor(mph) end
        T[j] = sin(TWO_PI * ph + fmI * sin(TWO_PI * mph))
      end
    else
      for j = 0, m - 1 do T[j] = 0 end
      inc = target
    end

    if noise > 0 then
      for j = 0, m - 1 do
        hc = hc - 1
        if hc <= 0 then
          hc = hc + hold
          seed = (seed * 16807) % 2147483647
          nv = seed * 9.31322575e-10 - 1
        end
        T[j] = T[j] * oscMix + nv * noise
      end
    end

    -- Filter (state-variable, coefficients for the block).
    if ftype ~= 0 then
      local fc = v.cut * bright * 2 ^ (c.envAmount * env)
      if fc > sr * 0.45 then fc = sr * 0.45 elseif fc < 20 then fc = 20 end
      local g = tan(pi * fc / sr)
      local a1 = 1 / (1 + g * (g + k))
      local a2 = g * a1
      local a3 = g * a2
      if ftype == 1 then
        for j = 0, m - 1 do
          local v3 = T[j] - ic2
          local v1 = a1 * ic1 + a2 * v3
          local v2 = ic2 + a2 * ic1 + a3 * v3
          ic1 = 2 * v1 - ic1
          ic2 = 2 * v2 - ic2
          T[j] = v2
        end
      elseif ftype == 2 then
        for j = 0, m - 1 do
          local x = T[j]
          local v3 = x - ic2
          local v1 = a1 * ic1 + a2 * v3
          local v2 = ic2 + a2 * ic1 + a3 * v3
          ic1 = 2 * v1 - ic1
          ic2 = 2 * v2 - ic2
          T[j] = x - k * v1 - v2
        end
      else
        for j = 0, m - 1 do
          local v3 = T[j] - ic2
          local v1 = a1 * ic1 + a2 * v3
          local v2 = ic2 + a2 * ic1 + a3 * v3
          ic1 = 2 * v1 - ic1
          ic2 = 2 * v2 - ic2
          T[j] = v1
        end
      end
    end

    -- Envelope, and into the mix.
    for j = 0, m - 1 do
      if stage == 1 then
        env = env + aInc
        if env >= 1 then env, stage = 1, 2 end
      elseif stage == 2 then
        env = sus + (env - sus) * dCoef
      else
        env = env * rCoef
      end
      gate = gate - 1
      if gate == 0 then stage = 3 end
      T[j] = T[j] * env
    end
    for j = 0, m - 1 do
      local x, i = T[j], pos + j
      L[i] = L[i] + x * gl
      R[i] = R[i] + x * gr
    end
    if sd ~= 0 then
      for j = 0, m - 1 do D[pos + j] = D[pos + j] + T[j] * sd end
    end
    if sv ~= 0 then
      for j = 0, m - 1 do V[pos + j] = V[pos + j] + T[j] * sv end
    end

    pos = pos + m
    if env < 0.0001 and (stage == 3 or (stage == 2 and sus < 0.0001)) then
      dead = true
      break
    end
  end

  v.ph, v.mph, v.inc = ph, mph, inc
  v.env, v.stage, v.gate = env, stage, gate
  v.ic1, v.ic2 = ic1, ic2
  v.seed, v.nv, v.hc = seed, nv, hc
  return dead
end

-- Mix n samples of every voice into L, R (dry) and D, V (delay / reverb sends).
function Synth:render(L, R, D, V, n)
  local voices, pool = self.voices, self.pool
  local sr, bright = self.sr, self.brightness
  local i = 1
  while i <= self.n do
    local v = voices[i]
    if renderVoice(v, L, R, D, V, n, sr, bright) then
      voices[i] = voices[self.n]
      voices[self.n] = nil
      self.n = self.n - 1
      pool[#pool + 1] = v
    else
      i = i + 1
    end
  end
end

-- Let every sounding note fade through its release; drop notes not yet begun.
function Synth:releaseAll()
  for i = 1, self.n do
    local v = self.voices[i]
    if v.wait > 0 then v.wait, v.env = 0, 0 end
    v.stage = 3
  end
end

function Synth:clear()
  for i = self.n, 1, -1 do
    self.pool[#self.pool + 1] = self.voices[i]
    self.voices[i] = nil
  end
  self.n = 0
end

return Synth
