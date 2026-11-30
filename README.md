# Ray Proc

Procedural, adaptive background music generator and player for LÖVE 11.x.
No audio files needed: the library composes and synthesizes everything at
runtime, and changes the music as the game state changes.

```bash
love .
```

runs the demo (styles, moods, events, intensity slider, live note view).

## Use

The library is the [lib/rayproc/](lib/rayproc) folder; the rest of this
repository is the demo and dev tools. Copy `lib/rayproc/` into your game, and require it: `require("rayproc")` at the top level, `require("lib.rayproc")` in a `lib` folder.

```lua
local music = require("rayproc")

function love.load()
  music.defineArea("village", { style = "chill", mood = "happy", key = "G", seed = 7, intensity = 0.4 })
  music.defineArea("cave", { style = "ambient", mood = "mysterious", key = "C#", seed = 3 })
  music.play("village")
end

function love.update(dt)
  music.update()
end

function love.quit()
  music.quit()
end
```

React to the game:

```lua
music.setArea("cave")          -- new screen: a one-bar bridge, then that area's theme
music.setMood("dark")          -- a bridge, then the same tune with new harmony / tempo / colour
music.setRhythm("waltz")       -- the same band and tune in 3/4; false = the style's own rhythm
music.setIntensity(0.9, 3)     -- more layers and busier parts, over 3 seconds
music.setBPM(140)              -- fixed speed; false = the rhythm's own bpm, times the mood's tempo
music.pulse(0.3, 4)            -- swell: up over a third of the time, then back down
music.pulse(0.4, 3, { beat = true })   -- throb: up on every beat, fading out
music.trigger("success")       -- one-shot phrase, always in key
music.trigger("victory")       -- fanfare: the band plays it for 2-4 bars, then carries on
music.setMix({ drums = 0.6, lead = 1.3 })   -- balance between the voices (by role or track name)
music.setInstrument("keys", "warmpad")      -- another instrument for a track of the current style
music.setInstrument("drums.kick", "timpani")  -- ... or for one drum of its kit; false = its own
music.stop(2)                  -- closing bar on the tonic, then a 2 s fade
music.stop(3, { hold = 2, slow = 0.5 })   -- broader closing bar, chord held 2 s, then the fade
music.audition("bell", "scale") -- hear one instrument on its own ("note", "scale", "chord")
```

Keep a tune you like: `music.export()` gives the piece that is playing as one
line of text, and `music.play` takes it back.

```lua
print(music.export())   --> style=chill, rhythm=waltz, mood=happy, key=G, seed=7, intensity=0.5, mix=drums:0.6
music.play("style=chill, rhythm=waltz, mood=happy, key=G, seed=7, intensity=0.5, mix=drums:0.6")
music.defineArea("village", music.parse("style=chill, mood=happy, key=G, seed=7"))
```

`mix` is the balance from `music.setMix` (only voices not at 1); a line
without it leaves the balance as it is. `instruments=keys:warmpad drums.kick:timpani`
holds the instruments swapped with `music.setInstrument`; they are kept per
style, so each style remembers its own. `music.tracks(style)` lists a style's
tracks with what each plays now.

In the demo:

- The **Control** row at the bottom: **pulse** (space) swells, **throb**
  (shift+space) pulses on the beat, **copy** / **paste** (or ctrl+c / ctrl+v)
  put that line on the clipboard and play the line that is on it.
- The Style, Rhythm, Mood and Event rows list whatever the folders hold.
- **BPM** (left / right, `a` for auto) sets the speed by hand.
- **Key** picks the key; **seed -** / **seed +** step through tunes.
- **Sound** plays one instrument on its own: `<` `>` (or `[` `]`) choose it,
  **note** / **scale** / **chord** play it (`p` = scale).
- **reload** (F5) re-reads the definition folders; edit a file, press F5, hear it.
- **stop** broadens the closing bar and holds its chord before the fade.
- **bridge** (`b`) switches bridges and the intro off, so changes cut on the
  bar line: quicker for trying things out.
