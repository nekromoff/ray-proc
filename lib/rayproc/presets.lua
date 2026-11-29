-- Built-in sounds, styles, rhythms, moods and stingers. Each one is a file of
-- its own in a folder next to this one (instruments/, styles/, rhythms/,
-- moods/, stingers/), named after it; this file documents their fields and
-- loads the folders. Add a file to add one. Everything is plain data
-- (numbers, strings, tables) so it can cross into the audio thread, and all
-- of it can be replaced or extended at runtime with music.definePatch/Style/
-- Rhythm/Mood/Stinger, or re-read from the folders with music.reload().
--
-- Who decides what:
--   style    WHO plays: the instruments, their sound, the effects
--   rhythm   HOW it moves: meter, bpm, swing, bass / chord / drum patterns
--   mood     WHAT is played: scale, harmony, melody shape, dynamics, colour
local base = (...):match("^(.*)%.[^%.]+$")
local loadDir = require(base .. ".loader")
local P = {}

------------------------------------------------------------------------------
-- Patches: one synth voice each, one file per instrument in instruments/
-- (the file name is the patch name). Add a file there to add an instrument.
--   wave         sine | tri | saw | pulse | fm | noise
--   width        pulse width (0..1)
--   unison       stacked detuned voices; detune (cents), spread (stereo 0..1)
--   attack/decay/sustain/release   envelope, seconds (sustain is a level)
--   filter       lp | hp | bp; cutoff (Hz), resonance (0..1),
--                envAmount (octaves the envelope opens the filter)
--   fmRatio/fmIndex/fmDecay        2-operator FM (wave = "fm")
--   noise        noise mix 0..1; noiseHold (Hz) gives stepped "chip" noise
--   pitchDrop    semitones the pitch starts above the note; pitchDecay (s)
--   freq         fixed frequency in Hz (drums) instead of the played note
--   vibRate/vibDepth/vibDelay      vibrato (Hz, cents, seconds)
--   gain, pan, delay, reverb       level, position and effect sends
------------------------------------------------------------------------------
P.patches = loadDir(base, "instruments")

