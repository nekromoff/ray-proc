--[[ rayproc - procedural, adaptive background music for LÖVE 11.x

  local music = require("rayproc")

  music.defineArea("village", { style = "chill", mood = "happy", key = "G", seed = 7, intensity = 0.4 })
  music.defineArea("cave", { style = "ambient", mood = "mysterious", key = "C#", seed = 3 })

  music.play("village")            -- start
  music.setArea("cave")            -- change screen: a one-bar bridge leads into its theme
  music.setMood("dark")            -- same area and tune, new harmony and feel, after a bridge
  music.setIntensity(0.9, 3)       -- bring in more layers over 3 seconds
  music.trigger("success")         -- one-shot phrase, in key, for a game event
  music.pulse(0.3, 4)              -- brief swell of intensity

  function love.update(dt) music.update() end    -- required once per frame
  function love.quit() music.quit() end

  Music is described by five independent things:
    style      who plays: instruments, sound  (ambient, chill, synth, chiptune,
                                               orchestral, acoustic, darksynth)
    rhythm     how it moves: meter, bpm,      (waltz, tango, march, bossa, float,
               bass / chord / drum patterns    laidback, dance, rock; each style
                                               has one of its own by default)
    mood       what is played: scale,         (calm, happy, sad, mysterious,
               harmony, melody, colour         dark, heroic, action)
    intensity  0..1: how many layers play and how busy they are
    seed       which tune - the same seed always gives the same music
  plus a key. An area is just a named bundle of those.
]]
local base = (...):gsub("%.init$", "")
local ffi = require("ffi")
local presets = require(base .. ".presets")
local theory = require(base .. ".theory")
local util = require(base .. ".util")
local pattern = require(base .. ".pattern")
local Engine = require(base .. ".engine")
local loadDir = require(base .. ".loader")

local music = {
  _VERSION = "0.1.0",
  -- Updated by music.update() at every bar: bar, letter (section; ">" during
  -- a bridge), index, length, chord, bpm, intensity, style, rhythm (the one
  -- in use), beats (per bar), mood, key, seed, transition (true during a
  -- bridge, intro, outro or fanfare), breakdown (true in a section where the
  -- drums sit out), beat, area. `intensity` also follows every step in between
  -- (glides, pulses).
  status = { playing = false },
  -- Optional callbacks, called from music.update(). They follow the audio
  -- being generated, which is one buffer queue (~0.1 s) ahead of the speakers.
  onBar = nil,   -- function(status)
  onBeat = nil,  -- function(beat, bar)
  onNote = nil,  -- function(note)  needs init{ noteEvents = true }
  -- function(note) for each note before it is played: at the start of every
  -- bar, its notes and those of the next bar (and again after a change within
  -- it), with note.ahead = seconds until it sounds; note.first marks the first
  -- of a batch, which replaces what an earlier batch for the same note.bar
  -- said (a batch with nothing in it has just note.clear). Needs noteEvents.
  onUpcoming = nil,
  onError = nil, -- function(message)  default prints a warning
  -- How a change of area, style, rhythm, mood, key or seed moves to the new music
  -- unless told otherwise:
  -- "bridge" (the band that is playing leads into the new key and tempo; a
  -- new style enters when the bridge is done)
  -- or "cut" (switch on the bar line), and how many bars a bridge lasts (1..4).
  transition = "bridge",
  transitionBars = 1,
  -- Bars of intro that music.play puts before a piece (0 = none).
  introBars = 1,
  mix = {}, -- what music.setMix has set
  -- What music.setInstrument has set: per style, track name (or
  -- "track.drum") = patch.
  instruments = {},
}

local defs = util.loadDefs(presets) -- main-thread copy, for validation and listing
local areas = {}
-- What was last asked for (not what a bridge or glide is passing through):
-- this is what music.export() writes down.
local wanted = util.deepcopy(Engine.DEFAULTS)
local FIELDS = { "style", "rhythm", "mood", "key", "seed", "bpm", "intensity" }

local function remember(state)
  for _, k in ipairs(FIELDS) do
    if state[k] ~= nil then wanted[k] = state[k] end
  end
end
local opts, thread, commands, events -- threaded mode
local engine, source, data, samples  -- main-thread mode
local paused = false

