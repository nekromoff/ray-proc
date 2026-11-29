function love.conf(t)
  t.identity = "ray-proc-demo"
  t.version = "11.5"
  t.window.title = "Ray Proc - Procedural music generator and player demo"
  t.window.width = 980
  t.window.height = 720

  -- Dev tools (love . --test | --bench | --render) run without a window.
  for _, a in ipairs(arg or {}) do
    if a == "--test" or a == "--bench" or a == "--render" then
      t.modules.window = false
      t.modules.graphics = false
      t.modules.audio = false
      t.modules.joystick = false
    end
  end
end
