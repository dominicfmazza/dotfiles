-- Headless tests for lua/clipboard.lua. Run from the config directory:
--   nvim --clean -l test/clipboard_test.lua
-- Each case loads the module again with a fake environment, a fake remote
-- module, and a fake terminal.

local root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))))
local fails, cases = 0, 0

local function check(label, want, got)
  cases = cases + 1
  if vim.deep_equal(want, got) then
    print("PASS " .. label)
  else
    fails = fails + 1
    print(("FAIL %s: want %s, got %s"):format(label, vim.inspect(want), vim.inspect(got)))
  end
end

local real = {
  executable = vim.fn.executable,
  has = vim.fn.has,
  ui_send = vim.api.nvim_ui_send,
  request = vim.tty.request,
}

-- load{ env = {...}, tools = {...}, remote = {...}, clipboard = "text"|nil }
-- returns the provider and a log of the bytes sent to the terminal.
local function load(o)
  for _, k in ipairs { "TERM", "SSH_CONNECTION", "SSH_TTY", "TMUX", "WSL_DISTRO_NAME", "DISPLAY", "WAYLAND_DISPLAY" } do
    vim.env[k] = nil
  end
  for k, v in pairs(o.env or {}) do
    vim.env[k] = v
  end
  local tools = o.tools or {}
  vim.fn.executable = function(cmd) return tools[cmd] and 1 or 0 end
  vim.fn.has = function(f)
    if f == "wsl" then return 0 end
    return real.has(f)
  end
  local sent = {}
  vim.api.nvim_ui_send = function(s) sent[#sent + 1] = s end
  vim.tty.request = function(payload, _, on_response)
    sent[#sent + 1] = payload
    if o.clipboard ~= nil then vim.schedule(function() on_response(("\027]52;c;%s\027\\"):format(vim.base64.encode(o.clipboard))) end) end
    return 0
  end
  local r = o.remote or {}
  package.loaded.remote = {
    active = function() return r.active or false end,
    copy = function(text)
      r.copied = text
      return true
    end,
    paste = function() return r.paste end,
  }
  vim.g.clipboard = nil
  vim.g.neovide = o.neovide
  if o.neovide then vim.g.clipboard = { name = "neovide" } end
  dofile(root .. "/lua/clipboard.lua")
  return vim.g.clipboard, sent, r
end

local function name(cb) return cb and (cb.name or "?") or "default" end

-- Provider selection.
check("kitty over ssh", "kitty-osc52", name(load { env = { TERM = "xterm-kitty", SSH_CONNECTION = "a b c d" } }))
check("kitty without a local tool", "kitty-osc52", name(load { env = { TERM = "xterm-kitty" } }))
check("kitty with pbcopy, local", "default", name(load { env = { TERM = "xterm-kitty" }, tools = { pbcopy = true } }))
check("other terminal over ssh", "oob", name(load { env = { TERM = "xterm-256color", SSH_TTY = "/dev/pts/1" } }))
check("tmux over ssh is oob", "oob", name(load { env = { TERM = "tmux-256color", TMUX = "x", SSH_TTY = "/dev/pts/1" }, tools = { tmux = true } }))
check("neovide keeps its provider", "neovide", name(load { neovide = true, env = { SSH_CONNECTION = "a b c d" } }))

-- Copy writes OSC 52 and caches the regtype.
local cb, sent, r = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, remote = { active = true } }
cb.copy["+"]({ "one", "two" }, "V")
check("copy sends OSC 52", { ("\027]52;c;%s\027\\"):format(vim.base64.encode "one\ntwo") }, sent)
check("copy skips oob with kitty", nil, r.copied)

-- Paste reads OSC 52 and restores the regtype of the same text.
cb, sent = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, clipboard = "one\ntwo" }
cb.copy["+"]({ "one", "two" }, "V")
check("paste: linewise yank stays linewise", { { "one", "two" }, "V" }, cb.paste["+"]())
cb.copy["+"]({ "ab", "cd" }, "\0222")
check("paste: other text is charwise", { { "one", "two" }, "v" }, cb.paste["+"]())
check("paste: the read asks for c", "\027]52;c;?\027\\", sent[#sent])

cb = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, clipboard = "x" }
cb.copy["*"]({ "x" }, "V")
cb.copy["+"]({ "x" }, "\0221")
check("paste: the cache is per register", { { "x" }, "\0221" }, cb.paste["+"]())

-- Fallbacks: no answer, then an empty clipboard.
local t0 = vim.uv.hrtime()
cb = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, remote = { active = true, paste = "from oob" } }
check("paste: no answer falls back to oob", { { "from oob" }, "v" }, cb.paste["+"]())
check("paste: the timeout is short", true, (vim.uv.hrtime() - t0) / 1e6 < 2500)

cb = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, clipboard = "", remote = { active = true, paste = "from oob" } }
check("paste: empty clipboard falls back to oob", { { "from oob" }, "v" }, cb.paste["+"]())

cb = load { env = { TERM = "xterm-kitty", SSH_TTY = "/dev/pts/1" }, clipboard = "" }
vim.fn.setreg('"', { "reg" }, "V")
check("paste: last fallback is the unnamed register", { { "reg" }, "V" }, cb.paste["+"]())

vim.fn.executable, vim.fn.has = real.executable, real.has
vim.api.nvim_ui_send, vim.tty.request = real.ui_send, real.request
print(("%d case(s), %d failure(s)"):format(cases, fails))
os.exit(fails == 0 and 0 or 1)