local function send(cmd)
  if not opts then music.init() end
  if thread then commands:push(cmd) else engine:command(cmd) end
end

local function check(state)
  local err = Engine.validate(defs, state)
  if err then error("rayproc: " .. err, 3) end
end

-- options (all optional):
--   threaded    run the engine in its own thread (default true)
--   sampleRate  default 44100
--   bufferSize  frames per buffer (default 1024); buffers (default 4) are
--               queued ahead, so latency is about bufferSize * buffers frames
--   volume      master volume (default 0.8)
--   noteEvents  report every note through music.onNote (default false)
--   maxVoices   polyphony limit (default 64)
function music.init(options)
  if opts then return music end
  options = options or {}
  opts = {
    sampleRate = options.sampleRate or 44100,
    bufferSize = options.bufferSize or 1024,
    buffers = options.buffers or 4,
    volume = options.volume or 0.8,
    noteEvents = options.noteEvents or false,
    maxVoices = options.maxVoices or 64,
  }
  if options.threaded ~= false then
    commands, events = love.thread.newChannel(), love.thread.newChannel()
    thread = love.thread.newThread(base:gsub("%.", "/") .. "/thread.lua")
    thread:start(base, commands, events, opts)
  else
    engine = Engine.new(opts)
    source = love.audio.newQueueableSource(opts.sampleRate, 16, 2, opts.buffers)
    data = love.sound.newSoundData(opts.bufferSize, opts.sampleRate, 16, 2)
    samples = ffi.cast("int16_t*", data:getFFIPointer())
  end
  return music
end

local function handle(e)
  local status = music.status
  if e.type == "bar" then
    for k, v in pairs(e) do
      if k ~= "type" then status[k] = v end
    end
    status.playing = true
    if music.onBar then music.onBar(status) end
  elseif e.type == "intensity" then
    status.intensity = e.value
  elseif e.type == "beat" then
    status.beat = e.beat
    if music.onBeat then music.onBeat(e.beat, e.bar) end
  elseif e.type == "note" then
    if music.onNote then music.onNote(e) end
  elseif e.type == "upcoming" then
    if music.onUpcoming then music.onUpcoming(e) end
  elseif e.type == "stopped" then
    status.playing = false
  elseif e.type == "error" then
    if music.onError then music.onError(e.message) else print("rayproc: " .. e.message) end
  end
end

-- Call once per frame.
function music.update()
  if not opts then return end
  if thread then
    local err = thread:getError()
    if err then
      thread = nil
      error("rayproc audio thread failed: " .. err)
    end
    local e = events:pop()
    while e do
      handle(e)
      e = events:pop()
    end
  else
    if not paused and not engine.idle then
      while source:getFreeBufferCount() > 0 do
        engine:render(samples, opts.bufferSize)
        source:queue(data)
      end
      if not source:isPlaying() then source:play() end
    end
    for _, e in ipairs(engine:drain()) do handle(e) end
  end
end

local function short(v)
  return (("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", ""))
end

