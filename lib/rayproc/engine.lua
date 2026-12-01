-- The engine: a sample-accurate sequencer that asks the composer for a bar at
-- a time, plays it on the synth and renders 16-bit stereo audio. It needs
-- nothing from LÖVE but love.filesystem (to read the definition folders), so
-- it can run in the audio thread, on the main thread, or offline.
-- It is driven by command tables (see Engine:command) and reports
-- back through an event list (see Engine:drain).
local base = (...):match("^(.*)%.[^%.]+$")
local ffi = require("ffi")
local presets = require(base .. ".presets")
local theory = require(base .. ".theory")
local util = require(base .. ".util")
local pattern = require(base .. ".pattern")
local Composer = require(base .. ".composer")
local RNG = require(base .. ".rng")
local Synth = require(base .. ".synth")
local fx = require(base .. ".fx")
local floor, min, max, exp, abs = math.floor, math.min, math.max, math.exp, math.abs
local clamp = util.clamp

local CHUNK = 1024
local TRIAD = { 0, 2, 4 }
local STATE_KEYS = { "style", "rhythm", "mood", "key", "seed", "bpm" }

local Engine = {}
Engine.__index = Engine

-- What plays when nothing has been said: the one place these defaults live
-- (music.export and friends start from a copy of it too).
Engine.DEFAULTS = { style = "ambient", rhythm = false, mood = "calm", key = "C", seed = 1, bpm = false, intensity = 0.97 }

function Engine.new(opts)
  opts = opts or {}
  local sr = opts.sampleRate or 44100
  local self = setmetatable({
    sr = sr,
    defs = util.loadDefs(presets),
    synth = Synth.new(sr, opts.maxVoices or 64),
    delay = fx.newDelay(sr),
    reverb = fx.newReverb(sr, CHUNK),
    composer = Composer.new(),
    L = ffi.new("double[?]", CHUNK), R = ffi.new("double[?]", CHUNK),
    D = ffi.new("double[?]", CHUNK), V = ffi.new("double[?]", CHUNK),
    state = {}, -- filled from Engine.DEFAULTS below
    steps = 16, swing = 0, -- 16th notes per bar and swing, from the rhythm
    intensity = Engine.DEFAULTS.intensity, intensityTarget = Engine.DEFAULTS.intensity,
    intensityRate = 0, boost = 0, pulse = nil, I = Engine.DEFAULTS.intensity,
    bright = 0.5, brightTarget = 0.5, bpm = 100,
    volume = opts.volume or 0.8, gain = opts.volume or 0.8,
    fade = 0, fadeTarget = 0, fadeInc = 0,
    playing = false, stopping = false, idle = true,
    clock = 0, nextStep = 0, stepInBar = 0, stepSamples = 0, barCount = 0, fresh = true,
    pending = {}, events = {}, noteEvents = opts.noteEvents or false,
    trans = nil, leaving = false, -- a bridge or outro being played / a bridge about to start
    ended = false,                -- the outro has been played; only the fade is left
    active = {}, activeStyle = nil, fill = nil, -- which tracks play this bar; fill announcing a new one
    hrand = 1,                    -- humanisation random state
    mix = {},                     -- volume per track name or role (see op "mix")
    instruments = {},             -- per style: track (or "track.drum") = patch (see op "instruments")
  }, Engine)
  for _, key in ipairs(STATE_KEYS) do self.state[key] = Engine.DEFAULTS[key] end
  return self
end