------------------------------------------------------------------------------
-- Styles: the band - which instruments there are and how they sound. One
-- file per style in styles/. Each
-- track has a role (what it plays), a patch (how it sounds) and `from`, the
-- intensity at which it joins in.
--   roles: pad, drone, bass, arp, lead, harmony, sparkle, drums
--   harmony: a second voice a third under the lead track (shift = octaves)
--   pad tracks: held = true for slow sounds that always sustain the chord
--               (they ignore a rhythm's chord pattern; arps play it instead)
-- Style-wide: rhythm (the rhythm used unless one is chosen), chordSize (3 or
-- 4 notes), forms (section orders to pick from), gain, delay and reverb
-- settings, humanize (0 = machine tight .. 1 = loose: notes land up to 14 ms
-- late and vary in strength), lift (semitones: the last section of the form
-- plays that much higher, the classic key change before the end; 0 = none).
-- A style may still set bpm, swing, barsPerChord and track patterns itself;
-- they apply where the rhythm in use leaves them open.
------------------------------------------------------------------------------
P.styles = loadDir(base, "styles")

------------------------------------------------------------------------------
-- Rhythms: how the music moves, whoever plays it. One file per rhythm in
-- rhythms/ (the file name is the rhythm name); add a file to add a rhythm.
-- The easy way to write one is in notation, one character per 16th note - see
-- rhythms/polka.lua and pattern.lua. The lists described here are what notation
-- turns into, for when a hit needs its own velocity or level.
--   meter         "4/4" (default), "3/4", "2/4", "6/8" ... or
--   steps         16th notes per bar: 16 = 4/4, 12 = 3/4
--   bpm           beats (quarter notes) per minute: the default speed, times
--                 the mood's tempo; music.setBPM overrides it
--   swing         0 = straight; 0.16 = late off-beat 16ths
--   barsPerChord  how long each chord lasts (default 1)
--   bass          hold | pulse | drive | groove, or a list of hits
--                 { step, length, offset, velocity, level }: offset is in
--                 scale steps from the chord root (4 = fifth, -3 = fifth below,
--                 7 = octave); level is the intensity at which the hit joins
--   comp          how chords are played: hold | stab, or a list of hits
--                 { step, length, velocity, level }. Chord instruments with a
--                 fast attack play them; so do arpeggio tracks, as chords,
--                 unless arpChords = false (then arpeggios keep running).
--   drums         four | rock | half | pulse, or
--                 { kick = hits, snare = hits, hat = hits, openhat = hits },
--                 each hit a step or { step, velocity, level };
--                 fill = false for no fill at the end of a section
-- A rhythm that is chosen (state.rhythm) decides bass and drums even where the
-- mood has its own idea; only a mood without drums stays without. It also
-- brings bass and drums in from intensity 0.3 at the latest, whatever the
-- style's own thresholds, so that the rhythm can be heard.
------------------------------------------------------------------------------
P.rhythms = loadDir(base, "rhythms")

------------------------------------------------------------------------------
-- Moods: harmony and feel, independent of style. One file per mood in
-- moods/. Only scale and progressions are required.
--   scale         a name from theory.scales
--   progressions  chord loops as scale degrees, 1 = tonic chord
--   chordSize     3 = triads, 4 = seventh chords
--   padAdd        colour tones added to chords, in scale steps above the root
--                 ({ 1 } = add 9 - or a harsh cluster in phrygian)
--                 Tones that would land a semitone from a chord tone are
--                 skipped unless dissonant = true.
--   pedal         bass stays on the tonic under every chord (suspense)
--   melody        degrees (1..7) melodies are restricted to
--   contour       -1..1: melodies fall (-) or rise (+)
--   leap          how much melodies jump rather than step (1 = normal)
--   rest          extra chance that the melody sits a bar out
--   octave        whole-octave shift of chords, arps and melody
--   register      extra shift of the melody, in scale steps
--   density       how busy the parts are (1 = as written, < 1 sparser)
--   gate          note length of melody, arp and bass (< 1 staccato, > 1 legato)
--   arpRate       2 = arpeggios at half speed
--   bass, drums   override the default rhythm's pattern; drums = false for
--                 none (bass: hold | pulse | drive | groove; drums: four |
--                 rock | half | pulse). A rhythm that is chosen wins over these.
--   detune        multiplier on the detuning of pads and drones (> 1 = queasy,
--                 unstable); melody, arpeggio and bass stay in tune
--   tempo         multiplier on the rhythm's bpm (ignored when a bpm is set)
--   velocity      how hard notes are played
--   brightness    0 (dark, filters closed) .. 1 (bright)
--   reverb        multiplier on the style's reverb level
------------------------------------------------------------------------------
P.moods = loadDir(base, "moods")

------------------------------------------------------------------------------
-- Stingers: short phrases fired by game events. One file per stinger in
-- stingers/. They are pitched from the
-- chord playing at that moment, so they always fit the music.
--   quantize   now | step | beat | bar - when the stinger starts
--   unit       "steps" (16th notes, follows the tempo; default) or "seconds"
--   notes      { t = start, dur = length, vel = velocity, and one pitch: }
--                tone = n  nth note up the current chord (0 root, 1 third,
--                          2 fifth, 3 root an octave up, ...)
--                deg  = n  n scale steps above the chord root
--                semi = n  n semitones above the tonic (chromatic)
------------------------------------------------------------------------------
--
-- A stinger with `bars` is a fanfare instead: it does not play on top of the
-- music but takes the whole band over for a few bars, then hands back.
--   bars       1..4 (default: one bar per chord)
--   chords     one scale degree per bar (default { 5, 1 }), or a list of
--              such lists: the seed picks one
--   vary       false = the same phrase whatever the seed (by default the seed
--              also varies the run's rhythm, the arpeggio and the drum roll)
--   melody     "rise" or "fall": a run arriving on the last chord's root
--   intensity  how much of the band plays it (default 0.8)
--   slow       0..0.8: how much the tempo drops over the fanfare
--   after      "resume" (default: the music carries on), "restart" (from the
--              top) or "stop" (fade out; fade = seconds)
--   quantize   when it starts (default "bar")
P.stingers = loadDir(base, "stingers")

return P