- The note roll has a lane per track (per drum of a kit). Notes come in from
  the right and sound when they reach the scanner line next to the labels;
  the roll shows about one bar ahead. The label on the left shows its instrument: click it for the list, wheel to step through
  them, right click for the style's own. Swapped ones show in yellow and go
  into **copy**.

## Model

| | what it is | built in |
|---|---|---|
| **style** | *who plays*: the instruments, their sound, the effects | `ambient` (drone, glass pad, harp, bells), `chill` (electric piano, soft kit), `synth` (pad, pluck arp, saw lead), `chiptune` (pulse waves, noise drums), `orchestral` (strings, pizzicato, brass, timpani), `acoustic` (guitar, upright bass, flute), `darksynth` (detuned bass, resonant arp, gated snare) |
| **rhythm** | *how it moves*: meter, bpm, swing, bass / chord / drum patterns | `waltz` (3/4), `tango`, `march`, `polka`, `bossa`, and the styles' own (`stately`, `folk`, `chase`, `float`, `laidback`, `dance`, `rock`) |
| **mood** | *what is played*: scale, chords, register, density, note length, melody shape, dynamics, tempo (a multiplier on the bpm), brightness | `calm`, `happy`, `sad`, `mysterious`, `dark`, `heroic`, `action` |
| **intensity** | 0..1 - which layers play and how dense they are | |
| **seed** | which tune; same seed, same music | |
| **key** | `"C"`, `"F#"`, `"Bb"` ... | |
| **area** | a named bundle of the above | yours |
| **stinger** | event phrase pitched from the current chord; the seed varies it a little (start note, octave, pace, grace note), the same way every time for one seed | `success`, `fail`, `pickup`, `discover`, `danger`, `hit` |
| **fanfare** | a stinger that takes the whole band over for a few bars, then hands back; the seed picks its chord path, run, arpeggio and drum roll | `victory`, `defeat` |

Any style works with any rhythm and any mood. Returning to an area brings back
its theme.

Each style comes with a rhythm of its own (ambient `float`, chill `laidback`,
synth `dance`, chiptune `rock`, orchestral `stately`, acoustic `folk`,
darksynth `chase`), used until you choose one with
`music.setRhythm(name)` or `rhythm = name` in a state or area. A chosen rhythm
decides bass, chords and drums even where the mood has its own idea (a sad
tango is still a tango); only a mood without drums stays without. It also
brings bass and drums in from intensity 0.3 at the latest. Slow pads keep
holding the chord; the rhythm's chord pattern is played by instruments with a
fast attack (electric piano, arpeggio tracks). In `dance` and `rock` the
arpeggio keeps running and only the chord instrument plays the pattern.

The **theme** (melody rhythm and contour, bass groove, drum pattern, arpeggio
shape) comes from the seed alone. Mood and style decide how it is read, so
`setMood` and `setStyle` re-colour the same tune instead of replacing it.

How a piece is put together:

- **Form and endings.** Sections follow the style's form (`AABA` ...). Before a
  different section the last chord becomes the dominant; where the form closes
  there is a dominant-tonic cadence and the melody lands on the tonic. Moods
  with `pedal = true` (mysterious, dark) never resolve.
- **Intro and outro.** `music.play` puts one bar of intro before a piece (the
  accompaniment without the melody, drums counting in); `music.introBars`
  or `music.play(what, { intro = 2 })` change that, `intro = false` skips it.
  `music.stop` ends with a closing bar.
- **Breakdown.** Every second time through the form, the section before the
  last one is played without drums; they return with the fill that ends it.
- **Second voice.** Every style has a harmony track that shadows the melody a
  third below; it joins at high intensity (around 0.8).
- **Variations.** Each time a section comes back it is decorated differently
  (passing notes in the melody, another drum fill, the second half an octave
  up) and returns to the plain version every third time. Core notes stay.
