-- Up the chord in quick bell notes, landing an octave up.
return { patch = "bell", octave = 2, quantize = "step", notes = {
  { t = 0, tone = 0, dur = 2 }, { t = 1, tone = 1, dur = 2 },
  { t = 2, tone = 2, dur = 2 }, { t = 3, tone = 3, dur = 8, vel = 1 } } }