function Engine:emit(event)
  self.events[#self.events + 1] = event
end

-- Returns the events produced since the last call.
function Engine:drain()
  local events = self.events
  if #events == 0 then return events end
  self.events = {}
  return events
end

local function validate(defs, state)
  if state.style ~= nil and not defs.styles[state.style] then
    return "unknown style '" .. tostring(state.style) .. "'"
  end
  if state.rhythm and not defs.rhythms[state.rhythm] then
    return "unknown rhythm '" .. tostring(state.rhythm) .. "'"
  end
  if state.mood ~= nil then
    local mood = defs.moods[state.mood]
    if not mood then return "unknown mood '" .. tostring(state.mood) .. "'" end
    if not theory.scales[mood.scale] then return "mood '" .. state.mood .. "' has unknown scale '" .. tostring(mood.scale) .. "'" end
  end
  if state.key ~= nil then
    local ok, err = pcall(theory.pitchClass, state.key)
    if not ok then return err end
  end
end
Engine.validate = validate

local TRANSITIONS = { cut = true, bridge = true }

-- The intensity at which a track joins in. A rhythm that was chosen (rather
-- than the style's own) brings bass and drums in by 0.3 at the latest: it is
-- what the listener asked to hear.
local RHYTHM_FROM = 0.3
local function fromOf(track, chosen)
  local from = track.from or 0
  if chosen and from > RHYTHM_FROM and (track.role == "bass" or track.role == "drums") then return RHYTHM_FROM end
  return from
end
local MAX_BRIDGE_BARS = 4

-- The rhythm in use with `style`: the one chosen in the state, else the
-- style's own, else none (the style's own fields and track patterns apply).
function Engine:rhythmFor(style)
  local rhythms, name = self.defs.rhythms, self.state.rhythm
  return (name and rhythms[name]) or (style.rhythm and rhythms[style.rhythm]) or nil
end

-- The bpm the music is heading for; `style` (default: the current one) lets
-- a bridge aim at the tempo of the style that follows it.
function Engine:targetBpm(style)
  local t = self.state.bpm
  if t and t > 0 then return t end
  style = style or self.style
  local rhythm = self:rhythmFor(style)
  local flex = style.tempoFlex or 0.05
  return ((rhythm and rhythm.bpm) or style.bpm or 100) * (self.mood.tempo or 1) * (1 + (self.I - 0.5) * 2 * flex)
end

local function smooth(x) return x * x * (3 - 2 * x) end

-- The intensity a pulse adds at step `s` of the bar, advancing it by one step.
-- A swell eases up over the first third of its time and back down over the
-- rest; a beat pulse is strongest on each beat, falls away before the next
-- one, and fades out over its time.
function Engine:pulseAt(s)
  local p = self.pulse
  if not p then return 0 end
  local x = p.t / p.time
  p.t = p.t + self.stepSamples / self.sr
  if x >= 1 then
    self.pulse = nil
    return 0
  end
  if p.beat then
    local phase = (s % 4) / 4 -- 16ths into the beat
    return p.amount * (1 - x) * (1 - phase) * (1 - phase)
  end
  local rise = 1 / 3
  return p.amount * ((x < rise) and smooth(x / rise) or smooth((1 - x) / (1 - rise)))
end

function Engine:setIntensity(value, seconds)
  value = clamp(value, 0, 1)
  self.intensityTarget = value
  if not seconds or seconds <= 0 or not self.playing then
    self.intensity = value
  else
    self.intensityRate = abs(value - self.intensity) / seconds
  end
end

-- Resolve the current state into a style, mood, scale and key, and hand it to
-- the composer.
function Engine:configure(restart, glide)
  local defs, s = self.defs, self.state
  self.style = defs.styles[s.style]
  self.mood = defs.moods[s.mood]
  self.scale = theory.scales[self.mood.scale]
  local pc = theory.pitchClass(s.key)
  self.tonic = 48 + pc - ((pc > 6) and 12 or 0)
  local rhythm = self:rhythmFor(self.style)
  self.rhythm = rhythm
  self.steps = max(4, min(32, floor(tonumber(rhythm and rhythm.steps) or 16)))
  self.swing = (rhythm and rhythm.swing) or self.style.swing or 0
  self.composer:configure(self.style, self.mood, s.seed, restart, rhythm, s.rhythm and true or false)

  local d, r = self.style.delay or {}, self.style.reverb or {}
  self.delayBeats = d.beats or 0.75
  self.fxTarget = {
    delayFeedback = d.feedback or 0.3, delayLevel = d.level or 0,
    reverbSize = r.size or 0.7, reverbDamp = r.damp or 0.3,
    reverbLevel = (r.level or 0.4) * (self.mood.reverb or 1),
  }
  -- With `glide` (a bridge) the effects move to their new settings step by
  -- step, so the tail of the old music is not re-coloured in one jump.
  if not glide then self:glideFx(1) end
  self.brightTarget = self.mood.brightness or 0.5
  self.synth.detune = 1
  self.synth:releaseAll()
end

-- Semitones the music is lifted by in this bar. A style with `lift` plays the
-- last section of its form that much higher (the "key change" that lifts a
-- song's final chorus); the next pass through the form starts in the key again.
-- Only forms of three sections or more.
function Engine:liftFor(bar)
  -- A section of the style may be written in a key of its own.
  if bar and bar.lift then return bar.lift end
  local lift = tonumber(self.style.lift) or 0
  if lift == 0 then return 0 end
  local c = self.composer
  local n = #c.form
  if n < 3 or c.sectionIndex % n ~= n - 1 then return 0 end
  return lift
end

-- Cheap deterministic random number in [0, 1) for humanisation (Park-Miller).
function Engine:rand()
  local h = (self.hrand * 16807) % 2147483647
  self.hrand = h
  return h / 2147483647
end

-- Forget an outro that was asked for or is being played: the music goes on.
function Engine:cancelOutro()
  local pending = self.pending
  for i = #pending, 1, -1 do
    if pending[i].kind == "outro" then table.remove(pending, i) end
  end
  if self.trans and self.trans.outro then self.trans = nil end
  self.ended, self.holdLeft = false, nil
end

function Engine:glideFx(amount)
  local t, delay, reverb = self.fxTarget, self.delay, self.reverb
  delay.feedback = delay.feedback + (t.delayFeedback - delay.feedback) * amount
  delay.level = delay.level + (t.delayLevel - delay.level) * amount
  reverb.size = reverb.size + (t.reverbSize - reverb.size) * amount
  reverb.damp = reverb.damp + (t.reverbDamp - reverb.damp) * amount
  reverb.level = reverb.level + (t.reverbLevel - reverb.level) * amount
end

-- Merge a partial state. Returns true if the music had to be reconfigured.
function Engine:applyState(state, restart, glide)
  local s = self.state
  local changed = false
  for _, key in ipairs(STATE_KEYS) do
    local value = state[key]
    if value ~= nil and value ~= s[key] then
      s[key] = value
      changed = true
    end
  end
  if state.intensity then self:setIntensity(state.intensity, state.intensityTime or 2) end
  if changed or restart or not self.style then
    self:configure(restart, glide)
    return true
  end
  return false
end

function Engine:start(cmd)
  self.playing, self.stopping, self.idle = true, false, false
  self.pending = {}
  self.intensityRate = 0
  self:applyState(cmd.state or {}, true)
  if cmd.state and cmd.state.intensity then self.intensity = self.intensityTarget end
  self.boost, self.pulse = 0, nil
  self.I = clamp(self.intensity, 0, 1)
  self.bright = self.brightTarget
  self.bpm = self:targetBpm()
  self.fadeTarget = 1
  self.fadeInc = 1 / (max(cmd.fade or 0.05, 0.005) * self.sr)
  self.nextStep = self.clock
  self.stepInBar, self.barCount, self.fresh = 0, 0, true
  self.bar = nil
  self.trans, self.leaving, self.ended, self.lift, self.holdLeft = nil, false, false, 0, nil
  local intro = cmd.intro and clamp(floor(tonumber(cmd.intro) or 1), 0, MAX_BRIDGE_BARS) or 0
  if intro > 0 then
    -- An intro before the piece: it builds like a bridge and ends on the
    -- downbeat where the piece starts from the top.
    self.trans = { intro = true, bars = intro, steps = intro * self.steps, step = 0, restart = true, fromBpm = self.bpm }
  end
  self.activeStyle, self.fill = nil, nil
  local seed = self.state.seed
  self.hrand = floor(abs(tonumber(seed) or #tostring(seed))) * 7919 % 2147483646 + 1
end

-- Commands (plain tables, so they can be sent through a love.thread channel):
--   { op = "play", state = {...}, fade = s, intro = bars }   start / restart; with intro,
--     that many bars of accompaniment and count-in come before the piece (only
--     when the music was not already playing)
--   { op = "set", state = {...}, when = "bar" | "beat" | "now" | "phrase" | "section",
--     restart = bool, transition = "cut" | "bridge", bars = 1..4 }
--     "phrase" waits for the end of the 4-bar phrase, "section" for the end of
--     the section. transition "bridge" plays `bars` bars (default 1) that lead
--     into the new music: the band that is playing moves to the dominant of the
--     new key and builds up while the tempo moves from the old one to the new
--     one. A new style only takes over when the bridge is done.
--   { op = "intensity", value = 0..1, time = s }
--   { op = "pulse", amount = 0..1, time = s, beat = bool }   temporary intensity boost:
--     a swell that rises over the first third of `time` and falls back over
--     the rest, or with beat, a throb on every beat that fades out over `time`
--   { op = "trigger", name = stinger, when = ..., gain = n }
--     a stinger with `bars` or `chords` is a fanfare: it takes the band over for a few bars
--   { op = "define", kind = "patches" | "styles" | "rhythms" | "moods" | "stingers", name = , def = }
--   { op = "stop", fade = s, outro = bool, hold = s, slow = 0..0.8 }   with outro the music
--     first plays one closing bar on the tonic chord, slowing down by `slow`
--     (default 0.3), holds that chord for `hold` seconds (a fermata; default
--     0) and fades after it
--   { op = "volume", value = n }   { op = "noteEvents", value = bool }
--   { op = "mix", values = { role or track name = volume } }
--   { op = "instruments", style = name, values = { track name or "track.drum" = patch | false } }
-- state fields: style, rhythm (false = the style's own), mood, key, seed,
-- bpm (false = the rhythm's own, times the mood's tempo), intensity.
function Engine:command(cmd)
  local op = cmd.op
  if op == "play" or op == "set" then
    local state = cmd.state or {}
    local err = validate(self.defs, state)
    if err then return self:emit({ type = "error", message = err }) end
    if cmd.transition ~= nil and not TRANSITIONS[cmd.transition] then
      return self:emit({ type = "error", message = "unknown transition '" .. tostring(cmd.transition) .. "'" })
    end
    if not self.playing then
      if op == "play" or cmd.start then
        self:start(cmd)
      else
        self:applyState(state, false)
        if state.intensity then self.intensity = self.intensityTarget end
      end
    else
      if self.stopping then
        self.stopping, self.fadeTarget = false, 1
      end
      self:cancelOutro()
      local restart = cmd.restart
      if restart == nil then restart = (op == "play") end
      self.pending[#self.pending + 1] = { kind = "state", state = state, restart = restart,
        when = cmd.when or ((op == "play") and "now" or "bar"),
        bridge = (cmd.transition == "bridge")
          and clamp(floor(tonumber(cmd.bars) or 1), 1, MAX_BRIDGE_BARS) or nil }
    end
  elseif op == "intensity" then
    self:setIntensity(cmd.value, cmd.time or 2)
  elseif op == "pulse" then
    -- A new pulse takes over from one still running.
    self.pulse = { amount = clamp(tonumber(cmd.amount) or 0.3, 0, 1), time = max(tonumber(cmd.time) or 4, 0.1),
      t = 0, beat = cmd.beat and true or false }
  elseif op == "trigger" then
    local def = self.defs.stingers[cmd.name]
    if not def then return self:emit({ type = "error", message = "unknown stinger '" .. tostring(cmd.name) .. "'" }) end
    if not self.playing then return end
    if def.bars or def.chords then
      -- A fanfare takes the band over for a few bars (see Composer:fanfare).
      self.pending[#self.pending + 1] = { kind = "fanfare", def = def, when = cmd.when or def.quantize or "bar" }
      return
    end
    local when = cmd.when or def.quantize or "now"
    if when == "now" and self.bar then
      self:fireStinger(def, cmd.gain)
    else
      self.pending[#self.pending + 1] = { kind = "stinger", def = def, gain = cmd.gain, when = when }
    end
  elseif op == "define" then
    local kind = self.defs[cmd.kind]
    if not kind then return self:emit({ type = "error", message = "cannot define '" .. tostring(cmd.kind) .. "'" }) end
    if cmd.kind == "rhythms" then
      -- Rhythms may be written in notation (see pattern.lua).
      local ok, def = pcall(pattern.normalize, cmd.def)
      if not ok then return self:emit({ type = "error", message = "rhythm '" .. tostring(cmd.name) .. "': " .. tostring(def) }) end
      cmd.def = def
    end
    cmd.def.name = cmd.name
    kind[cmd.name] = cmd.def
    -- Redefining what is playing takes effect from the next bar.
    if self.playing and (cmd.kind == "styles" and cmd.name == self.state.style
        or cmd.kind == "moods" and cmd.name == self.state.mood
        or cmd.kind == "rhythms" and self.rhythm and cmd.name == self.rhythm.name) then
      self.pending[#self.pending + 1] = { kind = "reconfigure", when = "bar" }
    end
  elseif op == "stop" then
    if self.playing then
      local closing = self.ended or (self.trans and self.trans.outro)
      if cmd.outro and self.bar and not self.stopping then
        if not closing then
          self:cancelOutro()
          self.pending[#self.pending + 1] = { kind = "outro", when = "bar", fade = cmd.fade,
            hold = cmd.hold, slow = cmd.slow }
        end
      else
        self.stopping, self.fadeTarget = true, 0
        self.fadeInc = 1 / (max(cmd.fade or 1.5, 0.005) * self.sr)
      end
    end
  elseif op == "mix" then
    -- { op = "mix", values = { drums = 0.6, lead = 1.2 } }: volume of a role
    -- (pad, drone, bass, arp, lead, harmony, sparkle, drums) or of one track by
    -- its name, which wins over its role. 1 = as the style has it.
    for name, value in pairs(cmd.values or {}) do
      self.mix[name] = max(0, tonumber(value) or 1)
    end
  elseif op == "instruments" then
    -- Another instrument for a track of a style: { keys = "warmpad" } swaps the
    -- patch of the track named keys, { ["drums.kick"] = "timpani" } one piece
    -- of a drum kit; false goes back to the style's own. Heard from the next note.
    local style = cmd.style
    if type(style) ~= "string" then return self:emit({ type = "error", message = "instruments need a style" }) end
    local over = self.instruments[style] or {}
    for name, patch in pairs(cmd.values or {}) do
      if patch and not self.defs.patches[patch] then
        self:emit({ type = "error", message = "unknown patch '" .. tostring(patch) .. "'" })
      else
        over[name] = patch or nil
      end
    end
    self.instruments[style] = next(over) and over or nil
  elseif op == "audition" then
    self:audition(cmd)
  elseif op == "volume" then
    self.volume = max(0, cmd.value or 0.8)
  elseif op == "noteEvents" then
    self.noteEvents = cmd.value and true or false
  end
end

-- Play one patch on its own, to hear what it sounds like: a single note, a
-- scale up an octave or a chord. Works whether or not music is playing; while
-- it plays, the notes are in its key. cmd: { patch = name, what = "note" |
-- "scale" | "chord", octave = n (default 0: around middle C), gain = n }.
local AUDITION = {
  note = { { 0, 0, 4 } },
  scale = { { 0, 0, 1 }, { 1, 1, 1 }, { 2, 2, 1 }, { 3, 3, 1 }, { 4, 4, 1 }, { 5, 5, 1 }, { 6, 6, 1 }, { 7, 7, 2 } },
  chord = { { 0, 0, 3 }, { 0, 2, 3 }, { 0, 4, 3 }, { 0, 7, 3 } },
}
local IONIAN = theory.scales.ionian
function Engine:audition(cmd)
  local patch = self.defs.patches[cmd.patch]
  if not patch then return self:emit({ type = "error", message = "unknown patch '" .. tostring(cmd.patch) .. "'" }) end
  local notes = AUDITION[cmd.what or "note"]
  if not notes then return self:emit({ type = "error", message = "audition: unknown '" .. tostring(cmd.what) .. "'" }) end
  local beat = self.sr * 0.3
  local tonic, scale = 60, IONIAN
  if self.playing and self.tonic then tonic, scale = self.tonic + (self.lift or 0) + 12, self.scale end
  tonic = tonic + 12 * (cmd.octave or 0)
  for _, n in ipairs(notes) do
    self.synth:noteOn(patch, theory.degreeToMidi(tonic, scale, n[2]), 0.9, n[3] * beat, cmd.gain or 1, 0, n[1] * beat)
  end
  -- Keep the audio running for the notes and their tail even when stopped.
  local last = 0
  for _, n in ipairs(notes) do last = max(last, n[1] + n[3]) end
  self.looseUntil = max(self.looseUntil or 0, self.clock + last * beat + self.sr * 3)
  self.idle = false
end

-- How this tune plays a stinger: the seed picks, once per stinger, whether it
-- starts a chord tone higher, an octave up, a little faster or broader, and
-- whether its last note gets a grace note from the step below. The same seed
-- always plays it the same way; vary = false in the stinger turns this off.
function Engine:stingerVariant(def)
  local seed = self.state.seed
  local cache = self.stingerVariants
  if not cache or cache.seed ~= seed then
    cache = setmetatable({ seed = seed }, { __mode = "k" })
    self.stingerVariants = cache
  end
  local v = cache[def]
  if v then return v end
  v = { shift = 0, octave = 0, pace = 1, grace = false }
  if def.vary ~= false then
    local rng = RNG.new(seed, "stinger", def.name or "")
    local notes, melodic, times = def.notes or {}, false, {}
    for _, n in ipairs(notes) do
      if not n.semi then melodic = true end
      times[n.t or 0] = true
    end
    local many = next(times, next(times)) ~= nil -- notes at more than one time
    v.shift = melodic and rng:pick({ 0, 0, 1 }) or 0
    v.octave = ((def.octave or 1) <= 1 and melodic) and rng:pick({ 0, 0, 1 }) or 0
    v.pace = many and rng:pick({ 0.8, 1, 1, 1.25 }) or 1
    v.grace = melodic and many and rng:chance(0.35)
  end
  cache[def] = v
  return v
end

function Engine:fireStinger(def, gain)
  local patch = self.defs.patches[def.patch]
  if not patch then return self:emit({ type = "error", message = "stinger uses unknown patch '" .. tostring(def.patch) .. "'" }) end
  local v = self:stingerVariant(def)
  local unit = (def.unit == "seconds") and self.sr or self.sr * 15 / self.bpm
  local tonic = self.tonic + (self.lift or 0) + 12 * ((def.octave or 1) + v.octave)
  local chord = self.bar.chord
  local last, lastDegree = nil, nil
  for _, n in ipairs(def.notes) do
    local midi, degree
    if n.semi then
      midi = tonic + n.semi
    else
      local tone = (n.tone or 0) + v.shift
      degree = n.deg and (chord + n.deg + 2 * v.shift) or (chord + 7 * floor(tone / 3) + TRIAD[tone % 3 + 1])
      midi = theory.degreeToMidi(tonic, self.scale, degree)
    end
    local t = (n.t or 0) * v.pace
    if not last or t >= last then last, lastDegree = t, degree end
    self.synth:noteOn(patch, midi, n.vel or 0.9, (n.dur or 1) * v.pace * unit,
      (def.gain or 1) * (gain or 1), def.pan, t * unit)
  end
  if v.grace and lastDegree and last > 0 then
    -- A quick note from the scale step below, just before the last one.
    local g = (def.unit == "seconds") and 0.04 or 0.5
    self.synth:noteOn(patch, theory.degreeToMidi(tonic, self.scale, lastDegree - 1), 0.6, g * unit,
      (def.gain or 1) * (gain or 1), def.pan, max(0, last - g) * unit)
  end
  self:emit({ type = "stinger", name = def.name })
end

-- The bar to play while a bridge, outro or fanfare is running.
function Engine:transBar(trans, S)
  if trans.outro then return self.composer:outro().bars[1] end
  local sec = trans.fanfare and self.composer:fanfare(trans.fanfare)
    or trans.intro and self.composer:intro(trans.bars)
    or self.composer:bridge(trans.bars)
  return sec.bars[min(#sec.bars, floor(trans.step / S) + 1)]
end

-- Is a pending change due at step `s` of the bar?
function Engine:due(p, s)
  local when = p.when
  if when == "now" or when == "step" then return true end
  if when == "beat" then return s % 4 == 0 end
  if s ~= 0 then return false end
  if when == "phrase" or when == "section" then
    if self.trans or self.fresh then return true end
    local c = self.composer
    local nextBar = c.bar + 1
    return nextBar >= c.length or (when == "phrase" and nextBar % 4 == 0)
  end
  return true
end

-- One 16th-note step: apply due changes, start a new bar if needed, glide the
-- continuous parameters and trigger this step's notes.
function Engine:step()
  if self.ended then
    -- Nothing more is played; time just runs on under the fade.
    local len = self.sr * 15 / self.bpm
    self.stepSamples = len
    self.nextStep = self.nextStep + len
    if self.holdLeft then
      -- The fermata: the last chord is held, then the fade begins.
      self.holdLeft = self.holdLeft - len
      if self.holdLeft <= 0 and not self.stopping then
        self.holdLeft = nil
        self.stopping, self.fadeTarget = true, 0
        self.fadeInc = 1 / (max(self.holdFade or 1.5, 0.005) * self.sr)
      end
    end
    return
  end
  local s = self.stepInBar
  local restart, reconfigured, stingers = false, false, nil
  local bridge, outro, fanfare
  local bpmBefore = self.bpm

  if #self.pending > 0 then
    local keep = {}
    local leaving = false
    for _, p in ipairs(self.pending) do
      if not self:due(p, s) then
        keep[#keep + 1] = p
        -- A bridge that starts with the next bar: the music thins out for it.
        if p.bridge and self:due(p, 0) then leaving = true end
      elseif p.kind == "state" then
        local state, later = p.state, nil
        if p.bridge and state.style ~= nil and state.style ~= self.state.style then
          -- The band that is playing plays the bridge; the new style waits
          -- for the end of it. Everything else (key, mood ...) changes now, so
          -- the bridge is already in the new key.
          later = state.style
          state = {}
          for k, v in pairs(p.state) do
            if k ~= "style" then state[k] = v end
          end
        end
        local changed = self:applyState(state, p.restart and not later, p.bridge ~= nil)
        if changed then reconfigured = true end
        if p.restart then restart = true end
        if p.bridge and (changed or later) then
          bridge = { restart = p.restart, style = later, bars = p.bridge }
        elseif changed then
          bridge = nil -- a later plain change overrides a bridge asked for in the same step
          -- ... and a style it sets overrides one a running bridge was leading to.
          if state.style ~= nil and self.trans then self.trans.style = nil end
        end
      elseif p.kind == "reconfigure" then
        self:configure(false)
        reconfigured = true
      elseif p.kind == "outro" then
        outro = p
      elseif p.kind == "fanfare" then
        fanfare = p
      else
        stingers = stingers or {}
        stingers[#stingers + 1] = p
      end
    end
    self.pending = keep
    self.leaving = leaving
  end

  local snap = false
  if bridge then
    -- The bridge takes over from this step; the new music follows it. A bridge
    -- that interrupts another one keeps that one's promise of a restart.
    bridge.restart = restart or (self.trans and self.trans.restart) or false
    bridge.style = bridge.style or (self.trans and self.trans.style) or nil
    bridge.step, bridge.steps, bridge.fromBpm = 0, bridge.bars * self.steps, bpmBefore
    self.trans = bridge
    s = 0
  elseif restart then
    s, self.fresh, snap = 0, true, true
    self.trans = nil
    self:glideFx(1)
  elseif outro then
    -- The closing bar: whatever still sounds lets go, and the tonic chord follows.
    self.synth:releaseAll()
    self.trans = { outro = true, steps = self.steps, step = 0, bars = 1, fromBpm = bpmBefore, fade = outro.fade,
      hold = max(0, tonumber(outro.hold) or 0), slow = clamp(tonumber(outro.slow) or 0.3, 0, 0.8) }
    s = 0
  elseif fanfare then
    -- A fanfare: the band drops what it was playing and plays the phrase.
    -- What a bridge it interrupts was leading to still happens afterwards.
    local def, old = fanfare.def, self.trans
    local bars = self.composer:fanfare(def).length -- the seed may pick how many
    self.synth:releaseAll()
    self.trans = { fanfare = def, steps = bars * self.steps, step = 0, bars = bars, fromBpm = bpmBefore,
      fade = def.fade, style = old and old.style or nil,
      restart = (old and old.restart) or def.after == "restart" or false }
    s = 0
    self:emit({ type = "stinger", name = def.name })
  end

  -- A change of rhythm in mid-bar can leave the position beyond the new bar.
  if s >= self.steps then s = 0 end

  local trans = self.trans
  if trans and s == 0 and trans.step >= trans.steps then
    if trans.outro or (trans.fanfare and trans.fanfare.after == "stop") then
      -- The closing bar has been played: let it ring (for the fermata, if
      -- there is one) and fade.
      self.trans, self.ended, self.stepInBar = nil, true, 0
      if not self.stopping then
        if (trans.hold or 0) > 0 then
          self.holdLeft, self.holdFade = trans.hold * self.sr, trans.fade
        else
          self.stopping, self.fadeTarget = true, 0
          self.fadeInc = 1 / (max(trans.fade or 1.5, 0.005) * self.sr)
        end
      end
      return self:step()
    end
    -- The bridge is over: the new music starts on this downbeat, played by
    -- the new style if the bridge was leading to one.
    if trans.style and self.defs.styles[trans.style] then
      self:applyState({ style = trans.style }, trans.restart, true)
      self:glideFx(0.5)
    end
    if trans.fanfare and trans.restart then
      self.composer.sectionIndex, self.composer.bar = 0, 0 -- after = "restart": from the top
    end
    self.fresh = trans.restart
    self.trans, trans = nil, nil
  end

  local S = self.steps -- 16th notes in this bar

  -- Continuous parameters.
  local sr = self.sr
  local dt = self.stepSamples / sr
  if self.intensity ~= self.intensityTarget then
    local d = self.intensityRate * dt
    if d <= 0 or abs(self.intensityTarget - self.intensity) <= d then
      self.intensity = self.intensityTarget
    else
      self.intensity = self.intensity + ((self.intensityTarget > self.intensity) and d or -d)
    end
  end
  self.boost = self:pulseAt(s)
  local I = clamp(self.intensity + self.boost, 0, 1)
  -- A bridge builds from half the intensity up to all of it.
  if trans and trans.fanfare then
    -- A fanfare is played by everyone, whatever the intensity was.
    I = max(I, clamp(trans.fanfare.intensity or 0.8, 0, 1))
  elseif trans and not trans.outro then
    I = I * (0.5 + 0.5 * trans.step / trans.steps)
  end
  self.I = I
  if snap then
    -- A new piece starts at its own tempo and colour; only changes within a
    -- piece glide.
    self.bright, self.bpm = self.brightTarget, self:targetBpm()
  else
    local brightTarget = self.brightTarget - (self.leaving and 0.2 or 0)
    self.bright = self.bright + (brightTarget - self.bright) * 0.15
    if trans and trans.fanfare then
      -- A fanfare keeps the tempo, or slows down by the fraction it asks for.
      self.bpm = trans.fromBpm * (1 - clamp(trans.fanfare.slow or 0, 0, 0.8) * (trans.step + 1) / trans.steps)
    elseif trans and trans.outro then
      -- The closing bar slows down (ritardando), more and more towards its end.
      local p = (trans.step + 1) / trans.steps
      self.bpm = trans.fromBpm * (1 - (trans.slow or 0.3) * p * p)
    elseif trans then
      -- Move from the old tempo to the new one over the length of the bridge.
      local target = self:targetBpm(trans.style and self.defs.styles[trans.style])
      local p = (trans.step + 1) / trans.steps
      p = p * p * (3 - 2 * p)
      self.bpm = trans.fromBpm * (target / trans.fromBpm) ^ p
    else
      self.bpm = self.bpm + (self:targetBpm() - self.bpm) * 0.15
    end
    self:glideFx(0.2)
  end
  self.synth.brightness = 2 ^ ((self.bright - 0.5) * 3.6 + (I - 0.5) * 0.8)
  local spb = sr * 15 / self.bpm -- samples per 16th note

  if s == 0 then
    if trans then
      self.bar = self:transBar(trans, S)
      -- A fanfare or the closing bar stays in the lifted key; a bridge or
      -- intro leads into the music as written.
      if not (trans.fanfare or trans.outro) then self.lift = 0 end
    else
      if self.fresh then self.fresh = false else self.composer:advance() end
      self.bar = self.composer:getBar()
      self.lift = self:liftFor(self.bar)
    end
    self.barCount = self.barCount + 1
    self.delay:setTime(self.delayBeats * 60 / self.bpm)
    local bar, st = self.bar, self.state
    self:emit({ type = "bar", bar = self.barCount, letter = bar.letter, index = bar.index + 1,
      length = bar.length, chord = bar.chord + 1, bpm = self.bpm, intensity = I, lift = self.lift or 0,
      style = st.style, mood = st.mood, key = st.key, seed = st.seed, transition = trans ~= nil,
      rhythm = self.rhythm and self.rhythm.name or false, beats = S / 4,
      breakdown = bar.breakdown or false })
  elseif reconfigured then
    if trans then
      self.bar = self:transBar(trans, S)
    else
      self.bar = self.composer:getBar()
    end
  end
  if trans then trans.step = trans.step + 1 end
  if s % 4 == 0 then self:emit({ type = "beat", beat = s / 4 + 1, bar = self.barCount }) end
  -- Between bar events, report the intensity whenever it has moved (glides,
  -- pulses), so a display can follow it step by step.
  if s ~= 0 and abs(I - (self.reportedI or -1)) > 0.005 then
    self:emit({ type = "intensity", value = I })
  end
  self.reportedI = I

  -- Notes.
  local bar, synth, patches = self.bar, self.synth, self.defs.patches
  local mood, style = self.mood, self.style
  local tracks = style.tracks
  local velScale = (0.7 + 0.3 * I) * (mood.velocity or 1)
  local density, moodGate = mood.density or 1, mood.gate or 1

  -- Which tracks play is decided once per bar, so a layer comes in (or leaves)
  -- on a bar line and not in the middle of one. A bridge builds within its
  -- bars, so there the layers follow the intensity directly.
  local active = self.active
  local chosen = self.state.rhythm and true or false
  if s == 0 or trans or self.activeStyle ~= style then
    for ti, track in ipairs(tracks) do
      active[ti] = I >= fromOf(track, chosen) and I < (track.to or 2)
    end
    for ti = #tracks + 1, #active do active[ti] = nil end
    self.activeStyle, self.fill = style, nil
  elseif s == S - 4 then
    -- A layer is about to come in: announce it with a short fill on the
    -- style's drums.
    local entering = false
    for ti, track in ipairs(tracks) do
      if not active[ti] and I >= fromOf(track, chosen) and I < (track.to or 2) then entering = true end
    end
    if entering and mood.drums ~= false then
      for _, track in ipairs(tracks) do
        local kit = track.role == "drums" and track.kit
        local drum = kit and (kit.snare and "snare" or kit.hat and "hat")
        local over = self.instruments[style.name]
        local name = drum and (over and over[(track.name or track.role) .. "." .. drum] or kit[drum])
        if name and patches[name] then
          self.fill = { patch = patches[name], drum = drum, track = track,
            gain = (track.gain or 1) * (style.gain or 1) * (self.mix[track.name] or self.mix.drums or 1) }
          break
        end
      end
    end
  end
  local fill = self.fill
  if fill and s >= S - 4 and (fill.drum == "snare" or s % 2 == 0) then
    local vel = 0.3 + 0.12 * (s - (S - 4))
    synth:noteOn(fill.patch, 60, vel * velScale, spb, fill.gain, fill.track.pan)
    if self.noteEvents then
      self:emit({ type = "note", track = fill.track.name or fill.track.role, midi = 60,
        vel = vel, dur = spb / sr, drum = fill.drum })
    end
  end

  -- With note events on, the notes still to come in this bar are announced
  -- at its start (and again after a change within it), so a display can show
  -- them before they sound.
  if self.noteEvents and (s == 0 or reconfigured) then self:announce(s, S, I, spb, chosen) end

  -- Humanisation: notes land a little late and vary in strength, by an amount
  -- the style sets (0 = machine tight).
  local human = style.humanize or 0
  local swaps = self.instruments[style.name]
  for ti, track in ipairs(tracks) do
    local notes = bar.tracks[ti]
    local from = fromOf(track, chosen)
    if notes and active[ti] then
      local level, gain = 1, (track.gain or 1) * (style.gain or 1) * (self.mix[track.name] or self.mix[track.role] or 1)
      if from > 0 then
        level = (from < 1) and max(0, (I - from) / (1 - from)) or 1
        gain = gain * clamp((I - from) / 0.1, 0.3, 1) -- tracks ease in
      elseif track.layered then
        level = I -- always there; the intensity decides how much of it
      end
      level = level * density -- sparse moods drop embellishments, busy ones add them
      if self.leaving then level = level * 0.5 end
      local role = track.role
      local gate = (track.gate or 0.95) * ((role == "lead" or role == "harmony" or role == "arp" or role == "bass" or role == "voice") and moodGate or 1)
      -- A mood's detuning is for the sustained background only; a detuned
      -- melody just sounds out of tune.
      synth.detune = (role == "pad" or role == "drone") and (mood.detune or 1) or 1
      local late = human * ((role == "drums") and 0.006 or 0.014) * sr
      local tname = track.name or role
      local swap = swaps and swaps[tname]
      for i = 1, #notes do
        local n = notes[i]
        if n.step == s and n.lvl <= level then
          local patch
          if n.drum then
            patch = patches[swaps and swaps[tname .. "." .. n.drum] or n.patch]
          else
            patch = patches[swap or n.patch or track.patch]
          end
          if patch then
            local midi = n.deg and theory.degreeToMidi(self.tonic + (self.lift or 0), self.scale, n.deg) or 60
            local dur = n.dur * spb * gate
            -- Under a fermata the closing chord is held through it.
            if trans and trans.outro and (trans.hold or 0) > 0 then dur = dur + trans.hold * sr end
            local vel, wait = n.vel * velScale, 0
            if human > 0 then
              wait = self:rand() * late
              vel = vel * (1 + (self:rand() - 0.5) * 0.3 * human)
            end
            synth:noteOn(patch, midi, vel, dur, gain, track.pan, wait)
            if self.noteEvents then
              self:emit({ type = "note", track = track.name or track.role, midi = midi,
                vel = n.vel, dur = dur / sr, drum = n.drum })
            end
          end
        end
      end
    end
  end

  synth.detune = 1
  if stingers then
    for _, p in ipairs(stingers) do self:fireStinger(p.def, p.gain) end
  end

  local sw = self.swing
  local len = spb
  if sw ~= 0 then len = spb * ((s % 2 == 0) and (1 + sw) or (1 - sw)) end
  self.stepSamples = len
  self.nextStep = self.nextStep + len
  self.stepInBar = (s + 1) % S
end

-- Emit an "upcoming" event for every note of the bar from step `s` on, and
-- for every note of the bar after it, as far as can be told now (the layers
-- and intensity of this step; a change still to come can alter them):
-- { track, midi, drum, vel, dur, ahead = seconds from this step, bar, first =
-- true on the first note of a bar's batch }. A later batch for the same bar
-- replaces the earlier one.
function Engine:announce(s, S, I, spb, chosen)
  local sw = self.swing
  local function at(step) -- samples from the start of the bar to `step`
    return step * spb + ((sw ~= 0 and step % 2 == 1) and sw * spb or 0)
  end
  self:announceBar(self.bar, self.barCount, s, S, I, -at(s), self.lift, chosen, spb, false)
  -- The next bar, unless a bridge, intro, outro or fanfare is under way.
  if not self.trans and self.bar and not self.stopping then
    local c = self.composer
    local bar, sectionIndex, length = c.bar, c.sectionIndex, c.length
    c:advance()
    local ok, nextBar = pcall(c.getBar, c)
    local lift = self:liftFor(ok and nextBar)
    c.bar, c.sectionIndex, c.length = bar, sectionIndex, length
    if ok and nextBar then
      self:announceBar(nextBar, self.barCount + 1, 0, S, I, at(S) - at(s), lift, chosen, spb, true)
    end
  end
end

function Engine:announceBar(bar, barNo, s, S, I, offset, lift, chosen, spb, ahead)
  local style, mood, sr = self.style, self.mood, self.sr
  local sw, density, moodGate = self.swing, mood.density or 1, mood.gate or 1
  local first = true
  for ti, track in ipairs(style.tracks) do
    local notes = bar.tracks[ti]
    local from = fromOf(track, chosen)
    -- This bar: the layers that play it; the next: those the intensity calls for now.
    local on
    if ahead then on = I >= from and I < (track.to or 2) else on = self.active[ti] end
    if notes and on then
      local level = (from > 0 and from < 1) and max(0, (I - from) / (1 - from)) or 1
      if from <= 0 and track.layered then level = I end
      level = level * density * ((self.leaving and not ahead) and 0.5 or 1)
      local role = track.role
      local gate = (track.gate or 0.95) * ((role == "lead" or role == "harmony" or role == "arp" or role == "bass" or role == "voice") and moodGate or 1)
      for _, n in ipairs(notes) do
        if n.step >= s and n.step < S and n.lvl <= level then
          local step = n.step
          local when = step * spb + ((sw ~= 0 and step % 2 == 1) and sw * spb or 0)
          self:emit({ type = "upcoming", track = track.name or role, bar = barNo, first = first,
            midi = n.deg and theory.degreeToMidi(self.tonic + (lift or 0), self.scale, n.deg) or 60,
            drum = n.drum, vel = n.vel, dur = n.dur * spb * gate / sr, ahead = (when + offset) / sr })
          first = false
        end
      end
    end
  end
  if first then -- nothing to come: still clear what an earlier batch said
    self:emit({ type = "upcoming", bar = barNo, first = true, clear = true })
  end
end

-- Render `frames` stereo frames into `out` (int16_t*, interleaved).
function Engine:render(out, frames)
  -- Stopped, but an auditioned sound may still be ringing (see Engine:audition).
  local loose = not self.playing
  if loose and self.clock >= (self.looseUntil or 0) then
    ffi.fill(out, frames * 4)
    self.idle = true
    return
  end
  local L, R, D, V = self.L, self.R, self.D, self.V
  local done = 0
  while done < frames do
    local n = min(frames - done, CHUNK)
    if not loose then
      local untilStep = floor(self.nextStep - self.clock)
      if untilStep <= 0 then
        self:step()
        untilStep = max(1, floor(self.nextStep - self.clock))
      end
      if n > untilStep then n = untilStep end
    end

    ffi.fill(L, n * 8)
    ffi.fill(R, n * 8)
    ffi.fill(D, n * 8)
    ffi.fill(V, n * 8)
    self.synth:render(L, R, D, V, n)
    self.delay:process(D, L, R, n)
    self.reverb:process(V, L, R, n)

    local gain, volume = self.gain, self.volume
    local fade, fadeTarget, fadeInc = self.fade, self.fadeTarget, self.fadeInc
    if loose then fade, fadeTarget = 1, 1 end
    local o = done * 2
    for i = 0, n - 1 do
      if fade < fadeTarget then
        fade = fade + fadeInc
        if fade > fadeTarget then fade = fadeTarget end
      elseif fade > fadeTarget then
        fade = fade - fadeInc
        if fade < fadeTarget then fade = fadeTarget end
      end
      gain = gain + (volume - gain) * 0.001
      local g = gain * fade
      -- Soft clip: linear when quiet, saturating smoothly to +-1.
      local l, r = L[i] * g, R[i] * g
      if l > 1.5 then l = 1.5 elseif l < -1.5 then l = -1.5 end
      if r > 1.5 then r = 1.5 elseif r < -1.5 then r = -1.5 end
      out[o] = (l - l * l * l * 0.148148) * 32767
      out[o + 1] = (r - r * r * r * 0.148148) * 32767
      o = o + 2
    end
    self.gain = gain
    if not loose then self.fade = fade end
    self.clock = self.clock + n
    done = done + n

    if not loose and self.stopping and fade <= 0 then
      self.playing, self.stopping = false, false
      self.synth:clear()
      self.delay:clear()
      self.reverb:clear()
      self.pending = {}
      self.trans, self.leaving, self.ended, self.fill, self.holdLeft = nil, false, false, nil, nil
      ffi.fill(out + done * 2, (frames - done) * 4)
      self.idle = true
      self:emit({ type = "stopped" })
      return
    end
  end
end

return Engine
