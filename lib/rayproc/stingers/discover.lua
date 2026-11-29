-- A slow glassy arpeggio on the beat.
return { patch = "glass", octave = 2, quantize = "beat", gain = 1.3, notes = {
  { t = 0, tone = 0, dur = 6 }, { t = 2, tone = 2, dur = 6 },
  { t = 4, deg = 8, dur = 6 }, { t = 6, tone = 4, dur = 12 } } }
