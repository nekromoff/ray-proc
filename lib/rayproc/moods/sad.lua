-- A lament: minor chords over a bass that walks down, very slow and bare.
-- No drums, arpeggios reduced to slow broken chords, and a low, quiet,
-- legato melody that keeps falling and often stays silent.
return { scale = "aeolian", chordSize = 3,
  progressions = { { 1, 7, 6, 5 }, { 1, 4, 1, 5 }, { 1, 5, 6, 4 }, { 6, 4, 1, 5 } },
  tempo = 0.66, density = 0.45, gate = 1.3, contour = -0.8, leap = 0.4, rest = 0.3, register = -5,
  arpRate = 4, bass = "hold", drums = false, velocity = 0.75, brightness = 0.25, reverb = 1.4 }
