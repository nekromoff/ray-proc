-- Horror: a diminished tonic chord with a semitone cluster, harmony that
-- lurches by a tritone, queasy detuned pads low down. The unease is in the
-- harmony; the melody above it stays in tune and singable: sparse, falling,
-- mostly by step, and kept off the two harshest notes of the scale (the
-- flat 2nd and flat 5th) except where the chord itself calls for them.
-- Slow heartbeat, huge reverb.
return { scale = "locrian", chordSize = 3, padAdd = { 1 }, dissonant = true, pedal = true, octave = -1,
  melody = { 1, 3, 4, 6, 7 },
  progressions = { { 1, 1, 5, 1 }, { 1, 5, 1, 5 }, { 1, 2, 1, 5 }, { 1, 1, 1, 5 } },
  tempo = 0.62, density = 0.4, gate = 1.4, contour = -0.3, leap = 1.2, rest = 0.5, register = 7,
  arpRate = 4, bass = "hold", drums = "pulse", velocity = 0.9, brightness = 0.22, reverb = 1.7, detune = 2.8 }
