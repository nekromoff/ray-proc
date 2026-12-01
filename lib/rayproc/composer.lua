-- The composer decides WHAT is played. It writes whole sections (a chord loop,
-- typically 4 or 8 bars) for every track of a style, in degree space, and
-- caches them by section letter so that "A" is recognisably the same each time
-- the form comes back to it. Everything is a pure function of (seed, style,
-- mood), so a game area with a fixed seed has a recognisable theme.
--
-- The theme itself - the rhythm and contour of the melody, the bass groove,
-- the drum pattern, the arpeggio shape - comes from the seed alone (the
-- `theme` generator passed to each part). Mood and style only decide how it is
-- read: scale, harmony, register, density, sound. So a change of mood or style
-- re-colours the same tune instead of replacing it.
--
-- A section is also written with an ending (how it hands over to what comes
-- next) and, on repeats, as a variation of itself. See Composer:place.
--
-- A note is { step, dur, deg | patch, vel, lvl }:
--   step, dur  in 16th notes within the bar (ctx.steps per bar: 16 in 4/4,
--              12 in 3/4 - the rhythm decides)
--   deg        scale degree (pitched tracks); drums carry a patch name instead
--   lvl        0..1 - the track intensity at which the note starts to play.
--              Core notes are 0, embellishments are higher, so one written
--              part thins out or fills in as intensity moves.
local base = (...):match("^(.*)%.[^%.]+$")
local RNG = require(base .. ".rng")
local theory = require(base .. ".theory")
local melody = require(base .. ".melody")
local Voices = require(base .. ".voices")
local floor, min, max = math.floor, math.min, math.max

local Composer = {}
Composer.__index = Composer

local gen = {}
local standIn
local kinds = {} -- what a letter of the form can be: see Composer:write
local DOMINANT = 4 -- degree class of the chord on the fifth step