- **Bass and drums.** A moving bass walks into the next chord; drums alternate
  two one-bar patterns with the same backbone.
- **Layers.** A track that intensity brings in or takes out changes on the bar
  line; an entry is announced by a short fill.
- **Humanisation.** Styles set `humanize` (0..1): notes land slightly late and
  vary in strength. ambient 0.6, chill 0.8, synth 0.2, chiptune 0.
- **Key lift.** A style with `lift = 2` plays the last section of its form two
  semitones higher (the key change before the final chorus); the next pass
  starts in the key again. synth and chiptune have it; forms of 3+ sections only.

Changes land on a musical boundary: pass `{ when = "bar" | "beat" | "now" }` to
`setArea`, `setMood`, `setStyle`, `set` and `trigger`. State changes also take
`"phrase"` (end of the 4-bar phrase) and `"section"`.

### Transitions

A change of area, style, rhythm, mood, key or seed does not cut straight to the new music: a **bridge** is played first. For one bar the band that is playing moves to the dominant of the incoming key and builds up (bass and drum roll grow, the arp climbs, the melody plays a pickup) while the tempo glides from the old one to the new one. A new style takes over on the downbeat after the bridge. The bar before the bridge, the old music thins out.

```lua
music.setArea("cave", { bars = 2 })                 -- a longer bridge (1..4 bars)
music.setArea("battle", { transition = "cut" })     -- no bridge: switch on the bar line
music.setMood("dark")                               -- mood, key and seed changes use it too
music.setMood("dark", { transition = "cut" })       -- ... unless told to cut
music.setStyle("synth", { when = "phrase" })        -- let the phrase finish first

music.transition = "cut"       -- default for area, style, rhythm, mood, key and seed changes ("bridge")
music.transitionBars = 2       -- default bridge length (1)
```

During a bridge `music.status.transition` is true and `status.letter` is `">"`.

`music.stop(seconds)` ends the same way: from the next bar line one closing bar
on the tonic chord, slowing down (`status.letter` is `"."`), then the fade.
`{ slow = 0.5 }` slows it more (0..0.8, default 0.3), `{ hold = 2 }` holds the
last chord for 2 seconds before the fade (a fermata), and
`music.stop(seconds, { outro = false })` fades at once.

## Extending

Every definition is a file of its own, loaded automatically at startup; the
file name is its name. [lib/rayproc/presets.lua](lib/rayproc/presets.lua)
documents the fields of each kind.

- [lib/rayproc/instruments/](lib/rayproc/instruments) - patches (`instruments/organ.lua` is `organ`)
- [lib/rayproc/styles/](lib/rayproc/styles) - styles
- [lib/rayproc/rhythms/](lib/rayproc/rhythms) - rhythms
- [lib/rayproc/moods/](lib/rayproc/moods) - moods
- [lib/rayproc/stingers/](lib/rayproc/stingers) - stingers and fanfares

To add one, drop in a file that returns its table:

```lua
-- lib/rayproc/instruments/organ.lua
return { wave = "pulse", width = 0.3, attack = 0.02, sustain = 0.9, release = 0.2, gain = 0.15 }
```

The folders are listed and read with `love.filesystem`, so this works on
every platform, in a fused game and in the audio thread too. `music.reload()` reads them again while the game runs: what is playing picks up the change from the next bar, an instrument at once. A file with a mistake is skipped and reported (it returns `false, errors` and calls `music.onError`).

Or add and replace definitions at runtime:

