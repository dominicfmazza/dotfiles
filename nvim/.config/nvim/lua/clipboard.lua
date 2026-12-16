-- Copy and paste across the platforms that these dotfiles run on.
-- WSL reaches the Windows clipboard through clip.exe and powershell.exe.

local remote = require "remote"

local function has(cmd) return vim.fn.executable(cmd) == 1 end

local is_wsl = vim.fn.has "wsl" == 1 or vim.env.WSL_DISTRO_NAME ~= nil
local is_ssh = vim.env.SSH_CONNECTION ~= nil or vim.env.SSH_TTY ~= nil

-- A clipboard tool works on Linux only with a display server.
local has_local_tool = has "pbcopy" or has "termux-clipboard-set" or (vim.env.WAYLAND_DISPLAY and has "wl-copy") or (vim.env.DISPLAY and (has "xclip" or has "xsel"))

-- An SSH session uses the oob channel. OSC 52 is the fallback for copy.
local function oob_clipboard()
  local osc52 = require "vim.ui.clipboard.osc52"
  local function copy(reg)
    local fallback = osc52.copy(reg)
    return function(lines, regtype)
      local ok = remote.active() and remote.copy(table.concat(lines, "\n"))
      if not ok then fallback(lines, regtype) end
    end
  end
  -- Most terminals refuse to return the clipboard, so paste falls back to
  -- the unnamed register, as :help clipboard-osc52 shows.
  local function paste()
    local text = remote.active() and remote.paste()
    if text then return { vim.split(text, "\n", { plain = true }), "v" } end
    return { vim.fn.split(vim.fn.getreg "", "\n"), vim.fn.getregtype "" }
  end
  return {
    name = "oob",
    copy = { ["+"] = copy "+", ["*"] = copy "*" },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end

-- shpool forwards TERM, so a kitty window keeps xterm-kitty on the host.
local is_kitty = vim.env.TERM == "xterm-kitty"

-- The last copy per register, as { lines, regtype }. OSC 52 carries text
-- only. A paste of the same text gets the cached regtype back, so a
-- linewise or blockwise yank pastes as it was copied.
local last_copy = {}

local function with_regtype(reg, lines)
  local cached = last_copy[reg]
  if cached and vim.deep_equal(cached[1], lines) then return { lines, cached[2] } end
  return { lines, "v" }
end

local function unnamed() return { vim.fn.split(vim.fn.getreg "", "\n"), vim.fn.getregtype "" } end

-- kitty answers an OSC 52 read at once. The short wait limits the stall
-- when a terminal between nvim and kitty drops the request.
local OSC52_READ_MS = 1000

-- Ask the terminal for the clipboard. Return nil for no answer or an empty clipboard.
local function osc52_read(reg)
  local text
  local id = vim.tty.request(string.format("\027]52;%s;?\027\\", reg == "+" and "c" or "p"), { timeout = OSC52_READ_MS }, function(resp)
    local encoded = resp:match "\027%]52;%w?;([A-Za-z0-9+/=]*)"
    if not encoded then return end
    text = vim.base64.decode(encoded)
    return true
  end)
  vim.wait(OSC52_READ_MS, function() return text ~= nil end, 10)
  pcall(vim.api.nvim_del_autocmd, id)
  if text == "" then return nil end
  return text
end

-- kitty reads and writes OSC 52 with no prompt. A copy goes to the clipboard
-- of the machine that runs kitty. A paste falls back to oob, then to the
-- unnamed register.
local function kitty_clipboard()
  local osc52 = require "vim.ui.clipboard.osc52"
  local function copy(reg)
    local write = osc52.copy(reg)
    return function(lines, regtype)
      last_copy[reg] = { lines, regtype }
      write(lines)
    end
  end
  local function paste(reg)
    return function()
      local text = osc52_read(reg)
      if not text and remote.active() then text = remote.paste() end
      if text then return with_regtype(reg, vim.split(text, "\n", { plain = true })) end
      return unnamed()
    end
  end
  return {
    name = "kitty-osc52",
    copy = { ["+"] = copy "+", ["*"] = copy "*" },
    paste = { ["+"] = paste "+", ["*"] = paste "*" },
  }
end

-- Neovide sets a provider that uses the clipboard of the Neovide machine.
if vim.g.neovide then
elseif is_wsl then
  vim.g.clipboard = {
    name = "WslClipboard",
    copy = {
      ["+"] = "clip.exe",
      ["*"] = "clip.exe",
    },
    paste = {
      ["+"] = 'powershell.exe -c [Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
      ["*"] = 'powershell.exe -c [Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
    },
    cache_enabled = 0,
  }
elseif is_kitty and (is_ssh or not has_local_tool) then
  vim.g.clipboard = kitty_clipboard()
elseif is_ssh or not has_local_tool then
  vim.g.clipboard = oob_clipboard()
end

vim.opt.clipboard = "unnamedplus"