-- Chord tones as degree classes 0..6, sorted: a close voicing inside one
-- octave, which also gives smooth voice leading between chords for free.
local function voicing(root, size, added, ctx)
  local tones, seen = {}, {}
  for k = 0, size - 1 do
    local t = (root + 2 * k) % 7
    tones[#tones + 1], seen[t] = t, true
  end
  local scale = ctx and ctx.scale
  local function semitoneAbove(t) -- is the next scale step a semitone up?
    return (scale[(t + 1) % 7 + 1] - scale[t + 1]) % 12 == 1
  end
  if scale and size > 3 then
    -- A major 7th chord can end up with its 7th right under its root. Lift
    -- the 7th an octave so the pair is a wide 7th, not a semitone rub.
    for i, t in ipairs(tones) do
      if t < 6 and seen[t + 1] and semitoneAbove(t) then tones[i] = t + 7 end
    end
  end
  -- Colour tones from the mood (a 9th, a cluster second ...). Unless the mood
  -- asks for dissonance, one that would sit a semitone from a chord tone is
  -- left out.
  for _, a in ipairs(added or {}) do
    local t = (root + a) % 7
    local rub = scale and not ctx.dissonant
      and ((seen[(t + 1) % 7] and semitoneAbove(t)) or (seen[(t - 1) % 7] and semitoneAbove((t - 1) % 7)))
    if not seen[t] and not rub then tones[#tones + 1], seen[t] = t, true end
  end
  table.sort(tones)
  return tones
end

-- Bass root for a chord, folded so the line stays within a seventh.
local function bassRoot(chord, base7)
  local r = chord % 7
  if r > 4 then r = r - 7 end
  return base7 + r
end

------------------------------------------------------------------------------
-- How a chord track plays: "hold", "stab" or the rhythm's list of hits.
local function compOf(track, ctx)
  if track.held then return "hold" end
  return ctx.comp or (track.rhythm == "stab" and "stab") or "hold"
end

-- The hits of a rhythm's chord pattern ({ step, length, velocity, level })
-- that fit in a bar of S steps.
local function compHits(comp, S)
  local hits = {}
  for _, h in ipairs(comp) do
    if h[1] < S then
      hits[#hits + 1] = { step = h[1], dur = min(h[2] or 2, S - h[1]), vel = h[3] or 0.75, lvl = h[4] or 0 }
    end
  end
  return hits
end

function gen.pad(sec, ti, track, rng, ctx, theme)
  local S = ctx.steps
  local size = track.voices or ctx.chordSize
  local base7 = ((track.octave or 0) + ctx.octave) * 7
  local comp = compOf(track, ctx)
  local stabs
  if type(comp) == "table" then
    stabs = compHits(comp, S)
  elseif comp == "stab" then
    stabs = {}
    local pattern = theory.euclid(theme:int(2, 4), S, 0)
    for s = 0, S - 1 do
      if pattern[s + 1] then
        stabs[#stabs + 1] = { step = s, lvl = (s == 0) and 0 or theme:range(0.1, 0.6) }
      end
    end
    for j, hit in ipairs(stabs) do
      hit.dur = min((stabs[j + 1] and stabs[j + 1].step or S) - hit.step, track.stabDur or 4)
      hit.vel = (hit.step == 0) and 0.85 or 0.65
    end
  end
  for _, bar in ipairs(sec.bars) do
    local notes = {}
    local tones = voicing(bar.chord, size, ctx.padAdd, ctx)
    if stabs then
      for _, hit in ipairs(stabs) do
        for _, t in ipairs(tones) do
          notes[#notes + 1] = { step = hit.step, dur = hit.dur, deg = base7 + t, vel = hit.vel, lvl = hit.lvl }
        end
      end
    elseif bar.chordStart then
      for _, t in ipairs(tones) do
        notes[#notes + 1] = { step = 0, dur = S * ctx.barsPerChord, deg = base7 + t, vel = 0.8, lvl = 0 }
      end
    end
    bar.tracks[ti] = notes
  end
end

function gen.drone(sec, ti, track, rng, ctx)
  local S = ctx.steps
  local base7 = (track.octave or -1) * 7
  local every = track.bars or 4
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    if (b - 1) % every == 0 then
      notes[1] = { step = 0, dur = S * every, deg = base7, vel = 0.8, lvl = 0 }
      if track.fifth ~= false and ctx.droneFifth then
        notes[2] = { step = 0, dur = S * every, deg = base7 + 4, vel = 0.55, lvl = 0 }
      end
    end
    bar.tracks[ti] = notes
  end
end

function gen.bass(sec, ti, track, rng, ctx, theme)
  local S = ctx.steps
  local base7 = (track.octave or -1) * 7
  local pattern = ctx.bass or track.pattern or "groove"
  local hits
  if pattern == "groove" then
    -- One rhythm for the whole section, so it reads as a groove.
    hits = {}
    local core = theory.euclid(theme:int(3, 5), S, 0)
    for s = 0, S - 1 do
      if core[s + 1] then
        local offset = 0
        if s > 0 and theme:chance(0.3) then offset = theme:chance(0.5) and 4 or 7 end
        hits[#hits + 1] = { step = s, offset = offset, lvl = (s == 0) and 0 or 0.15 }
      elseif s % 2 == 0 and theme:chance(0.25) then
        hits[#hits + 1] = { step = s, offset = theme:chance(0.5) and 7 or 0, lvl = theme:range(0.5, 0.95) }
      end
    end
  end
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    local root = ctx.pedal and base7 or bassRoot(bar.chord, base7) -- pedal: stay on the tonic
    if type(pattern) == "table" then
      -- The rhythm spells the bass line out: { step, length, offset, velocity, level }.
      for _, h in ipairs(pattern) do
        if h[1] < S then
          notes[#notes + 1] = { step = h[1], dur = min(h[2] or 2, S - h[1]), deg = root + (h[3] or 0),
            vel = h[4] or 0.85, lvl = h[5] or 0 }
        end
      end
    elseif pattern == "hold" then
      if bar.chordStart then
        notes[1] = { step = 0, dur = S * ctx.barsPerChord, deg = root, vel = 0.85, lvl = 0 }
      end
    elseif pattern == "pulse" then
      for s = 0, S - 2, 2 do
        notes[#notes + 1] = { step = s, dur = 2, deg = root + ((s % 8 == 6) and 7 or 0),
          vel = (s % 4 == 0) and 0.9 or 0.7,
          lvl = (s == 0) and 0 or (s == 8) and 0.1 or (s % 4 == 0) and 0.25 or 0.5 }
      end
    elseif pattern == "drive" then
      -- Relentless 16ths on the root, with an octave kick before each half bar.
      for s = 0, S - 1 do
        notes[#notes + 1] = { step = s, dur = 1, deg = root + ((s % 8 == 6) and 7 or 0),
          vel = (s % 4 == 0) and 0.95 or (s % 2 == 0) and 0.75 or 0.6,
          lvl = (s % 4 == 0) and 0 or (s % 2 == 0) and 0.15 or 0.45 }
      end
    else
      for j, hit in ipairs(hits) do
        local nextStep = hits[j + 1] and hits[j + 1].step or S
        notes[#notes + 1] = { step = hit.step, dur = min(nextStep - hit.step, 4), deg = root + hit.offset,
          vel = (hit.step % 4 == 0) and 0.9 or 0.75, lvl = hit.lvl }
      end
    end
    -- A moving bass walks into the next chord: its last eighth is the scale
    -- step next to the root it is heading for.
    local nextBar = sec.bars[b + 1]
    if pattern ~= "hold" and not ctx.pedal and nextBar and nextBar.chord ~= bar.chord then
      local target = bassRoot(nextBar.chord, base7)
      local at = S - 2
      local kept = {}
      for _, n in ipairs(notes) do
        if n.step < at then
          if n.step + n.dur > at then n.dur = at - n.step end
          kept[#kept + 1] = n
        end
      end
      kept[#kept + 1] = { step = at, dur = 2, deg = target + ((target > root) and -1 or 1), vel = 0.75, lvl = 0.3 }
      notes = kept
    end
    bar.tracks[ti] = notes
  end
end

local ARP_SKIP = { 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8 }

function gen.arp(sec, ti, track, rng, ctx, theme)
  local S = ctx.steps
  local base7 = ((track.octave or 1) + ctx.octave) * 7
  if type(ctx.comp) == "table" and ctx.arpChords then
    -- The rhythm has a chord pattern: the arpeggio instrument plays it, as
    -- short chords.
    local hits = compHits(ctx.comp, S)
    for _, bar in ipairs(sec.bars) do
      local notes = {}
      local tones = voicing(bar.chord, 3)
      for _, hit in ipairs(hits) do
        for _, t in ipairs(tones) do
          notes[#notes + 1] = { step = hit.step, dur = hit.dur, deg = base7 + t, vel = hit.vel * 0.9, lvl = hit.lvl }
        end
      end
      bar.tracks[ti] = notes
    end
    return
  end
  local rate = min(8, (track.rate or 2) * ctx.arpRate)
  local span = track.span or 2
  local mode = track.mode or theme:pick({ "up", "updown", "down", "skip" })
  for _, bar in ipairs(sec.bars) do
    local ladder = {}
    for o = 0, span - 1 do
      for _, t in ipairs(voicing(bar.chord, 3)) do ladder[#ladder + 1] = base7 + t + 7 * o end
    end
    local n = #ladder
    local seq = {}
    if mode == "down" then
      for i = n, 1, -1 do seq[#seq + 1] = ladder[i] end
    elseif mode == "updown" then
      for i = 1, n do seq[#seq + 1] = ladder[i] end
      for i = n - 1, 2, -1 do seq[#seq + 1] = ladder[i] end
    elseif mode == "skip" then
      for _, i in ipairs(ARP_SKIP) do
        if i <= n then seq[#seq + 1] = ladder[i] end
      end
    else
      seq = ladder
    end
    local notes = {}
    local i = 0
    for s = 0, S - 1, rate do
      notes[#notes + 1] = { step = s, dur = min(rate, S - s), deg = seq[i % #seq + 1],
        vel = (s % 4 == 0) and 0.9 or 0.7,
        lvl = (s % 4 == 0) and 0 or (s % 2 == 0) and 0.2 or 0.45 }
      i = i + 1
    end
    bar.tracks[ti] = notes
  end
end

------------------------------------------------------------------------------
-- Melody. A section's tune is built from two one-bar motifs (a rhythm plus a
-- contour of scale steps) laid out as  a  a'  b  cadence, re-fitted to each
-- bar's chord: strong beats land on chord tones, the rest move by step.
local moveWeights, makeTheme, pickMove = melody.moveWeights, melody.makeTheme, melody.pickMove
local readMotif, snapToAllowed = melody.readMotif, melody.snapToAllowed

function gen.lead(sec, ti, track, rng, ctx, theme)
  local S = ctx.steps
  local half = floor(S / 8) * 4 -- the second strong beat: 8 in 4/4, 4 in 3/4
  local density = min(0.85, (track.density or 0.5) * ctx.density)
  local sixteenths = track.sixteenths ~= false
  local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
  local lo, hi = center - 5, center + 6
  local weights = moveWeights(ctx.contour, ctx.leap)
  local motifs = makeTheme(theme)
  local motifA = readMotif(motifs[1], density, sixteenths, weights, S, half)
  local motifB = readMotif(motifs[2], density, sixteenths, weights, S, half)
  local restChance = min(0.8, (track.rest or 0) + ctx.rest)
  -- Falling melodies start their phrases high, rising ones start low.
  local phraseStart = center + ((ctx.contour < -0.2) and 2 or (ctx.contour > 0.2) and -1 or 0)
  local cur = phraseStart
  local barCount = #sec.bars
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    local pos = (b - 1) % 4
    local cadence = pos == 3 or b == barCount
    if pos == 0 then cur = phraseStart end
    -- Drawn for every bar, used or not, so the theme stays in step whatever
    -- the mood makes of it.
    local restDraw, varyDraw1, varyDraw2 = theme:float(), theme:float(), theme:float()
    if pos == 0 or cadence or restDraw >= restChance then
      local motif = (pos == 2) and motifB or motifA
      local count = #motif
      if cadence then
        -- Stop the phrase early and hold its last note.
        count = 1
        for j, m in ipairs(motif) do
          if m.step <= half then count = j end
        end
      end
      for j = 1, count do
        local m = motif[j]
        local move = m.move
        if pos == 1 and j > count - 2 then move = pickMove(weights, (j == count) and varyDraw2 or varyDraw1) end
        local deg = cur + move
        if deg > hi or deg < lo then deg = cur - move end
        deg = max(lo, min(hi, deg))
        local final = cadence and j == count
        if j == 1 or m.step == half or final then
          deg = theory.nearestChordTone(deg, bar.chord, 3)
        else
          deg = snapToAllowed(deg, ctx.melody, move >= 0 and 1 or -1)
        end
        if final and b == barCount and sec.ending == "cadence" then
          -- The form closes: the tune comes to rest on the tonic.
          deg = 7 * floor((deg + 3) / 7)
          if deg > hi then deg = deg - 7 elseif deg < lo then deg = deg + 7 end
        end
        local dur = ((j < count) and motif[j + 1].step or S) - m.step
        if not final then dur = min(dur, track.maxDur or 6) end
        notes[#notes + 1] = { step = m.step, dur = dur, deg = deg,
          vel = (m.step % 4 == 0) and 0.9 or 0.72,
          lvl = (j == 1 or m.step == half) and 0 or (m.step % 4 == 0) and 0.2 or m.lvl }
        cur = deg
      end
    end
    bar.tracks[ti] = notes
  end
end

-- A second voice under the melody: the same rhythm a third below, moved to a
-- chord tone wherever the melody itself rests on one. It reads the lead track,
-- so it is written after it (see Composer:write).
local function harmonize(lead, chord, track, ctx)
  local shift = 7 * (track.shift or 0)
  local notes = {}
  for _, n in ipairs(lead or {}) do
    local deg
    if n.lvl == 0 then
      deg = theory.nearestChordTone(n.deg - 2, chord, 3)
      if deg >= n.deg then deg = theory.nearestChordTone(n.deg - 3, chord, 3) end
      if deg >= n.deg then deg = n.deg - 2 end
    else
      deg = snapToAllowed(n.deg - 2, ctx.melody, -1)
    end
    notes[#notes + 1] = { step = n.step, dur = n.dur, deg = deg + shift, vel = n.vel * 0.8, lvl = max(n.lvl, 0.2) }
  end
  return notes
end

function gen.harmony(sec, ti, track, rng, ctx)
  local src = ctx.source[ti]
  for _, bar in ipairs(sec.bars) do
    bar.tracks[ti] = harmonize(src and bar.tracks[src], bar.chord, track, ctx)
  end
end

-- Counterpoint voices are written together, by the first of them (see
-- voices.lua). In an ordinary section they enter one after another with the
-- subject, over the section's chords.
local function writeVoices(sec, plan, ctx, rng)
  local lines = Voices.realise(plan, ctx, rng)
  for v, voice in ipairs(ctx.voices) do
    for b, bar in ipairs(sec.bars) do bar.tracks[voice.ti] = lines[v][b] or {} end
  end
  sec.voiced = true
end

function gen.voice(sec, ti, track, rng, ctx)
  if sec.voiced then return end
  local chords = {}
  for b, bar in ipairs(sec.bars) do chords[b] = bar.chord end
  writeVoices(sec, Voices.plans.loop(ctx.piece:material(), ctx, chords), ctx, rng)
end

-- Sparse, random high notes with long tails.
function gen.sparkle(sec, ti, track, rng, ctx)
  local base7 = ((track.octave or 2) + ctx.octave) * 7
  local density = (track.density or 0.12) * ctx.density
  for _, bar in ipairs(sec.bars) do
    local notes = {}
    local tones = voicing(bar.chord, 3)
    for s = 0, ctx.steps - 2, 2 do
      if rng:chance(density) then
        local deg = base7 + rng:pick(tones) + 7 * rng:int(0, 1)
        if rng:chance(0.3) then deg = snapToAllowed(deg + 1, ctx.melody, 1) end
        notes[#notes + 1] = { step = s, dur = rng:int(4, 10), deg = deg,
          vel = rng:range(0.35, 0.75), lvl = rng:range(0, 0.7) }
      end
    end
    bar.tracks[ti] = notes
  end
end

------------------------------------------------------------------------------
local DRUMS = { "kick", "snare", "hat", "openhat" }
local DRUM_VEL = { kick = 0.95, snare = 0.85, hat = 0.5, openhat = 0.6 }

function gen.drums(sec, ti, track, rng, ctx, theme)
  local S = ctx.steps
  local kit = track.kit or {}
  if ctx.drums == false then -- the mood has no drums
    for _, bar in ipairs(sec.bars) do bar.tracks[ti] = {} end
    return
  end
  local style = ctx.drums or track.pattern or "rock"
  local pattern
  local function add(step, drum, vel, lvl)
    if kit[drum] and step < S then pattern[#pattern + 1] = { step = step, dur = 1, patch = kit[drum], drum = drum, vel = vel, lvl = lvl } end
  end

  -- Two one-bar patterns with the same backbone and different decoration,
  -- played in turn, so a section is not one bar on a loop.
  local function build()
    pattern = {}
    if type(style) == "table" then
      -- The rhythm spells the pattern out: a step, or { step, velocity, level }.
      for _, drum in ipairs(DRUMS) do
        for _, hit in ipairs(style[drum] or {}) do
          if type(hit) == "table" then
            add(hit[1], drum, hit[2] or DRUM_VEL[drum], hit[3] or 0)
          else
            add(hit, drum, DRUM_VEL[drum], 0)
          end
        end
      end
      return pattern
    end
    if style == "four" then
      for s = 0, 12, 4 do add(s, "kick", 0.95, 0) end
      if theme:chance(0.4) then add(14, "kick", 0.7, theme:range(0.6, 0.9)) end
    elseif style == "rock" then
      add(0, "kick", 0.95, 0)
      add(8, "kick", 0.9, 0)
      for _, s in ipairs({ 6, 10, 11, 14, 3 }) do
        if theme:chance(0.3) then add(s, "kick", 0.75, theme:range(0.35, 0.9)) end
      end
    elseif style == "half" then
      add(0, "kick", 0.95, 0)
      for _, s in ipairs({ 10, 7, 14 }) do
        if theme:chance(0.4) then add(s, "kick", 0.7, theme:range(0.3, 0.8)) end
      end
    else -- "pulse": a slow heartbeat
      add(0, "kick", 0.9, 0)
      add(10, "kick", 0.6, 0.5)
    end

    if style == "half" then
      add(8, "snare", 0.85, 0)
    elseif style ~= "pulse" then
      add(4, "snare", 0.85, (style == "four") and 0.15 or 0)
      add(12, "snare", 0.9, (style == "four") and 0.15 or 0)
    end
    if style ~= "pulse" then
      for _, s in ipairs({ 7, 9, 15, 2 }) do
        if theme:chance(0.25) then add(s, "snare", 0.3, theme:range(0.6, 1)) end
      end
    end

    for s = 0, 15 do
      if s % 4 == 2 then add(s, "hat", 0.6, 0.05)
      elseif s % 4 == 0 then add(s, "hat", 0.45, 0.25)
      else add(s, "hat", 0.3, theme:range(0.65, 0.95)) end
    end
    if theme:chance(0.4) then add(14, "openhat", 0.6, 0.5) end
    return pattern
  end
  local patterns = { build(), build() }

  local barCount = #sec.bars
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    local fill = b == barCount and barCount >= 4 and style ~= "pulse" and kit.snare
      and not (type(style) == "table" and style.fill == false)
    for _, hit in ipairs(patterns[(b - 1) % 2 + 1]) do
      if not (fill and hit.step >= S - 4 and hit.drum ~= "kick") then notes[#notes + 1] = hit end
    end
    if fill then
      for s = S - 4, S - 1 do
        notes[#notes + 1] = { step = s, dur = 1, patch = kit.snare, drum = "snare",
          vel = 0.5 + (s - (S - 4)) * 0.15, lvl = (s % 2 == 0) and 0.3 or 0.6 }
      end
    end
    bar.tracks[ti] = notes
  end
end

------------------------------------------------------------------------------
-- Bridge: a short transition played before new music starts. Every track of
-- the band that is playing sits on the dominant of the incoming key and builds
-- towards the downbeat, so the change is heard as prepared rather than cut.
-- (The engine keeps the outgoing style for the bridge and switches after it.)
local bridge = {}

function bridge.pad(sec, ti, track, rng, ctx)
  local base7 = ((track.octave or 0) + ctx.octave) * 7
  local tones = voicing(DOMINANT, ctx.bridgeSize, nil, ctx)
  local S = ctx.steps
  local stab = compOf(track, ctx) ~= "hold"
  for b, bar in ipairs(sec.bars) do
    local last = b == sec.length
    local notes = {}
    for _, t in ipairs(tones) do
      notes[#notes + 1] = { step = 0, dur = (stab and last) and (S - 4) or S, deg = base7 + t,
        vel = last and 0.85 or 0.7, lvl = 0 }
      if stab and last then -- push into the downbeat
        notes[#notes + 1] = { step = S - 4, dur = 4, deg = base7 + t, vel = 0.9, lvl = 0.2 }
      end
    end
    bar.tracks[ti] = notes
  end
end

function bridge.drone(sec, ti, track, rng, ctx)
  local base7 = (track.octave or -1) * 7
  for b, bar in ipairs(sec.bars) do
    bar.tracks[ti] = (b == 1)
      and { { step = 0, dur = ctx.steps * sec.length, deg = base7 + DOMINANT, vel = 0.8, lvl = 0 } } or {}
  end
end

function bridge.bass(sec, ti, track, rng, ctx)
  local S = ctx.steps
  local base7 = (track.octave or -1) * 7
  local root = ctx.pedal and base7 or bassRoot(DOMINANT, base7)
  local pattern = ctx.bass or track.pattern or "groove"
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    if pattern == "hold" then
      notes[1] = { step = 0, dur = S, deg = root, vel = 0.85, lvl = 0 }
    elseif b == sec.length then
      for s = 0, S - 2, 2 do -- eighths that grow louder
        notes[#notes + 1] = { step = s, dur = 2, deg = root, vel = 0.6 + 0.35 * s / (S - 2),
          lvl = (s % 4 == 0) and 0 or 0.3 }
      end
    else
      for s = 0, S - 4, 4 do
        notes[#notes + 1] = { step = s, dur = 4, deg = root, vel = 0.75, lvl = (s == 0) and 0 or 0.2 }
      end
    end
    bar.tracks[ti] = notes
  end
end

function bridge.arp(sec, ti, track, rng, ctx)
  local base7 = ((track.octave or 1) + ctx.octave) * 7
  local rate = min(8, (track.rate or 2) * ctx.arpRate)
  local ladder = {}
  for o = 0, (track.span or 2) do
    for _, t in ipairs(voicing(DOMINANT, 3)) do ladder[#ladder + 1] = base7 + t + 7 * o end
  end
  local n, count = #ladder, floor(ctx.steps / rate)
  for b, bar in ipairs(sec.bars) do
    local last = b == sec.length
    local notes = {}
    for k = 0, count - 1 do
      -- The last bar climbs so that its final note is the top of the ladder.
      local i = last and (n - (count - 1 - k)) or (k + 1)
      local s = k * rate
      notes[#notes + 1] = { step = s, dur = rate, deg = ladder[(i - 1) % n + 1],
        vel = last and (0.55 + 0.4 * k / max(count - 1, 1)) or 0.6,
        lvl = (s % 4 == 0) and 0 or (s % 2 == 0) and 0.2 or 0.45 }
    end
    bar.tracks[ti] = notes
  end
end

-- The melody waits, then leads into the first phrase of the new music.
function bridge.lead(sec, ti, track, rng, ctx)
  local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
  local falling = ctx.contour < -0.2
  local target = center + (falling and 2 or (ctx.contour > 0.2) and -1 or 0)
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    if b == sec.length then
      if track.sixteenths == false or ctx.density < 0.6 then
        notes[1] = { step = ctx.steps - 8, dur = 8, deg = theory.nearestChordTone(center, DOMINANT, 3), vel = 0.75, lvl = 0 }
      else
        for k = 0, 3 do -- a run of eighths, stepping towards where the tune begins
          local deg = target + (falling and (4 - k) or (k - 4))
          notes[#notes + 1] = { step = ctx.steps - 8 + 2 * k, dur = 2, deg = snapToAllowed(deg, ctx.melody, falling and -1 or 1),
            vel = 0.65 + 0.08 * k, lvl = (k % 2 == 0) and 0 or 0.25 }
        end
      end
    end
    bar.tracks[ti] = notes
  end
end

-- The second voice waits for the melody to begin.
function bridge.harmony(sec, ti)
  for _, bar in ipairs(sec.bars) do bar.tracks[ti] = {} end
end

-- Voices hold the dominant chord, the bass its root; the top one runs up
-- into the downbeat.
function bridge.voice(sec, ti, track, rng, ctx)
  local S = ctx.steps
  local v, nv = ctx.voiceRank[ti], #ctx.voices
  local voice = ctx.voices[v]
  local top, lowest = v == 1, v == nv and nv > 1
  local deg = lowest and (7 * floor((voice.center - DOMINANT) / 7 + 0.5) + DOMINANT)
    or theory.nearestChordTone(voice.center, DOMINANT, 3)
  for b, bar in ipairs(sec.bars) do
    local run = top and b == sec.length and S >= 12
    local notes = { { step = 0, dur = run and (S - 8) or S, deg = deg, vel = 0.7, lvl = (top or lowest) and 0 or 0.3 } }
    if run then
      for k = 0, 3 do
        notes[#notes + 1] = { step = S - 8 + 2 * k, dur = 2, deg = snapToAllowed(deg - 3 + k, ctx.melody, 1),
          vel = 0.65 + 0.08 * k, lvl = (k % 2 == 0) and 0 or 0.25 }
      end
    end
    bar.tracks[ti] = notes
  end
end

function bridge.sparkle(sec, ti, track, rng, ctx)
  local base7 = ((track.octave or 2) + ctx.octave) * 7
  local tones = voicing(DOMINANT, 3)
  for _, bar in ipairs(sec.bars) do
    bar.tracks[ti] = {
      { step = 0, dur = 12, deg = base7 + rng:pick(tones), vel = 0.6, lvl = 0 },
      { step = ctx.steps - 8, dur = 8, deg = base7 + rng:pick(tones) + 7, vel = 0.5, lvl = 0.4 },
    }
  end
end

local ROLL = { { 8, 0 }, { 10, 0.2 }, { 12, 0 }, { 13, 0.4 }, { 14, 0.1 }, { 15, 0.4 } }

function bridge.drums(sec, ti, track, rng, ctx)
  local kit = track.kit or {}
  local S = ctx.steps
  local shift = S - 16 -- patterns are written for 16 steps and end with the bar
  local style = ctx.drums or track.pattern or "rock"
  for b, bar in ipairs(sec.bars) do
    local notes = {}
    local function add(step, drum, vel, lvl)
      if kit[drum] then notes[#notes + 1] = { step = step, dur = 1, patch = kit[drum], drum = drum, vel = vel, lvl = lvl } end
    end
    local last = b == sec.length
    if ctx.drums == false then
      -- the mood has no drums
    elseif style == "pulse" then
      add(0, "kick", 0.9, 0)
      if last then
        for _, s in ipairs({ 8, 12, 14 }) do add(s + shift, "hat", 0.3 + 0.04 * (s - 8), 0.3) end
      end
    else
      for s = 0, S - 4, (style == "four") and 4 or 8 do add(s, "kick", 0.9, 0) end
      for s = 0, last and (S - 10) or (S - 2), 2 do add(s, "hat", 0.45, (s % 4 == 2) and 0.05 or 0.3) end
      if last then
        -- A roll that grows into the downbeat (on the hat if the kit has no snare).
        local drum = kit.snare and "snare" or "hat"
        for _, hit in ipairs(ROLL) do
          if style ~= "half" or hit[1] >= 12 then add(hit[1] + shift, drum, 0.4 + 0.078 * (hit[1] - 8), hit[2]) end
        end
      end
    end
    bar.tracks[ti] = notes
  end
end

------------------------------------------------------------------------------
-- The order in which the tracks of a style are written. A track that reads
-- another one comes after it: `after` names that track (or its role); a
-- harmony reads the melody unless it says otherwise. Returns the order, the
-- track each one reads, and each track's number among those of its role.
local function writeOrder(tracks, leadIndex)
  local source, order, roleIndex, count = {}, {}, {}, {}
  for ti, track in ipairs(tracks) do
    local role = tostring(track.role)
    count[role] = (count[role] or 0) + 1
    roleIndex[ti] = count[role]
    if track.after then
      for pass = 1, 2 do
        for tj, other in ipairs(tracks) do
          if not source[ti] and tj ~= ti and ((pass == 1 and other.name) or (pass == 2 and other.role)) == track.after then
            source[ti] = tj
          end
        end
      end
    elseif track.role == "harmony" then
      source[ti] = leadIndex or nil
    end
  end
  local done, left = {}, #tracks
  while left > 0 do
    local stuck = true
    for ti = 1, #tracks do
      if not done[ti] and (not source[ti] or done[source[ti]]) then
        done[ti], order[#order + 1], left, stuck = true, ti, left - 1, false
      end
    end
    if stuck then -- tracks that read each other: as they come
      for ti = 1, #tracks do
        if not done[ti] then done[ti], order[#order + 1], left = true, ti, left - 1 end
      end
    end
  end
  return order, source, roleIndex
end

function Composer.new()
  return setmetatable({ sections = {}, sectionIndex = 0, bar = 0, length = 1 }, Composer)
end

-- Set what to compose. With `restart` the piece begins again from the top;
-- without it the position in the form is kept (used for mood changes).
-- `rhythm` (optional) is the rhythm in use; `chosen` says that it was asked
-- for rather than being the style's default, which lets it overrule the mood.
function Composer:configure(style, mood, seed, restart, rhythm, chosen)
  self.style, self.mood, self.seed = style, mood, seed
  rhythm = rhythm or {}
  self.sections = {}
  self.form = RNG.new(seed, style.name, "form"):pick(style.forms or { "AABA" })
  local scale = theory.scales[mood.scale]
  local melody
  if mood.melody then
    melody = {}
    for _, d in ipairs(mood.melody) do melody[(d - 1) % 7] = true end
  end
  self.ctx = {
    chordSize = mood.chordSize or style.chordSize or 3,
    steps = max(4, min(32, floor(tonumber(rhythm.steps) or 16))), -- 16ths per bar
    barsPerChord = rhythm.barsPerChord or style.barsPerChord or 1,
    comp = rhythm.comp,
    arpChords = rhythm.arpChords ~= false,
    leadIndex = false, -- the melody track, for harmony voices (set below)
    melody = melody,
    density = mood.density or 1,
    contour = mood.contour or 0,
    leap = mood.leap or 1,
    rest = mood.rest or 0,
    octave = mood.octave or 0,
    register = mood.register or 0,
    arpRate = mood.arpRate or 1,
    padAdd = mood.padAdd,
    pedal = mood.pedal or false,
    scale = scale,
    dissonant = mood.dissonant or false,
    -- A drone's fifth grinds against a raised 4th or flat 6th a semitone away
    -- (lydian, minor, phrygian ...), so those scales get a bare tonic drone.
    droneFifth = scale[4] ~= 6 and scale[6] ~= 8,
    -- The bridge chord gets its 7th only where that makes a true dominant
    -- seventh (major third, minor seventh), the chord that pulls home.
    bridgeSize = ((scale[7] - scale[5]) % 12 == 4 and (scale[4] - scale[5]) % 12 == 10) and 4 or 3,
    bass = (chosen and rhythm.bass) or mood.bass or rhythm.bass,
    drums = (mood.drums ~= false) and ((chosen and rhythm.drums) or mood.drums or rhythm.drums),
  }
  for ti, track in ipairs(style.tracks) do
    if track.role == "lead" and not self.ctx.leadIndex then self.ctx.leadIndex = ti end
  end
  self.order, self.ctx.source, self.roleIndex = writeOrder(style.tracks, self.ctx.leadIndex)
  self.ctx.voices, self.ctx.voiceRank = Voices.of(style.tracks)
  self.ctx.piece = self
  -- Section A, B, C... each get a different progression from the mood.
  self.progOrder = {}
  for i = 1, #mood.progressions do self.progOrder[i] = i end
  RNG.new(seed, mood.name, "progressions"):shuffle(self.progOrder)
  if restart then self.sectionIndex, self.bar = 0, 0 end
end

function Composer:letter()
  local i = self.sectionIndex % #self.form + 1
  return self.form:sub(i, i)
end

-- Where the piece stands: the section letter, how that section must end and
-- which variation of it is due.
--   ending   "turn"     the next section is a different one: the last chord
--                       becomes the dominant, which leads into it
--            "cadence"  the form closes: dominant, then tonic, and the melody
--                       comes to rest on the tonic
--            "none"     the section simply repeats (also for pedal moods,
--                       whose point is never to resolve)
--   variant  0, 1, 2    how many times the letter has been heard, modulo 3;
--                       0 is the section as written
--   breakdown           true where the drums sit the section out
function Composer:place()
  local form, n = self.form, #self.form
  local pos = self.sectionIndex % n + 1
  local letter = form:sub(pos, pos)
  local ending = "none"
  if not self.ctx.pedal then
    if pos == n then
      ending = "cadence"
    elseif form:sub(pos + 1, pos + 1) ~= letter then
      ending = "turn"
    end
  end
  local perForm, before = 0, 0
  for i = 1, n do
    if form:sub(i, i) == letter then
      perForm = perForm + 1
      if i < pos then before = before + 1 end
    end
  end
  local plays = floor(self.sectionIndex / n) * perForm + before
  -- Every second time through the form, the section before the last one is a
  -- breakdown: the drums drop out and come back with the fill that ends it.
  local breakdown = n >= 3 and pos == n - 1 and floor(self.sectionIndex / n) % 2 == 1
  return letter, ending, plays % 3, breakdown
end

------------------------------------------------------------------------------
-- Variations. A repeat keeps every note of the section and decorates it.

-- Some longer melody notes give up their last eighth to a passing note that
-- leans towards the note that follows.
local function ornament(notes, rng, ctx)
  local out = {}
  for i, n in ipairs(notes) do
    local at = n.step + n.dur - 2
    if n.dur >= 4 and at <= ctx.steps - 2 and rng:chance(0.4) then
      local nextNote = notes[i + 1]
      local dir = (nextNote and nextNote.deg < n.deg) and -1 or 1
      out[#out + 1] = { step = n.step, dur = n.dur - 2, deg = n.deg, vel = n.vel, lvl = n.lvl }
      out[#out + 1] = { step = at, dur = 2, deg = snapToAllowed(n.deg + dir, ctx.melody, dir),
        vel = n.vel * 0.8, lvl = max(n.lvl, 0.35) }
    else
      out[#out + 1] = n
    end
  end
  return out
end

local function lifted(notes)
  local out = {}
  for i, n in ipairs(notes) do
    out[i] = { step = n.step, dur = n.dur, deg = n.deg + 7, vel = n.vel, lvl = n.lvl }
  end
  return out
end

-- A different fill for the last bar of a section that has one.
local FILLS = { { 10, 12, 14, 15 }, { 8, 9, 10, 11, 12, 13, 14, 15 } }

local function refill(notes, track, variant, ctx)
  local snare = track.kit and track.kit.snare
  local style = ctx.drums or track.pattern or "rock"
  -- Only where the section was written with a fill (see gen.drums).
  if not snare or ctx.drums == false or style == "pulse" or #notes == 0
      or (type(style) == "table" and style.fill == false) then
    return notes
  end
  local shift = ctx.steps - 16 -- fills are written for 16 steps and end with the bar
  local steps = FILLS[variant] or FILLS[1]
  local out = {}
  for _, n in ipairs(notes) do
    if n.step < steps[1] + shift or n.drum == "kick" then out[#out + 1] = n end
  end
  for i, step in ipairs(steps) do
    out[#out + 1] = { step = step + shift, dur = 1, patch = snare, drum = "snare",
      vel = 0.45 + 0.5 * i / #steps, lvl = (i % 2 == 1) and 0.3 or 0.6 }
  end
  return out
end

function Composer:vary(sec, letter, variant)
  local style, ctx = self.style, self.ctx
  local rng = RNG.new(self.seed, style.name, self.mood.name, letter, "variation", variant)
  local var = { length = sec.length, prog = sec.prog, ending = sec.ending, variant = variant, bars = {} }
  for b, bar in ipairs(sec.bars) do
    local tracks = {}
    for ti, track in ipairs(style.tracks) do
      local notes = bar.tracks[ti]
      if track.role == "lead" then
        notes = ornament(notes, rng, ctx)
        -- The second variation also takes the second half up an octave, where
        -- the melody is low enough to bear it.
        if variant == 2 and b > sec.length / 2 and (track.octave or 1) + ctx.octave <= 1 and ctx.register <= 0 then
          notes = lifted(notes)
        end
      elseif track.role == "drums" and b == sec.length and sec.length >= 4 then
        notes = refill(notes, track, variant, ctx)
      end
      tracks[ti] = notes
    end
    -- The second voice follows the melody as it is now.
    for ti, track in ipairs(style.tracks) do
      if track.role == "harmony" then
        local src = ctx.source[ti]
        tracks[ti] = harmonize(src and tracks[src], bar.chord, track, ctx)
      end
    end
    var.bars[b] = { chord = bar.chord, chordStart = bar.chordStart, letter = bar.letter,
      index = bar.index, length = bar.length, tracks = tracks, lift = bar.lift }
  end
  return var
end

-- A breakdown of a section: the drums are out until the fill in its last
-- bar, and the bass keeps only its main notes.
function Composer:thin(sec)
  local S = self.ctx.steps
  local out = { length = sec.length, prog = sec.prog, ending = sec.ending, breakdown = true, bars = {} }
  for b, bar in ipairs(sec.bars) do
    local tracks = {}
    for ti, track in ipairs(self.style.tracks) do
      local notes = bar.tracks[ti]
      if track.role == "drums" or track.role == "bass" then
        local kept = {}
        for _, n in ipairs(notes) do
          if track.role == "bass" then
            if n.lvl == 0 then kept[#kept + 1] = n end
          elseif b == sec.length and n.step >= S - 4 then
            kept[#kept + 1] = n
          end
        end
        notes = kept
      end
      tracks[ti] = notes
    end
    out.bars[b] = { chord = bar.chord, chordStart = bar.chordStart, letter = bar.letter,
      index = bar.index, length = bar.length, tracks = tracks, breakdown = true, lift = bar.lift }
  end
  return out
end

-- The section for a letter, written with the given ending ("none" by default),
-- as the given variation (0, as written, by default) and, if asked, as a
-- breakdown.
function Composer:section(letter, ending, variant, breakdown)
  local sec = self:varied(letter, ending, variant)
  if not breakdown or self:kindOf(letter) ~= "loop" then return sec end
  local thin = self.sections[sec]
  if not thin then
    thin = self:thin(sec)
    self.sections[sec] = thin
  end
  return thin
end

-- What a letter of the form is in this style: an entry of the style's
-- `sections` ({ kind = ..., ... }), or an ordinary chord loop.
function Composer:kindOf(letter)
  local defs = self.style.sections
  local def = type(defs) == "table" and defs[letter]
  local kind = type(def) == "table" and def.kind or "loop"
  -- Counterpoint needs voices to play it; without them the letter is a loop.
  if not kinds[kind] or (kind ~= "loop" and #self.ctx.voices == 0) then kind = "loop" end
  return kind, type(def) == "table" and def or {}
end

function Composer:varied(letter, ending, variant)
  ending, variant = ending or "none", variant or 0
  local key = letter .. ":" .. ending
  if self:kindOf(letter) ~= "loop" then
    -- A planned section is written anew for each time it comes round.
    key = key .. ":" .. variant
    local sec = self.sections[key]
    if not sec then
      sec = self:write(letter, ending, variant)
      self.sections[key] = sec
    end
    return sec
  end
  local sec = self.sections[key]
  if not sec then
    sec = self:write(letter, ending)
    self.sections[key] = sec
  end
  if variant == 0 then return sec end
  local variantKey = key .. ":" .. variant
  local var = self.sections[variantKey]
  if not var then
    var = self:vary(sec, letter, variant)
    self.sections[variantKey] = var
  end
  return var
end

-- The subject and what is made of it (see voices.lua), for this seed and mood.
function Composer:material()
  local mat = self.sections.material
  if not mat then
    mat = Voices.material(self.seed, self.style.subject, self.ctx)
    self.sections.material = mat
  end
  return mat
end

-- Write every track of a section whose bars have their chords, in the order
-- the tracks depend on each other; `skip` names a role that is already there.
function Composer:fill(sec, letter, skip)
  local style, mood, ctx = self.style, self.mood, self.ctx
  for _, ti in ipairs(self.order) do
    local track = style.tracks[ti]
    if track.role ~= skip then
      local make = gen[track.role]
      if not make then error("rayproc: unknown track role '" .. tostring(track.role) .. "'", 0) end
      make(sec, ti, track, RNG.new(self.seed, style.name, mood.name, letter, track.name or ti), ctx,
        RNG.new(self.seed, "theme", letter, track.role, self.roleIndex[ti]))
    end
  end
end

-- An ordinary section: a chord loop. The chords come from the mood, or from
-- the style's own entry for the letter ({ chords = { 1, 4, 5, 1 }, lift = 2 }).
function kinds.loop(self, letter, ending, def)
  local style, mood, ctx = self.style, self.mood, self.ctx
  local rng = RNG.new(self.seed, style.name, mood.name, letter)

  local n = letter:byte() - 64 -- A = 1, B = 2, ...
  local source = type(def.chords) == "table" and #def.chords > 0 and def.chords
    or mood.progressions[self.progOrder[(n - 1) % #self.progOrder + 1]]
  local prog = {}
  for i, degree in ipairs(source) do prog[i] = (degree - 1) % 7 end
  if n >= 3 and source ~= def.chords then
    -- Later sections substitute chords that share two tones with the original.
    for i = 2, #prog do
      if rng:chance(0.3) then prog[i] = (prog[i] + (rng:chance(0.5) and 2 or 5)) % 7 end
    end
  end
  if #prog >= 2 then
    if ending == "turn" then
      prog[#prog] = DOMINANT
    elseif ending == "cadence" then
      prog[#prog - 1], prog[#prog] = DOMINANT, 0
    end
  end

  local bpc = ctx.barsPerChord
  local sec = { length = #prog * bpc, bars = {}, prog = prog, ending = ending }
  for b = 1, sec.length do
    sec.bars[b] = { chord = prog[floor((b - 1) / bpc) + 1], chordStart = (b - 1) % bpc == 0,
      letter = letter, index = b - 1, length = sec.length, tracks = {}, lift = tonumber(def.lift) }
  end
  self:fill(sec, letter)
  return sec
end

-- A planned section: counterpoint. The plan (voices.lua) gives the chords,
-- one to a bar, and says which voice has the subject where; any other tracks
-- of the style play over those chords as they would in a loop.
local function planned(kind)
  kinds[kind] = function(self, letter, ending, def, variant)
    local ctx = self.ctx
    local rng = RNG.new(self.seed, self.style.name, self.mood.name, letter, "voices", variant)
    local lift = tonumber(def.lift) or 0
    if lift ~= 0 then
      -- In another key the voices keep their registers: what the lift raises
      -- them by, they are written lower.
      local down = floor(lift * 7 / 12 + 0.5)
      local voices = {}
      for v, voice in ipairs(ctx.voices) do
        voices[v] = { ti = voice.ti, center = voice.center - down, lo = voice.lo - down, hi = voice.hi - down }
      end
      ctx = setmetatable({ voices = voices }, { __index = ctx })
    end
    local plan = Voices.plans[kind](self:material(), ctx, def, ending, variant)
    local length = #plan.chords
    local sec = { length = length, bars = {}, prog = plan.chords, ending = ending, variant = variant }
    for b = 1, length do
      sec.bars[b] = { chord = plan.chords[b], chordStart = true, letter = letter, index = b - 1,
        length = length, tracks = {}, lift = tonumber(plan.lift) }
    end
    writeVoices(sec, plan, ctx, rng)
    self:fill(sec, letter, "voice")
    return sec
  end
end
for _, kind in ipairs({ "exposition", "entry", "episode", "stretto" }) do planned(kind) end

function Composer:write(letter, ending, variant)
  local kind, def = self:kindOf(letter)
  return kinds[kind](self, letter, ending, def, variant or 0)
end

-- A transition of `bars` bars into the configured music (see bridge above).
-- Its bars have the same shape as a section's, with letter ">".
function Composer:bridge(bars)
  local key = "bridge" .. bars
  local sec = self.sections[key]
  if sec then return sec end
  local style, mood, ctx = self.style, self.mood, self.ctx
  sec = { length = bars, bars = {}, prog = { DOMINANT } }
  for b = 1, bars do
    sec.bars[b] = { chord = DOMINANT, chordStart = b == 1, letter = ">", index = b - 1, length = bars, tracks = {} }
  end
  for ti, track in ipairs(style.tracks) do
    local make = bridge[track.role]
    if not make then error("rayproc: unknown track role '" .. tostring(track.role) .. "'", 0) end
    make(sec, ti, track, RNG.new(self.seed, style.name, mood.name, "bridge", track.name or ti), ctx)
  end
  self.sections[key] = sec
  return sec
end

-- An intro of `bars` bars before the piece begins: the accompaniment of the
-- first section without its melody, while the drums count in with a roll and
-- the melody plays a pickup into its first phrase. Its letter is "<".
function Composer:intro(bars)
  local key = "intro" .. bars
  local sec = self.sections[key]
  if sec then return sec end
  local S = self.ctx.steps
  local first = self:section(self.form:sub(1, 1))
  local leadIn = self:bridge(bars)
  sec = { length = bars, bars = {}, prog = {} }
  for b = 1, bars do
    local src = first.bars[(b - 1) % first.length + 1]
    local room = (bars - b + 1) * S -- steps left before the piece begins
    local tracks = {}
    for ti, track in ipairs(self.style.tracks) do
      local role = track.role
      if role == "voice" then
        -- Only the bass prepares the first entry.
        local rank = self.ctx.voiceRank[ti]
        tracks[ti] = (rank > 1 and rank == #self.ctx.voices) and leadIn.bars[b].tracks[ti] or {}
      elseif role == "lead" or role == "harmony" or role == "drums" then
        tracks[ti] = leadIn.bars[b].tracks[ti]
      else
        -- Notes that would ring into the piece are cut at its first downbeat.
        local notes = {}
        for i, n in ipairs(src.tracks[ti]) do
          if n.step + n.dur > room then
            n = { step = n.step, dur = room - n.step, deg = n.deg, patch = n.patch, drum = n.drum, vel = n.vel, lvl = n.lvl }
          end
          notes[i] = n
        end
        tracks[ti] = notes
      end
    end
    sec.prog[b] = src.chord
    sec.bars[b] = { chord = src.chord, chordStart = src.chordStart, letter = "<", index = b - 1, length = bars, tracks = tracks }
  end
  self.sections[key] = sec
  return sec
end

-- What a counterpoint voice does where the whole band plays one figure (the
-- closing bar, a fanfare): the top voice is the melody, the lowest the bass,
-- those between hold a chord tone.
function standIn(track, ti, ctx)
  if track.role ~= "voice" then return track.role end
  local rank, n = ctx.voiceRank[ti], #ctx.voices
  return (rank == 1) and "lead" or (rank == n) and "bass" or "inner"
end

-- A closing bar: every track of the style comes to rest on the tonic chord.
-- Its letter is ".".
function Composer:outro()
  local sec = self.sections.outro
  if sec then return sec end
  local ctx = self.ctx
  local S = ctx.steps
  local bar = { chord = 0, chordStart = true, letter = ".", index = 0, length = 1, tracks = {} }
  for ti, track in ipairs(self.style.tracks) do
    local role, notes = standIn(track, ti, ctx), {}
    if role == "inner" then
      notes[1] = { step = 0, dur = S, deg = theory.nearestChordTone(ctx.voices[ctx.voiceRank[ti]].center, 0, 3), vel = 0.75, lvl = 0 }
    elseif role == "pad" then
      local base7 = ((track.octave or 0) + ctx.octave) * 7
      for _, t in ipairs(voicing(0, track.voices or ctx.chordSize, ctx.padAdd, ctx)) do
        notes[#notes + 1] = { step = 0, dur = S, deg = base7 + t, vel = 0.8, lvl = 0 }
      end
    elseif role == "drone" or role == "bass" then
      notes[1] = { step = 0, dur = S, deg = (track.octave or -1) * 7, vel = 0.85, lvl = 0 }
    elseif role == "arp" then
      -- Up the tonic chord once, then hold the tonic on top.
      local base7 = ((track.octave or 1) + ctx.octave) * 7
      local tones = voicing(0, 3)
      for i, t in ipairs(tones) do
        notes[i] = { step = (i - 1) * 2, dur = 2, deg = base7 + t, vel = 0.7, lvl = (i == 1) and 0 or 0.2 }
      end
      notes[#notes + 1] = { step = #tones * 2, dur = S - #tones * 2, deg = base7 + 7, vel = 0.85, lvl = 0 }
    elseif role == "lead" then
      local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
      notes[1] = { step = 0, dur = S, deg = 7 * floor((center + 3) / 7), vel = 0.8, lvl = 0 }
    elseif role == "harmony" then
      -- the third of the tonic chord, under the melody's tonic
      local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
      notes[1] = { step = 0, dur = S, deg = 7 * floor((center + 3) / 7) - 5, vel = 0.65, lvl = 0 }
    elseif role == "sparkle" then
      notes[1] = { step = 4, dur = S - 4, deg = ((track.octave or 2) + ctx.octave) * 7 + 7, vel = 0.5, lvl = 0 }
    elseif role == "drums" then
      local kit = track.kit or {}
      if ctx.drums ~= false then
        if kit.kick then notes[#notes + 1] = { step = 0, dur = 1, patch = kit.kick, drum = "kick", vel = 0.9, lvl = 0 } end
        if kit.openhat then notes[#notes + 1] = { step = 0, dur = 1, patch = kit.openhat, drum = "openhat", vel = 0.6, lvl = 0.2 } end
      end
    else
      error("rayproc: unknown track role '" .. tostring(role) .. "'", 0)
    end
    bar.tracks[ti] = notes
  end
  sec = { length = 1, bars = { bar }, prog = { 0 } }
  self.sections.outro = sec
  return sec
end

-- A fanfare: a short phrase that takes the whole band over for a moment - a
-- "victory" or "defeat" stinger (see presets.lua). `def` gives
--   bars     1..4 (default: one bar per chord)
--   chords   one scale degree per bar (default { 5, 1 }: dominant, then home),
--            or a list of such lists to choose from by seed
--   melody   "rise" (default) or "fall": a run that arrives on the last
--            chord's root at the last bar, which the band then holds
--   vary     false = always the same phrase; otherwise the seed picks the
--            chords (from the list), the run's rhythm, the arpeggio figure
--            and the drum roll, so each tune gets its own fanfare
-- Its bars have letter "!".
function Composer:fanfare(def)
  local sec = self.sections[def]
  if sec then return sec end
  local ctx = self.ctx
  local S = ctx.steps
  local vary = def.vary ~= false
  local rng = RNG.new(vary and self.seed or 0, self.style.name, self.mood.name, "fanfare", def.name or "")
  local chords = def.chords or { 5, 1 }
  if type(chords[1]) == "table" then chords = vary and rng:pick(chords) or chords[1] end
  local bars = max(1, min(4, floor(tonumber(def.bars) or #chords)))
  local dir = (def.melody == "fall") and -1 or 1
  -- The seed's choices, drawn once in a fixed order.
  local runShape = vary and rng:int(1, 4) or 1   -- rhythm of the run into the last bar
  local leadHold = vary and rng:int(-2, 2) or 0  -- where the lead sits before the run
  local leadSplit = vary and rng:chance(0.5)     -- two notes instead of one held note
  local arpShape = vary and rng:int(1, 3) or 1   -- straight run, bounce, or broken thirds
  local arpStart = vary and rng:int(0, 2) or 0   -- which chord tone it starts on
  local rollFrom = vary and rng:pick({ 2, 2, 3 }) or 2 -- roll from the half or last quarter
  local fallKicks = vary and rng:int(1, 2) or 1  -- falling: two kicks, or four fading ones
  sec = { length = bars, bars = {}, prog = {} }
  for b = 1, bars do
    local chord = ((tonumber(chords[min(b, #chords)]) or 1) - 1) % 7
    sec.prog[b] = chord
    sec.bars[b] = { chord = chord, chordStart = true, letter = "!", index = b - 1, length = bars, tracks = {} }
  end
  local final = sec.bars[bars].chord
  for ti, track in ipairs(self.style.tracks) do
    local role = standIn(track, ti, ctx)
    for b, bar in ipairs(sec.bars) do
      local notes, last = {}, b == bars
      if role == "inner" then
        notes[1] = { step = 0, dur = S, deg = theory.nearestChordTone(ctx.voices[ctx.voiceRank[ti]].center, bar.chord, 3),
          vel = last and 0.9 or 0.75, lvl = 0 }
      elseif role == "pad" then
        local base7 = ((track.octave or 0) + ctx.octave) * 7
        for _, t in ipairs(voicing(bar.chord, track.voices or ctx.chordSize, nil, ctx)) do
          notes[#notes + 1] = { step = 0, dur = S, deg = base7 + t, vel = last and 0.95 or 0.8, lvl = 0 }
        end
      elseif role == "drone" then
        if b == 1 then notes[1] = { step = 0, dur = S * bars, deg = (track.octave or -1) * 7, vel = 0.8, lvl = 0 } end
      elseif role == "bass" then
        local base7 = (track.octave or -1) * 7
        local root = ctx.pedal and base7 or bassRoot(bar.chord, base7)
        if last then
          notes[1] = { step = 0, dur = S, deg = root, vel = 0.95, lvl = 0 }
        else
          for s = 0, S - 4, 4 do
            notes[#notes + 1] = { step = s, dur = 4, deg = root, vel = 0.8 + 0.15 * s / S, lvl = (s == 0) and 0 or 0.1 }
          end
        end
      elseif role == "arp" then
        local base7 = ((track.octave or 1) + ctx.octave) * 7
        local tones = voicing(bar.chord, 3)
        if last then
          -- One struck chord, left to ring.
          for _, t in ipairs(tones) do
            notes[#notes + 1] = { step = 0, dur = S, deg = base7 + t, vel = 0.9, lvl = 0 }
          end
        else
          local ladder = {}
          for o = 0, 1 do
            for _, t in ipairs(tones) do ladder[#ladder + 1] = base7 + t + 7 * o end
          end
          local n, k = #ladder, arpStart
          for s = 0, S - 2, 2 do
            local j = k
            if arpShape == 2 then -- up and back down
              j = k % (2 * n - 2)
              if j >= n then j = 2 * n - 2 - j end
            elseif arpShape == 3 then -- broken: 1 3 2 4 3 5 ...
              j = floor(k / 2) + (k % 2) * 2
            end
            local i = (dir > 0) and (j % n + 1) or (n - j % n)
            notes[#notes + 1] = { step = s, dur = 2, deg = ladder[i], vel = 0.65 + 0.3 * s / S, lvl = (s % 4 == 0) and 0 or 0.2 }
            k = k + 1
          end
        end
      elseif role == "lead" then
        local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
        -- The last chord's root, above the middle of the range for a rise
        -- and below it for a fall.
        local target = (dir > 0) and (center + (final - center) % 7) or (center - (center - final) % 7)
        if last then
          notes[1] = { step = 0, dur = S, deg = target, vel = 1, lvl = 0 }
        elseif b == bars - 1 then
          -- Quarter notes, then eighths, stepping to the target.
          local steps = {}
          for s = 0, S - 2, 2 do
            local on
            if runShape == 1 then on = s >= S / 2 or s % 4 == 0      -- quarters, then eighths
            elseif runShape == 2 then on = true                       -- eighths all through
            elseif runShape == 3 then on = s >= S / 4                 -- a rest, then eighths
            else on = s % 4 == 0 or s >= S * 3 / 4 end                -- quarters, eighths at the end
            if on then steps[#steps + 1] = s end
          end
          for i, s in ipairs(steps) do
            local deg = snapToAllowed(target - dir * (#steps - i + 1), ctx.melody, dir)
            notes[#notes + 1] = { step = s, dur = (steps[i + 1] or S) - s, deg = deg, vel = 0.7 + 0.25 * i / #steps, lvl = 0 }
          end
        elseif leadSplit then
          local h = floor(S / 4) * 2
          notes[1] = { step = 0, dur = h, deg = theory.nearestChordTone(center + leadHold, bar.chord, 3), vel = 0.8, lvl = 0 }
          notes[2] = { step = h, dur = S - h, deg = theory.nearestChordTone(center + leadHold + 2 * dir, bar.chord, 3), vel = 0.85, lvl = 0 }
        else
          notes[1] = { step = 0, dur = S, deg = theory.nearestChordTone(center + leadHold, bar.chord, 3), vel = 0.8, lvl = 0 }
        end
      elseif role == "harmony" then
        if last then
          local center = ((track.octave or 1) + ctx.octave) * 7 + 2 + ctx.register
          notes[1] = { step = 0, dur = S, deg = theory.nearestChordTone(center - 2, final, 3), vel = 0.8, lvl = 0 }
        end
      elseif role == "sparkle" then
        if last then
          notes[1] = { step = 0, dur = S, deg = ((track.octave or 2) + ctx.octave) * 7 + final + 7, vel = 0.7, lvl = 0 }
        end
      elseif role == "drums" then
        local kit = track.kit or {}
        local function add(step, drum, vel, lvl)
          if kit[drum] then notes[#notes + 1] = { step = step, dur = 1, patch = kit[drum], drum = drum, vel = vel, lvl = lvl } end
        end
        if ctx.drums == false then
          -- the mood has no drums
        elseif last then
          add(0, "kick", 0.95, 0)
          if dir > 0 then
            add(0, "snare", 0.9, 0)
            add(0, "openhat", 0.7, 0)
          end
        elseif dir > 0 then
          add(0, "kick", 0.9, 0)
          local drum = kit.snare and "snare" or "hat"
          local from = (rollFrom == 2) and floor(S / 2) or floor(S * 3 / 4)
          for s = from, S - 1 do -- a roll into the next bar
            add(s, drum, 0.4 + 0.5 * (s - from) / (S - from), (s % 2 == 0) and 0 or 0.3)
          end
        elseif fallKicks == 2 then
          for s = 0, S - 1, 4 do add(s, "kick", 0.9 - 0.5 * s / S, 0) end
        else
          add(0, "kick", 0.9, 0)
          add(S / 2, "kick", 0.75, 0)
        end
      else
        error("rayproc: unknown track role '" .. tostring(role) .. "'", 0)
      end
      bar.tracks[ti] = notes
    end
  end
  self.sections[def] = sec
  return sec
end

-- The bar at the current position.
function Composer:getBar()
  local sec = self:section(self:place())
  if self.bar >= sec.length then self.bar = self.bar % sec.length end
  self.length = sec.length
  return sec.bars[self.bar + 1]
end

function Composer:advance()
  self.bar = self.bar + 1
  if self.bar >= self.length then
    self.bar = 0
    self.sectionIndex = self.sectionIndex + 1
  end
end

return Composer
