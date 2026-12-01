-- Counterpoint: independent voices that share a subject (tracks with role
-- "voice"). Everything stays in degree space and harmony-first, like the rest
-- of the composer: a plan gives every bar a chord, and the lines are fitted to
-- it.
--
--   subject         the seed's theme (the same one a lead reads) as one
--                   continuous line of a few bars: a plain head, a running tail
--   countersubject  a line written once against the subject, so that the two
--                   also work with either one on top
--   free voices     written note by note against whatever already sounds:
--                   chord tones on strong beats, steps between them, thirds
--                   and sixths preferred, no parallel fifths or octaves, no
--                   crossing
--
-- A line is quoted by moving each of its bars by whole scale steps onto the
-- chord the plan has there. An answer "a fifth up" over dominant-then-tonic
-- therefore gets its head a fifth up and its tail a fourth up: a tonal answer.
--
-- A plan is { chords = { one per bar }, entries = { ... }, enter = { [voice] =
-- first bar it plays in }, final = true (close on a held tonic chord), lift }.
-- An entry is { voice, bar, line, at = scale steps, lvl, kind }. Voices are
-- numbered from the top (1) down. See the plan builders at the end.
local base = (...):match("^(.*)%.[^%.]+$")
local RNG = require(base .. ".rng")
local theory = require(base .. ".theory")
local melody = require(base .. ".melody")
local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local Voices = {}

local DOMINANT = 4
-- The chords a subject of 1..4 bars is written over, and those of its answer.
local SUBJECT_CHORDS = { { 0 }, { 0, 4 }, { 0, 3, 4 }, { 0, 3, 4, 0 } }
local ANSWER_CHORDS = { { 4 }, { 4, 0 }, { 4, 0, 4 }, { 4, 0, 1, 4 } }
-- Intensity at which the layers of the texture join in (subject entries are
-- always played, so a quiet fugue is the bare subject passing between voices).
local LVL_COUNTER, LVL_FREE = 0.25, 0.5

local function round(x) return floor(x + 0.5) end

