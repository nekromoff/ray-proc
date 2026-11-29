-- Audio thread: owns the engine and keeps a QueueableSource fed. Runs apart
-- from the game loop so a slow frame never causes an audio dropout.
local base, commands, events, opts = ...

require("love.timer")
require("love.sound")
require("love.audio")
local ffi = require("ffi")

local engine = require(base .. ".engine").new(opts)
local source = love.audio.newQueueableSource(opts.sampleRate, 16, 2, opts.buffers)
local data = love.sound.newSoundData(opts.bufferSize, opts.sampleRate, 16, 2)
local samples = ffi.cast("int16_t*", data:getFFIPointer())
local paused = false

while true do
  local cmd = commands:pop()
  while cmd do
    if cmd.op == "quit" then
      source:stop()
      return
    elseif cmd.op == "pause" then
      paused = true
      source:pause()
    elseif cmd.op == "resume" then
      paused = false
    else
      engine:command(cmd)
    end
    cmd = commands:pop()
  end

  if not paused and not engine.idle then
    while source:getFreeBufferCount() > 0 do
      engine:render(samples, opts.bufferSize)
      source:queue(data)
    end
    if not source:isPlaying() then source:play() end
  end

  -- Hand events to the game; drop them if it is not listening.
  local list = engine:drain()
  if events:getCount() < 512 then
    for i = 1, #list do events:push(list[i]) end
  end

  love.timer.sleep(engine.idle and 0.02 or 0.004)
end
