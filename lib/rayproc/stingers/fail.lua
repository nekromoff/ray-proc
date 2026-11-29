-- Down the chord on the pluck, ending on a sour flat second.
return { patch = "pluck", octave = 1, quantize = "step", gain = 1.2, notes = {
  { t = 0, tone = 3, dur = 2 }, { t = 2, tone = 2, dur = 2 },
  { t = 4, tone = 1, dur = 2 }, { t = 6, semi = 1, dur = 8, vel = 1 } } }