------------------------------------------------------------------------------
-- The voices of a style, from the top down: { ti, center, lo, hi }.
function Voices.of(tracks)
  local list = {}
  for ti, track in ipairs(tracks) do
    if track.role == "voice" then
      local center = floor((tonumber(track.octave) or 0) * 7 + (tonumber(track.offset) or 0))
      list[#list + 1] = { ti = ti, center = center, lo = center - 6, hi = center + 6 }
    end
  end
  table.sort(list, function(a, b)
    if a.center ~= b.center then return a.center > b.center end
    return a.ti < b.ti
  end)
  local rank = {}
  for v, voice in ipairs(list) do rank[voice.ti] = v end
  return list, rank
end

------------------------------------------------------------------------------
-- Lines.

local function meanOf(bars)
  local sum, count = 0, 0
  for _, notes in ipairs(bars) do
    for _, n in ipairs(notes) do sum, count = sum + n.deg, count + 1 end
  end
  return (count > 0) and sum / count or 0
end

-- The subject, in degrees around the tonic (0).
local function writeSubject(seed, spec, ctx)
  spec = spec or {}
  local S = ctx.steps
  local half = floor(S / 8) * 4
  local n = max(1, min(4, floor(tonumber(spec.bars) or 2)))
  local theme = RNG.new(seed, "theme", "A", "lead", 1) -- the tune a lead plays in section A
  local motifs = melody.makeTheme(theme)
  local weights = melody.moveWeights(ctx.contour, ctx.leap)
  local density = (tonumber(spec.density) or 0.55) * ctx.density
  local lo, hi = -3, 8
  local line = { n = n, chords = SUBJECT_CHORDS[n], bars = {} }
  local cur = (theme:float() < 0.3) and 4 or 0 -- most subjects start on the tonic, some on the fifth
  for j = 1, n do
    local chord = line.chords[j]
    local d = min(0.85, density * ((j == 1) and 0.8 or 1.3))
    local motif = melody.readMotif(motifs[(j - 1) % 2 + 1], d, spec.sixteenths ~= false and j > 1, weights, S, half)
    if j == 1 and motif[1].step > 0 then table.insert(motif, 1, { step = 0, move = 0 }) end
    local notes = {}
    for i, m in ipairs(motif) do
      local deg = (j == 1 and i == 1) and cur or (cur + m.move)
      if deg > hi or deg < lo then deg = cur - m.move end
      deg = max(lo, min(hi, deg))
      local strong = i == 1 or m.step == half
      if strong or (j == n and i == #motif) then
        deg = theory.nearestChordTone(deg, chord, 3)
      else
        deg = melody.snapToAllowed(deg, ctx.melody, (m.move >= 0) and 1 or -1)
      end
      notes[i] = { step = m.step, dur = (motif[i + 1] and motif[i + 1].step or S) - m.step, deg = deg,
        vel = (m.step % 4 == 0) and 0.9 or 0.75, strong = strong }
      cur = deg
    end
    line.bars[j] = notes
  end
  line.mean = meanOf(line.bars)
  return line
end

-- One bar of a line as a line of its own (the head or tail of the subject,
-- for episodes).
local function fragment(line, j)
  return { n = 1, chords = { line.chords[j] }, bars = { line.bars[j] }, mean = meanOf({ line.bars[j] }) }
end

-- A line at half speed. Notes may ring over the bar line.
local function augment(line, S)
  local half = floor(S / 8) * 4
  local out = { n = line.n * 2, chords = {}, bars = {}, mean = line.mean }
  for j = 1, out.n do out.chords[j], out.bars[j] = line.chords[floor((j + 1) / 2)], {} end
  for j, notes in ipairs(line.bars) do
    for _, n in ipairs(notes) do
      local t = (j - 1) * 2 * S + n.step * 2
      local b, s = floor(t / S) + 1, t % S
      local bar = out.bars[b]
      bar[#bar + 1] = { step = s, dur = n.dur * 2, deg = n.deg, vel = n.vel, strong = n.strong and (s == 0 or s == half) }
    end
  end
  return out
end

-- The whole-step shift that puts a chord on `from` onto `chord` and lies
-- nearest to `near`.
local function shiftFor(from, chord, near)
  local s = (chord - from) % 7
  return s + 7 * round((near - s) / 7)
end

-- The octave of a line that sits best in a voice, `at` scale steps up.
local function fit(line, at, voice)
  return at + 7 * round((voice.center - (line.mean + at)) / 7)
end

-- Bar j of a line, moved by `shift` (and turned upside down around the
-- entry's first note if asked: its strong notes are then put back on the chord).
local function quote(line, j, shift, chord, entry, lvl)
  local out = {}
  local first = entry.invert and line.bars[1][1]
  for i, n in ipairs(line.bars[j]) do
    local deg = n.deg
    if first then
      deg = 2 * first.deg - deg + shift
      if n.strong then deg = theory.nearestChordTone(deg, chord, 3) end
    else
      deg = deg + shift
    end
    out[i] = { step = n.step, dur = n.dur, deg = deg, vel = n.vel * (entry.vel or 1), lvl = lvl }
  end
  return out
end

------------------------------------------------------------------------------
-- The arena: what every voice plays in every bar of a plan, and so what
-- sounds at any step.

local function newArena(ctx, chords, voices)
  local a = { S = ctx.steps, half = floor(ctx.steps / 8) * 4, chords = chords, voices = voices,
    melody = ctx.melody, lines = {}, grid = {}, kind = {}, carry = {} }
  for v = 1, #voices do a.lines[v], a.grid[v], a.kind[v], a.carry[v] = {}, {}, {}, {} end
  return a
end

local function put(a, v, b, notes, kind)
  a.lines[v][b], a.kind[v][b] = notes, kind
  local S, g = a.S, {}
  local over = a.carry[v][b] -- a note of the bar before, still ringing
  if over then
    for s = 0, min(S, over.len) - 1 do g[s] = over.deg end
  end
  for _, n in ipairs(notes) do
    local stop = n.step + n.dur
    for s = n.step, min(S, stop) - 1 do g[s] = n.deg end
    if stop > S then a.carry[v][b + 1] = { deg = n.deg, len = stop - S } end
  end
  a.grid[v][b] = g
end

local function sounding(a, v, b, s)
  local g = a.grid[v][b]
  return g and g[s]
end

-- How well `cand` sits against a sounding `od`: w is the weight of the moment
-- (1 on a strong beat), `lowest` the lowest note sounding.
local function interval(cand, od, w, lowest, opts)
  local up = abs(cand - od) % 7
  if up == 1 or up == 6 then return -6 * w end        -- seconds and sevenths
  if up == 2 or up == 5 then return 2 * w end         -- thirds and sixths
  if up == 0 then return -(opts.invertible and 2.5 or 1) * w end
  if up == 4 then return (opts.invertible and -3 or 0.4) * w end
  -- A fourth is a dissonance above the bass (and becomes a fifth, or the
  -- other way round, when two lines swap places).
  if opts.invertible or min(cand, od) == lowest then return -3 * w end
  return 0
end

local function score(a, v, b, s, dur, cand, prev, prev2, pb, ps, rng, opts)
  local chord, voice = a.chords[b], a.voices[v]
  local strong, beat = (s == 0 or s == a.half), s % 4 == 0
  local tone = theory.isChordTone(cand, chord, 3)
  local sc = rng:float() * 0.8 - 0.12 * abs(cand - voice.center)
  if strong then
    sc = sc + (tone and 4 or -8)
  elseif beat then
    sc = sc + (tone and 1.5 or -1)
  elseif a.melody and not a.melody[cand % 7] then
    sc = sc - 3
  end
  local d = 0
  if prev then
    d = cand - prev
    local ad = abs(d)
    if ad == 1 then sc = sc + 3
    elseif ad == 0 then sc = sc - 3
    elseif ad == 2 then sc = sc + 1.2
    elseif ad == 3 or ad == 4 then sc = sc + (opts.root and 0.8 or -0.5)
    elseif ad == 7 then sc = sc - 1.5
    else sc = sc - 4 end
    -- A note outside the chord is reached by step and left by step.
    if not tone and ad ~= 1 then sc = sc - 4 end
    if ad ~= 1 and not theory.isChordTone(prev, a.chords[pb], 3) then sc = sc - 4 end
    if prev2 then
      local before = prev - prev2
      if abs(before) >= 3 then
        -- After a leap the line turns back.
        if d * before < 0 and ad <= 2 then sc = sc + 1.5 elseif d * before > 0 then sc = sc - 2 end
      elseif d * before > 0 and ad == 1 then
        sc = sc + 0.4
      end
    end
  end
  if opts.root and s == 0 then
    local r = (cand - chord) % 7
    sc = sc + ((r == 0) and 3 or (r == 2) and 0.5 or 0)
  end
  local lowest = cand
  for o = 1, #a.voices do
    local od = o ~= v and sounding(a, o, b, s)
    if od and od < lowest then lowest = od end
  end
  for o = 1, #a.voices do
    local od = o ~= v and sounding(a, o, b, s)
    if od then
      if cand == od then
        sc = sc - 3
      elseif (cand > od) ~= (v < o) then
        sc = sc - 6 -- crossing
      end
      sc = sc + interval(cand, od, strong and 1 or beat and 0.6 or 0.25, lowest, opts)
      if prev and d ~= 0 then
        local pod = sounding(a, o, pb, ps)
        if pod and pod ~= od then
          local same = (od - pod) * d > 0
          local up = abs(cand - od) % 7
          if same and (up == 0 or up == 4) and abs(prev - pod) % 7 == up then sc = sc - 7 end -- parallels
          if not same then sc = sc + 0.6 end
        end
      end
    end
    -- What the note will meet on later beats while it is held.
    if o ~= v then
      for t = s + 4 - s % 4, s + dur - 1, 4 do
        local later = sounding(a, o, b, t)
        if later and later ~= od then
          sc = sc + 0.6 * min(0, interval(cand, later, (t == a.half) and 1 or 0.6, min(lowest, later), opts))
        end
      end
    end
  end
  return sc
end

-- Where a free voice plays its notes in bar b. Against a reference voice
-- (the one with the subject) it moves when that one holds and holds when it
-- moves.
local function onsets(a, b, rng, opts)
  local S, out = a.S, {}
  local ref = opts.ref and a.lines[opts.ref][b]
  for s = 0, S - 1, 4 do
    local act = opts.activity or 0.5
    if ref then
      local busy = 0
      for _, n in ipairs(ref) do
        if n.step >= s and n.step < s + 4 then busy = busy + 1 end
      end
      act = (busy >= 2) and 0.12 or (busy == 1) and act or 0.9
    end
    local r = rng:float()
    if s + 2 < S and r < act * 0.7 then
      out[#out + 1], out[#out + 2] = s, s + 2
    elseif s == 0 or r < 0.55 + act * 0.4 then
      out[#out + 1] = s
    end
  end
  return out
end

-- Write bar b of voice v freely against the voices already there.
local function free(a, v, b, rng, opts)
  local S, voice = a.S, a.voices[v]
  local steps = onsets(a, b, rng, opts)
  local prev, prev2
  local before = a.lines[v][b - 1]
  if before and #before > 0 then
    prev, prev2 = before[#before].deg, before[#before - 1] and before[#before - 1].deg
  end
  local pb, ps = b - 1, S - 1
  local notes = {}
  for i, s in ipairs(steps) do
    local dur = (steps[i + 1] or S) - s
    local from, to = voice.lo, voice.hi
    if prev then from, to = max(from, prev - 7), min(to, prev + 7) end
    if from > to then from, to = voice.lo, voice.hi end
    local best, bestScore
    for cand = from, to do
      local sc = score(a, v, b, s, dur, cand, prev, prev2, pb, ps, rng, opts)
      if not bestScore or sc > bestScore then best, bestScore = cand, sc end
    end
    notes[#notes + 1] = { step = s, dur = dur, deg = best,
      vel = ((s == 0 or s == a.half) and 0.85 or (s % 4 == 0) and 0.75 or 0.65) * (opts.vel or 1), lvl = opts.lvl or 0 }
    prev2, prev, pb, ps = prev, best, b, s
  end
  put(a, v, b, notes, "free")
end

-- The closing chord: the bass on the tonic, the others on the chord tone
-- nearest to where they were, with a third somewhere.
local function finalChord(a, b)
  local nv, S = #a.voices, a.S
  local degs, third = {}, false
  for v = 1, nv do
    local voice = a.voices[v]
    local before = a.lines[v][b - 1]
    local from = (before and #before > 0) and before[#before].deg or voice.center
    local deg
    if v == nv and nv > 1 then
      deg = 7 * round(from / 7)
      if deg < voice.lo then deg = deg + 7 end
    else
      deg = theory.nearestChordTone(from, 0, 3)
    end
    degs[v] = deg
    if deg % 7 == 2 then third = true end
  end
  if not third and nv >= 3 then
    local v = min(2, nv - 1)
    degs[v] = 7 * round((degs[v] - 2) / 7) + 2
  end
  -- No two voices on the same note: the lower one takes the chord tone below.
  for v = 2, nv - 1 do
    while degs[v] >= degs[v - 1] do
      repeat degs[v] = degs[v] - 1 until theory.isChordTone(degs[v], 0, 3)
    end
  end
  for v = 1, nv do
    put(a, v, b, { { step = 0, dur = S, deg = degs[v], vel = 0.9, lvl = 0 } }, "final")
  end
end

-- Turn a plan into notes: lines[voice][bar].
function Voices.realise(plan, ctx, rng)
  local voices = ctx.voices
  local a = newArena(ctx, plan.chords, voices)
  local nb, nv = #plan.chords, #voices
  local function lvl(x) return min(0.95, (x or 0) * ctx.density) end
  -- Subject entries first, then the countersubjects that go with them.
  for pass = 1, 2 do
    for _, e in ipairs(plan.entries) do
      if (e.kind == "counter") == (pass == 2) then
        local line, voice = e.line, voices[e.voice]
        local near = e.shift or fit(line, e.at or 0, voice)
        for j = 1, line.n do
          local b = e.bar + j - 1
          if b >= 1 and b <= nb and not a.kind[e.voice][b] then
            local chord = plan.chords[b]
            put(a, e.voice, b, quote(line, j, shiftFor(line.chords[j], chord, near), chord, e, lvl(e.lvl)),
              e.kind or "subject")
          end
        end
      end
    end
  end
  local last = plan.final and nb or nb + 1
  for b = 1, last - 1 do
    local ref
    for v = 1, nv do
      if a.kind[v][b] == "subject" then ref = v break end
    end
    for v = nv, 1, -1 do -- from the bass up
      if not a.kind[v][b] then
        if plan.enter and b < (plan.enter[v] or 1) then
          put(a, v, b, {}, "rest")
        else
          local bass = v == nv and nv > 1
          free(a, v, b, rng, { ref = ref, root = bass, activity = bass and 0.3 or 0.5,
            lvl = lvl(LVL_FREE), vel = 0.9 })
        end
      end
    end
  end
  if plan.final then finalChord(a, nb) end
  return a.lines
end

------------------------------------------------------------------------------
-- The material of a piece: the subject, its countersubject and what is made
-- of them. A function of the seed and of how the mood reads it.
function Voices.material(seed, spec, ctx)
  local subject = writeSubject(seed, spec, ctx)
  local m = floor(subject.mean)
  local pair = { { center = m + 5, lo = m + 1, hi = m + 11 }, { center = m, lo = m - 20, hi = m + 20 } }
  local a = newArena(ctx, subject.chords, pair)
  for j = 1, subject.n do put(a, 2, j, subject.bars[j], "subject") end
  local rng = RNG.new(seed, "countersubject")
  for j = 1, subject.n do free(a, 1, j, rng, { ref = 2, invertible = true }) end
  local counter = { n = subject.n, chords = subject.chords, bars = a.lines[1], mean = meanOf(a.lines[1]) }
  return { subject = subject, counter = counter, head = fragment(subject, 1), tail = fragment(subject, subject.n),
    augmented = augment(subject, ctx.steps) }
end

------------------------------------------------------------------------------
-- Plans.
local plans = {}
Voices.plans = plans

-- A voice enters with the subject (or, as `answer`, a fifth up over the
-- answer's chords) at `bar`; `counter` names the voice that plays the
-- countersubject against it. With `keep` the chords of the plan stay as they
-- are and the entry is fitted to them.
local function enter(plan, mat, voice, bar, answer, opts)
  opts = opts or {}
  local line = mat.subject
  local at = (opts.at or 0) + (answer and 4 or 0)
  if not opts.keep then
    local chords = answer and ANSWER_CHORDS[line.n] or SUBJECT_CHORDS[line.n]
    for j = 1, line.n do plan.chords[bar + j - 1] = (chords[j] + (opts.at or 0)) % 7 end
  end
  plan.entries[#plan.entries + 1] = { voice = voice, bar = bar, line = line, at = at, lvl = 0, invert = opts.invert }
  if opts.counter and not opts.invert then
    plan.entries[#plan.entries + 1] = { voice = opts.counter, bar = bar, line = mat.counter, at = at,
      lvl = LVL_COUNTER, vel = 0.85, kind = "counter" }
  end
end

local function closeOn(plan, ending)
  local n = #plan.chords
  if ending == "cadence" and n >= 2 then plan.chords[n - 1], plan.chords[n] = DOMINANT, 0 end
end

-- The order in which nv voices come in: from the second voice outwards, from
-- the top down, or from the bass up.
local function entryOrder(nv, variant, list)
  local order = {}
  if type(list) == "table" then
    for _, v in ipairs(list) do
      v = floor(tonumber(v) or 0)
      if v >= 1 and v <= nv then order[#order + 1] = v end
    end
    if #order > 0 then return order end
  end
  if variant == 1 or nv < 3 then
    for v = 1, nv do order[v] = v end
  elseif variant == 2 then
    for v = nv, 1, -1 do order[#order + 1] = v end
  else
    order[1], order[2] = 2, 1
    for v = 3, nv do order[v] = v end
  end
  return order
end

-- Exposition: the voices enter one by one, subject and answer in turn; each
-- goes on with the countersubject under the next entry, then freely.
function plans.exposition(mat, ctx, def, ending, variant)
  local plan = { chords = {}, entries = {}, enter = {}, lift = def.lift }
  local order = entryOrder(#ctx.voices, variant, def.order)
  for i, v in ipairs(order) do
    local bar = (i - 1) * mat.subject.n + 1
    enter(plan, mat, v, bar, i % 2 == 0, { counter = order[i - 1], at = def.at })
    plan.enter[v] = bar
  end
  closeOn(plan, ending)
  return plan
end

-- A later entry: the subject comes back in some of the voices (`voices`, or
-- `voice` and the one below it), `at` scale steps away or in another key
-- (`lift`, semitones), while the others carry on. `invert` turns the
-- answering entries upside down.
function plans.entry(mat, ctx, def, ending, variant)
  local nv = #ctx.voices
  local plan = { chords = {}, entries = {}, lift = def.lift }
  local list = def.voices
  if type(list) ~= "table" then
    local v = max(1, min(nv, floor(tonumber(def.voice) or 2)))
    list = { v, v % nv + 1 }
  end
  local order, seen = {}, {}
  for _, v in ipairs(entryOrder(nv, 0, list)) do
    v = (v - 1 + variant) % nv + 1 -- each time round, other voices
    if not seen[v] then order[#order + 1], seen[v] = v, true end
  end
  for i, v in ipairs(order) do
    local answer = i % 2 == 0
    enter(plan, mat, v, (i - 1) * mat.subject.n + 1, answer,
      { counter = order[i - 1], at = def.at, invert = def.invert and answer })
  end
  closeOn(plan, ending)
  return plan
end

-- Roots falling by fifths, which end on the dominant, or at home.
local FALLING = { 0, 3, 6, 2, 5, 1, 4 }
local FALLING_HOME = { 3, 6, 2, 5, 1, 4, 0 }

-- Episode: a sequence. Two voices pass a bar of the subject back and forth
-- (its head, its tail, or its head upside down, from one time to the next),
-- each a step lower every time, over roots that fall by fifths.
function plans.episode(mat, ctx, def, ending, variant)
  local nv = #ctx.voices
  local bars = max(1, min(16, floor(tonumber(def.bars) or 4)))
  local plan = { chords = {}, entries = {}, lift = def.lift }
  local roots = (ending == "cadence") and FALLING_HOME or FALLING
  for b = 1, bars do plan.chords[b] = roots[(7 - bars + b - 1) % 7 + 1] end
  local pairs_ = { { 1, 2 }, { 2, 3 }, { 1, 3 } }
  local pair = pairs_[variant % 3 + 1]
  local va, vb = min(pair[1], nv), min(pair[2], nv)
  local line = (variant % 3 == 1) and mat.tail or mat.head
  local shift = {}
  for b = 1, bars do
    local v = (b % 2 == 1) and va or vb
    shift[v] = shift[v] and (shift[v] - 1) or fit(line, 0, ctx.voices[v])
    if nv > 1 or b % 2 == 1 then
      plan.entries[#plan.entries + 1] = { voice = v, bar = b, line = line, shift = shift[v], lvl = 0,
        invert = variant % 3 == 2 }
    end
  end
  return plan
end

local CODA = { 0, 5, 3, 1, 4, 0 }

-- Stretto: the entries crowd in, each before the one before it has finished
-- (`gap` bars apart); with `augment` the bass plays the subject at half speed
-- under them. Then a few bars to the dominant and a held tonic chord.
function plans.stretto(mat, ctx, def, ending, variant)
  local nv, n = #ctx.voices, mat.subject.n
  local gap = max(1, min(n, floor(tonumber(def.gap) or 1)))
  local plan = { chords = {}, entries = {}, enter = {}, final = true, lift = def.lift }
  local order = entryOrder(nv, (variant == 0) and 1 or (variant == 1) and 2 or 0, def.order)
  local slow = def.augment and nv >= 3
  if slow then
    local line = mat.augmented
    for j = 1, line.n do plan.chords[j] = line.chords[j] end
    plan.entries[1] = { voice = nv, bar = 1, line = line, at = 0, lvl = 0 }
    plan.enter[nv] = 1
    local upper = {}
    for _, v in ipairs(order) do
      if v ~= nv then upper[#upper + 1] = v end
    end
    order = upper
  end
  for i, v in ipairs(order) do
    local bar = (i - 1) * gap + 1
    enter(plan, mat, v, bar, i % 2 == 0, { keep = slow and bar + n - 1 <= #plan.chords })
    plan.enter[v] = bar
  end
  -- Round the section up to whole four-bar phrases, three bars at least.
  local used = #plan.chords
  local need = (4 - used % 4) % 4
  if need < 3 then need = need + 4 end
  for k = 1, need do plan.chords[used + k] = CODA[max(1, #CODA - need + k)] end
  return plan
end

-- Voices in an ordinary section (a chord loop from the mood): they enter one
-- after another with the subject, fitted to the chords that are there, as
-- long as there is room, and go on freely.
function plans.loop(mat, ctx, chords)
  local plan = { chords = chords, entries = {} }
  local n = mat.subject.n
  local order = entryOrder(#ctx.voices, 1)
  for i, v in ipairs(order) do
    local bar = (i - 1) * n + 1
    if bar + n - 1 <= #chords then
      enter(plan, mat, v, bar, i % 2 == 0, { counter = order[i - 1], keep = true })
    end
  end
  return plan
end

return Voices
