-- Two quick high bell notes, in seconds (does not wait for the beat).
return { patch = "bell", octave = 3, quantize = "now", unit = "seconds", gain = 0.8, notes = {
  { t = 0, tone = 2, dur = 0.08 }, { t = 0.07, tone = 3, dur = 0.3 } } }
