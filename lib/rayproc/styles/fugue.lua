-- A four-part fugue on the harpsichord. The seed's tune is the subject: the
-- voices enter with it one by one (E), pass pieces of it around (P), bring it
-- back in the dominant key (M) and upside down from the sixth step (N), and
-- crowd in with it over the bass at half speed before the final chord (S).
-- No track has a `from`: every voice is always there, and the intensity
-- decides how much of it is heard - the bare subject entries at the bottom,
-- then the countersubject, then all four parts.
return {
  rhythm = "stately", humanize = 0.25, gain = 0.85,
  forms = { "EPMPNPS" },
  subject = { bars = 2 },
  sections = {
    E = { kind = "exposition" },
    P = { kind = "episode", bars = 4 },
    M = { kind = "entry", voices = { 2, 3 }, lift = 7 },
    N = { kind = "entry", voices = { 3, 1 }, at = 5, invert = true },
    S = { kind = "stretto", gap = 1, augment = true },
  },
  delay = { beats = 1, feedback = 0.15, level = 0.05 },
  reverb = { size = 0.7, damp = 0.35, level = 0.55 },
  tracks = {
    { name = "soprano", role = "voice", patch = "harpsichord", octave = 1, offset = 5, pan = 0.35, layered = true },
    { name = "alto", role = "voice", patch = "harpsichord", octave = 1, offset = 1, pan = -0.3, gain = 0.95, layered = true },
    { name = "tenor", role = "voice", patch = "harpsichord", octave = 0, offset = 4, pan = 0.15, gain = 0.95, layered = true },
    { name = "bass", role = "voice", patch = "harpsichord", octave = 0, offset = -1, pan = -0.1, gain = 1.1, layered = true },
  },
}