```lua
music.defineMood("spooky", { scale = "phrygianDominant", tempo = 0.7, brightness = 0.3,
  progressions = { { 1, 2, 1, 2 }, { 1, 7, 2, 1 } } })
music.definePatch("organ", { wave = "pulse", width = 0.3, attack = 0.02, sustain = 0.9, release = 0.2, gain = 0.15 })
music.defineStinger("coin", { patch = "bell", octave = 3, quantize = "now", unit = "seconds",
  notes = { { t = 0, tone = 2, dur = 0.08 }, { t = 0.07, tone = 3, dur = 0.3 } } })
music.defineStyle("mine", { rhythm = "dance", tracks = { ... } })
-- A fanfare: chords per bar, a rising or falling run, and what happens after.
music.defineStinger("gameover", { bars = 2, chords = { 4, 1 }, melody = "fall", slow = 0.5, after = "stop" })
-- Several chord paths: the seed picks one, and also varies the run, arpeggio
-- and drum roll (vary = false keeps it the same for every seed).
music.defineStinger("levelup", { chords = { { 5, 1 }, { 4, 5, 1 } }, melody = "rise" })
```

### Your own rhythm

Write it as strings, one character per 16th note. Spaces only mark the beats.

```lua
music.defineRhythm("mazurka", {
  meter  = "3/4",              -- "4/4" (default), "3/4", "2/4", "6/8" ...
  bpm    = 150,                -- beats per minute (the default; music.setBPM overrides it)
  bass   = "1_.. .... 5_..",   -- 1 root, 5 fifth, 8 octave (1..8), f = fifth below
  chords = ".... x_.o X_..",   -- x chord, X accent, o soft (only at higher intensity)
  kick   = "x... .... ....",
  snare  = ".... x... x.o.",   -- x hit, X accent, o ghost note
  hat    = "x.",               -- a short pattern repeats to fill the bar
})
music.setRhythm("mazurka")
```

- `.` is a rest and `_` makes the note before it one 16th longer.
- `o` hits, and bass notes off the beat, only play at higher intensity.
- Also available: `swing` (0.16 = late off-beats), `barsPerChord`, `openhat`.
- A mistake in a pattern raises an error naming the rhythm and the character.
- `bass`, `chords` and `drums` also take the built-in names (`groove`, `pulse`,
  `hold`, `stab`, `four`, `rock`, `half` ...) or explicit lists of hits; see
  [lib/rayproc/presets.lua](lib/rayproc/presets.lua). The built-in
  [rhythms/polka.lua](lib/rayproc/rhythms/polka.lua) is written in notation.

## Other API

`music.init{ threaded, sampleRate, bufferSize, buffers, volume, noteEvents }`
(optional; called automatically), `music.set{...}`, `setStyle`, `setRhythm`, `setKey`,
`setSeed`, `setBPM`, `setVolume`, `pause`, `resume`, `list(kind)`, `reload`, `audition`,
`setInstrument`, `setInstruments`, `tracks`,
`music.status` (bar, chord, bpm, section ...), callbacks `music.onBar`,
`onBeat`, `onNote`, `onUpcoming` (a bar's notes before they sound, with
`ahead` = seconds to go), and `music.newEngine()` for offline rendering. See the
comments in [lib/rayproc/init.lua](lib/rayproc/init.lua).

Stingers only sound while music is playing; `music.audition` works either way.

## Layout

- `composer.lua` - what to play: progressions, voicings, bass, arps, motif-based melody, drums, bridges
- `engine.lua` - when: sample-accurate sequencer, transitions, intensity, stingers
- `synth.lua`, `fx.lua` - how it sounds: oscillators, FM, noise, filter, envelopes, delay, reverb
- `thread.lua` - audio thread feeding a `QueueableSource`
- `presets.lua` - documents every kind of definition and loads the folders
- `instruments/`, `styles/`, `rhythms/`, `moods/`, `stingers/` - one definition per file
- `loader.lua` - reads every file in one of those folders (again, for `music.reload`)
- `pattern.lua` - the string notation for rhythms

## Dev tools

```bash
love . --test
```

(`love . --test bridge` runs only the tests whose name contains "bridge".)

```bash
love . --bench
```

```bash
love . --render out.wav 30 ambient dark 0.6
```

(`--render file [seconds] [style] [mood] [intensity] [seed] [key]`)

Computer-assisted development was used in the process.

Ray Proc, get it?