-- The piece as one line of text, e.g.
--   "style=chill, rhythm=waltz, mood=happy, key=G, seed=7, intensity=0.5, mix=drums:0.6 lead:1.3,
--    instruments=keys:warmpad drums.kick:timpani"
-- Give it to music.play, music.set or music.parse to get the same music back.
-- Without an argument it describes what is playing (as last asked for, with
-- the balance from music.setMix and the style's instruments from
-- music.setInstrument); with a state table it writes that state down (its
-- `mix` and `instruments` fields, if any, too).
function music.export(state)
  local mix = state and state.mix or (not state and music.mix) or nil
  local swaps = state and state.instruments or (not state and music.instruments[wanted.style]) or nil
  state = state or wanted
  local parts = {}
  for _, k in ipairs(FIELDS) do
    local v = state[k]
    if v ~= nil and v ~= false then
      if k == "intensity" then v = short(v) end
      parts[#parts + 1] = k .. "=" .. tostring(v)
    end
  end
  if mix then
    local names, items = {}, {}
    for name, value in pairs(mix) do
      if math.abs(value - 1) > 0.005 then names[#names + 1] = name end
    end
    table.sort(names)
    for i, name in ipairs(names) do items[i] = name .. ":" .. short(mix[name]) end
    if #items > 0 then parts[#parts + 1] = "mix=" .. table.concat(items, " ") end
  end
  if swaps then
    local names, items = {}, {}
    for name, patch in pairs(swaps) do
      if patch then names[#names + 1] = name end
    end
    table.sort(names)
    for i, name in ipairs(names) do items[i] = name .. ":" .. swaps[name] end
    if #items > 0 then parts[#parts + 1] = "instruments=" .. table.concat(items, " ") end
  end
  return table.concat(parts, ", ")
end

-- The state table for a line written by music.export. Fields that are missing
-- stay out of the table (they keep their current value when it is played),
-- except that a piece without a rhythm or bpm means the style's own.
function music.parse(text)
  if type(text) ~= "string" then error("rayproc: expected a string from music.export", 2) end
  local state, found = { rhythm = false, bpm = false }, false
  for k, v in text:gmatch("([%a_]+)%s*=%s*([^,;\n]*)") do
    v = v:gsub("%s+$", "")
    if k == "style" or k == "mood" or k == "rhythm" then
      state[k], found = v, true
    elseif k == "key" or k == "seed" then
      state[k], found = tonumber(v) or v, true
    elseif k == "bpm" or k == "intensity" then
      local n = tonumber(v)
      if not n then error("rayproc: " .. k .. " must be a number in '" .. text .. "'", 2) end
      state[k], found = n, true
    elseif k == "mix" then
      -- "drums:0.6 lead:1.3": volume per role or track name
      state.mix = {}
      for item in v:gmatch("%S+") do
        local name, value = item:match("^([%w_]+):([%d%.]+)$")
        if not name or not tonumber(value) then
          error("rayproc: mix wants name:volume pairs, got '" .. item .. "' in '" .. text .. "'", 2)
        end
        state.mix[name] = tonumber(value)
      end
    elseif k == "instruments" then
      -- "keys:warmpad drums.kick:timpani": patch per track (or drum of a kit)
      state.instruments = {}
      for item in v:gmatch("%S+") do
        local name, patch = item:match("^([%w_%.]+):([%w_%-]+)$")
        if not name then
          error("rayproc: instruments wants track:patch pairs, got '" .. item .. "' in '" .. text .. "'", 2)
        end
        state.instruments[name] = patch
      end
    end
  end
  if not found then error("rayproc: nothing to play in '" .. text .. "'", 2) end
  local err = Engine.validate(defs, state)
  if err then error("rayproc: " .. err, 2) end
  if state.instruments then
    for name, patch in pairs(state.instruments) do
      if not defs.patches[patch] then error("rayproc: unknown patch '" .. patch .. "' in '" .. text .. "'", 2) end
    end
  end
  return state
end

-- A state may carry a balance (`mix`, as music.parse gives it) and
-- instruments: they go to music.setMix and music.setInstruments (for the
-- state's style), the rest to the engine.
local function takeMix(state)
  local mix, swaps = state.mix, state.instruments
  state.mix, state.instruments = nil, nil
  if mix then music.setMix(mix) end
  if swaps then
    -- The piece's instruments, all of them: what it does not name is the style's own.
    local style = state.style or wanted.style
    local values = {}
    for name in pairs(music.instruments[style] or {}) do values[name] = false end
    for name, patch in pairs(swaps) do values[name] = patch end
    music.setInstruments(values, style)
  end
end

local function resolve(what)
  if type(what) == "string" then
    local area = areas[what]
    if area then return util.deepcopy(area), what end
    -- Not an area: a line from music.export?
    if what:find("=", 1, true) then
      local ok, state = pcall(music.parse, what)
      if not ok then error(state, 3) end
      return state, nil
    end
    error("rayproc: unknown area '" .. what .. "'", 3)
  end
  return util.deepcopy(what or {}), nil
end

-- Start (or restart) music now. `what` is an area name, a line from
-- music.export, or a state table
-- { style =, rhythm =, mood =, key =, seed =, intensity =, bpm = }; missing fields
-- keep their current value. options: fade (seconds to fade in), intro (bars
-- of intro before the piece; default music.introBars, false or 0 for none).
function music.play(what, options)
  local state, area = resolve(what)
  check(state)
  takeMix(state)
  remember(state)
  music.status.area = area
  local intro = options and options.intro
  if intro == nil then intro = music.introBars end
  send({ op = "play", state = state, fade = options and options.fade, intro = tonumber(intro) or false })
end

local TRANSITIONS = { cut = true, bridge = true }

-- The transition and bridge length for a change; `default` is used when the
-- options do not name one.
local function transitionOf(options, default)
  local transition = options and options.transition or default
  if not TRANSITIONS[transition] then error("rayproc: unknown transition '" .. tostring(transition) .. "'", 3) end
  return transition, options and options.bars or music.transitionBars
end

-- Move to another area: after a bridge, its music starts from the top.
-- options: when = "bar" (default) | "beat" | "now" | "phrase" | "section";
-- transition = "bridge" | "cut" (default music.transition); bars = length of
-- the bridge (default music.transitionBars).
function music.setArea(name, options)
  local state, area = resolve(name)
  check(state)
  takeMix(state)
  local transition, bars = transitionOf(options, music.transition)
  remember(state)
  music.status.area = area
  send({ op = "set", state = state, restart = true, start = true, when = options and options.when,
    transition = transition, bars = bars })
end

-- Change part of the state while the music keeps its place.
-- options: when = "bar" (default) | "beat" | "now" | "phrase" (end of the
-- 4-bar phrase) | "section"; restart = true to begin the piece again;
-- transition = "bridge" | "cut"; bars = length of the bridge.
-- A change of style, rhythm, mood, key or seed uses music.transition (a bridge)
-- unless the options say otherwise; bpm and intensity alone glide and need none.
function music.set(state, options)
  check(state)
  state = util.deepcopy(state)
  takeMix(state)
  local musical = state.style ~= nil or state.rhythm ~= nil or state.mood ~= nil or state.key ~= nil
    or state.seed ~= nil
  local transition, bars = transitionOf(options, musical and music.transition or "cut")
  remember(state)
  send({ op = "set", state = util.deepcopy(state), when = options and options.when,
    restart = options and options.restart or false, transition = transition, bars = bars })
end

function music.setMood(name, options) music.set({ mood = name }, options) end
function music.setStyle(name, options) music.set({ style = name }, options) end
-- A rhythm name, or false to go back to the style's own rhythm.
function music.setRhythm(name, options) music.set({ rhythm = name or false }, options) end
-- The bridge into a new key sits on that key's dominant, the chord that
-- leads the ear into it.
function music.setKey(key, options) music.set({ key = key }, options) end
function music.setSeed(seed, options) music.set({ seed = seed }, options) end
-- Beats per minute, or false for the rhythm's own bpm (times the mood's tempo).
function music.setBPM(bpm, options) music.set({ bpm = bpm or false }, options) end

-- 0 (bare) .. 1 (everything), reached over `seconds` (default 2).
function music.setIntensity(value, seconds)
  wanted.intensity = math.max(0, math.min(1, value))
  send({ op = "intensity", value = value, time = seconds })
end

-- A temporary lift in intensity, over `seconds` (default 4), then back to
-- where it was. By default a swell: up over the first third, down over the
-- rest. options: beat = true throbs instead, strongest on every beat and
-- falling away before the next, fading out over `seconds`.
--   music.pulse(0.3, 4)                    -- swell
--   music.pulse(0.4, 3, { beat = true })   -- throb on the beat
function music.pulse(amount, seconds, options)
  send({ op = "pulse", amount = amount, time = seconds, beat = options and options.beat or false })
end

-- Play a stinger. options: when = "now" | "step" | "beat" | "bar" (defaults to
-- the stinger's own quantize setting), gain. Only sounds while music plays.
function music.trigger(name, options)
  if not defs.stingers[name] then error("rayproc: unknown stinger '" .. tostring(name) .. "'", 2) end
  send({ op = "trigger", name = name, when = options and options.when, gain = options and options.gain })
end

-- Stop the music. It first plays a closing bar (from the next bar line: the
-- tonic chord, slowing down) and then fades over `fadeSeconds` (default 1.5).
-- options: outro = false to skip the closing bar and fade at once;
-- hold = seconds to hold the last chord before the fade (a fermata, default 0);
-- slow = 0..0.8, how much the closing bar slows down (default 0.3).
--   music.stop(3, { hold = 2, slow = 0.5 })   -- broaden, hold, then fade
function music.stop(fadeSeconds, options)
  music.status.playing = false
  send({ op = "stop", fade = fadeSeconds, outro = not (options and options.outro == false),
    hold = options and options.hold, slow = options and options.slow })
end

function music.pause()
  if not opts or paused then return end
  paused = true
  if thread then commands:push({ op = "pause" }) else source:pause() end
end

function music.resume()
  if not opts or not paused then return end
  paused = false
  if thread then commands:push({ op = "resume" }) end
end

-- Hear one instrument (patch) on its own: what = "note" (default), "scale"
-- (up an octave) or "chord". Works with or without music playing; while it
-- plays, the notes are in its key. options: octave (default 0, around
-- middle C), gain.
function music.audition(patch, what, options)
  if not defs.patches[patch] then error("rayproc: unknown patch '" .. tostring(patch) .. "'", 2) end
  send({ op = "audition", patch = patch, what = what or "note",
    octave = options and options.octave, gain = options and options.gain })
end

function music.setVolume(volume)
  send({ op = "volume", value = volume })
end

-- The balance between the voices. Give a role (pad, drone, bass, arp, lead,
-- harmony, sparkle, drums) or a track name and a volume, or a table of them;
-- 1 is the style's own level, 0 silences. A track name wins over its role.
--   music.setMix("drums", 0.6)
--   music.setMix({ lead = 1.3, harmony = 1.3, drums = 0.7 })
-- The balance stays when style, rhythm or mood change. music.mix holds what
-- was set.
function music.setMix(what, volume)
  local values = (type(what) == "table") and util.deepcopy(what) or { [what] = volume }
  for name, value in pairs(values) do
    if type(name) ~= "string" or type(value) ~= "number" then
      error("rayproc: setMix needs a role or track name and a number", 2)
    end
    music.mix[name] = math.max(0, value)
  end
  send({ op = "mix", values = values })
end

-- The tracks of a style (default: the one asked for last), in order:
-- { name =, role =, patch = (its own), kit = { kick =, snare =, ... } (drums),
-- instrument = (what plays now: patch, or for drums the kit with swaps) }.
function music.tracks(style)
  style = style or wanted.style
  local def = defs.styles[style]
  if not def then error("rayproc: unknown style '" .. tostring(style) .. "'", 2) end
  local swaps = music.instruments[style] or {}
  local out = {}
  for i, track in ipairs(def.tracks) do
    local name = track.name or track.role
    local t = { name = name, role = track.role, patch = track.patch, kit = util.deepcopy(track.kit) }
    if track.kit then
      t.instrument = {}
      for drum, patch in pairs(track.kit) do t.instrument[drum] = swaps[name .. "." .. drum] or patch end
    else
      t.instrument = swaps[name] or track.patch
    end
    out[i] = t
  end
  return out
end

-- Play a track of a style on another instrument (patch). `track` is the
-- track's name, or "name.drum" for one drum of a kit ("drums.kick"); patch
-- false goes back to the style's own. `style` defaults to the one asked for
-- last. Heard from the next note; kept per style (music.instruments) and
-- written down by music.export.
--   music.setInstrument("keys", "warmpad")
--   music.setInstrument("drums.snare", "rim", "synth")
function music.setInstrument(track, patch, style)
  music.setInstruments({ [track] = patch or false }, style)
end

-- Several at once: { keys = "warmpad", ["drums.kick"] = "timpani" }, or
-- false to give the style all its own instruments back.
function music.setInstruments(values, style)
  style = style or wanted.style
  local def = defs.styles[style]
  if not def then error("rayproc: unknown style '" .. tostring(style) .. "'", 2) end
  local own = music.instruments[style] or {}
  if values == false then
    values = {}
    for name in pairs(own) do values[name] = false end
  else
    values = util.deepcopy(values)
  end
  for name, patch in pairs(values) do
    local tname, drum = tostring(name):match("^([^%.]+)%.?(.*)$")
    local found
    for _, track in ipairs(def.tracks) do
      if (track.name or track.role) == tname and (drum == "") == (track.kit == nil) then found = track end
    end
    if not found then error("rayproc: style '" .. style .. "' has no track '" .. tostring(name) .. "'", 2) end
    if patch and not defs.patches[patch] then error("rayproc: unknown patch '" .. tostring(patch) .. "'", 2) end
    local default = (drum ~= "") and found.kit[drum] or found.patch
    own[name] = (patch and patch ~= default) and patch or nil
    values[name] = own[name] or false
  end
  music.instruments[style] = next(own) and own or nil
  send({ op = "instruments", style = style, values = values })
end

-- Definitions. See presets.lua for the fields of each kind.
local function define(kind, name, def)
  def = util.deepcopy(def)
  def.name = name
  defs[kind][name] = def
  send({ op = "define", kind = kind, name = name, def = util.deepcopy(def) })
end

function music.definePatch(name, def) define("patches", name, def) end
function music.defineStyle(name, def) define("styles", name, def) end
-- A rhythm can be written as strings, one character per 16th note:
--   music.defineRhythm("polka", { meter = "2/4", bpm = 126,
--     bass = "1_.. f_..", chords = ".. x_ .. x_",
--     kick = "x... x...", snare = "..x. ..x.", hat = "x." })
-- See pattern.lua for the notation and presets.lua for all the fields.
function music.defineRhythm(name, def)
  local ok, normal = pcall(pattern.normalize, def)
  if not ok then error("rayproc: rhythm '" .. tostring(name) .. "': " .. tostring(normal), 2) end
  define("rhythms", name, normal)
end
function music.defineMood(name, def) define("moods", name, def) end
function music.defineStinger(name, def) define("stingers", name, def) end

-- Read the definition folders (instruments/, rhythms/, moods/, styles/,
-- stingers/) again and apply what changed: edit a file, call this, hear it.
-- What is playing changes from the next bar; a new instrument sound at once.
-- Files that did not change are left alone, files that are gone are kept,
-- and a file with a mistake is skipped.
-- Returns true, or false and a list of error messages (also reported through
-- music.onError).
local FOLDERS = { { "patches", "instruments" }, { "rhythms", "rhythms" }, { "moods", "moods" },
  { "styles", "styles" }, { "stingers", "stingers" } }
function music.reload()
  local errors = {}
  for _, f in ipairs(FOLDERS) do
    local kind, folder = f[1], f[2]
    local found, errs = loadDir(base, folder, true)
    for _, e in ipairs(errs) do errors[#errors + 1] = e end
    local names = {}
    for name in pairs(found) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local def = found[name]
      if kind == "rhythms" then
        local ok, normal = pcall(pattern.normalize, def)
        if ok then def = normal else
          errors[#errors + 1] = "rhythms/" .. name .. ".lua: " .. tostring(normal)
          def = nil
        end
      end
      -- Only what changed: redefining what is playing rebuilds it at the
      -- next bar, which cuts the notes that are sounding.
      if def and not util.equal(def, defs[kind][name], "name") then define(kind, name, def) end
    end
  end
  for _, e in ipairs(errors) do handle({ type = "error", message = e }) end
  return #errors == 0, errors
end

function music.defineArea(name, state)
  check(state)
  areas[name] = util.deepcopy(state)
end

-- Sorted names of what is defined: "styles", "rhythms", "moods", "stingers", "patches",
-- "areas" or "scales".
function music.list(kind)
  local source = (kind == "areas") and areas or (kind == "scales") and theory.scales or defs[kind]
  local names = {}
  for name in pairs(source or {}) do names[#names + 1] = name end
  table.sort(names)
  return names
end

-- A standalone engine for offline rendering or custom audio back ends.
function music.newEngine(options)
  return Engine.new(options)
end

-- Stop the audio thread. Call from love.quit.
function music.quit()
  if thread then
    commands:push({ op = "quit" })
    thread:wait()
    thread = nil
  elseif source then
    source:stop()
  end
  opts, engine, source = nil, nil, nil
  music.status.playing = false
end

return music
