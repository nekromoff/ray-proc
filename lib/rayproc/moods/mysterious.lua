-- Unresolved and shadowy: a minor chord with a major 7th on top (the
-- "detective" chord) drifting to other minor-key seventh chords over a held
-- bass note, never reaching a cadence. Slow arpeggios, a soft sparse melody
-- with odd leaps, faint heartbeat, lots of reverb.
return { scale = "harmonicMinor", chordSize = 4, pedal = true,
  progressions = { { 1, 4, 1, 6 }, { 1, 6, 1, 4 }, { 1, 1, 4, 1 }, { 1, 6, 4, 1 } },
  tempo = 0.8, density = 0.5, gate = 1.2, contour = -0.2, leap = 1.6, rest = 0.3,
  arpRate = 2, bass = "hold", drums = "pulse", velocity = 0.8, brightness = 0.35, reverb = 1.5, detune = 1.4 }
