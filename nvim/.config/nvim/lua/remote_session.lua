-- :RemoteConnect HOST opens or resumes a remote-ssh session on HOST.
-- README.md, "Neovide and remote-ssh", tells how the parts fit together.

local M = {}

local uv = vim.uv

-- The wait for a UI on the host, in milliseconds.
local ATTACH_TIMEOUT_MS = 30000
local POLL_MS = 200

-- The host part of ssh://[user@]host[:port] or [user@]host.
local function host_of(target)
  local rest = target:gsub("^ssh://", "")
  return (rest:gsub("^[^@]*@", ""):gsub(":%d+$", ""))
end

-- vim.net._ssh names a tunnel socket nvim-ssh.<host>.<token>. Each local
-- Neovim has its own stdpath("run"), and serverlist() searches all of them.
local function tunnel_sockets(host)
  local name = "^nvim%-ssh%." .. vim.pesc((host:gsub("[^%w.-]", "_"))) .. "%.%x+$"
  local found = {}
  for _, addr in ipairs(vim.fn.serverlist { peer = true }) do
    if vim.fs.basename(addr):match(name) then found[#found + 1] = addr end
  end
  return found
end

-- Call METHOD on the server at SOCK. trust = false blocks calls back.
local function request(sock, method, ...)
  local ok, chan = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true, trust = false })
  if not ok or chan == 0 then return nil, "cannot connect to " .. sock end
  local res = { pcall(vim.rpcrequest, chan, { timeout = 5000 }, method, ...) }
  pcall(vim.fn.chanclose, chan)
  if not res[1] then return nil, tostring(res[2]) end
  return res[2]
end

local function host_call(sock, fn, ...) return request(sock, "nvim_exec_lua", ("return require('remote_session').%s(...)"):format(fn), { ... }) end

---------------------------------------------------------------- host side ----

-- Give each UI channel with no "addr" the tunnel socket SOCK.
-- :help ui-event-connect asks a UI to do this. Neovide does not.
function M.set_addr(sock)
  local n = 0
  for _, ui in ipairs(vim.api.nvim_list_uis()) do
    if ui.chan and ui.chan > 0 and not vim.api.nvim_get_chan_info(ui.chan).addr then
      vim.api.nvim_chan_set(ui.chan, { addr = sock })
      n = n + 1
    end
  end
  return { uis = #vim.api.nvim_list_uis(), set = n }
end

-- Call set_addr(SOCK) when the next UI attaches.
function M.set_addr_on_attach(sock)
  vim.api.nvim_create_autocmd("UIEnter", {
    once = true,
    callback = function()
      vim.schedule(function() M.set_addr(sock) end)
    end,
  })
end

-- The other sessions on this host with user activity, newest first.
function M.old_sessions()
  local old = {}
  for _, s in ipairs(vim.fn.serverlist { info = true }) do
    if not s.own and s.active > 0 and vim.fs.basename(s.addr):match "^nvim%-remote%.%x+$" then old[#old + 1] = s end
  end
  table.sort(old, function(a, b) return a.active > b.active end)
  return old
end

-- Move the UI to an older session. A menu asks when more than one exists.
-- relink() in vim.net._ssh keeps the UI on the same tunnel socket SOCK.
function M.reattach(sock)
  local old = M.old_sessions()
  if #old == 0 then return 0 end
  local function go(s)
    if not s then return end
    request(s.addr, "nvim_exec_lua", "require('remote_session').set_addr_on_attach(...)", { sock })
    local ok, err = pcall(vim.cmd.connect, { s.addr, magic = { file = false } })
    if not ok then return vim.notify(tostring(err), vim.log.levels.ERROR) end
    -- :connect keeps this empty session: the UI channel has detach = true.
    if #vim.api.nvim_list_uis() == 0 then vim.cmd "qall!" end
  end
  vim.schedule(function()
    if #old == 1 then return go(old[1]) end
    local fmt_ago = require("vim._core.time").fmt_ago
    vim.ui.select(vim.list_extend({ false }, old), {
      prompt = "Reattach to:",
      format_item = function(s)
        if not s then return "Keep the new session" end
        return ("%s  %s"):format(vim.fs.basename(s.addr), fmt_ago(s.active))
      end,
    }, function(s) go(s or nil) end)
  end)
  return #old
end

-- ssh starts the host Neovim with no login shell. A login zsh supplies
-- PATH and the hosts.sh variables. stdpath() needs the XDG_* values as is.
function M.import_login_env()
  local shell = vim.fn.exepath "zsh"
  if shell == "" then shell = vim.env.SHELL or "sh" end
  local ok, res = pcall(function() return vim.system({ shell, "-lc", "env -0" }, { text = true }):wait(5000) end)
  if not ok or res.code ~= 0 or not res.stdout then return end
  local skip = { _ = true, PWD = true, OLDPWD = true, SHLVL = true, VIMRUNTIME = true, MYVIMRC = true }
  for entry in vim.gsplit(res.stdout, "\0", { plain = true }) do
    local key, value = entry:match "^([%w_]+)=(.*)$"
    if key and not skip[key] and not key:match "^XDG_" and not key:match "NVIM" then
      if key == "PATH" or vim.env[key] == nil then vim.env[key] = value end
    end
  end
end

-- :connect ssh:// starts the host Neovim with this appname.
function M.is_host() return vim.env.NVIM_APPNAME == "nvim-remote" end

--------------------------------------------------------------- local side ----

-- Show MSG on the UI. With no local UI, the host shows it.
local function notify(msg, level, sock)
  if #vim.api.nvim_list_uis() == 0 and sock then
    request(sock, "nvim_exec_lua", "vim.notify(...)", { msg, level })
  else
    vim.notify(msg, level)
  end
end

-- Start the oob channel and the vault copy for HOST in the background.
local function start_side_channels(host, state)
  for _, tool in ipairs { "oob", "vault-sync" } do
    if vim.fn.executable(tool) == 1 then
      vim.system({ tool, "enabled", host }, { detach = true }, function(enabled)
        if enabled.code ~= 0 then return end
        vim.system({ tool, "up", host }, { detach = true, text = true }, function(up)
          if up.code == 0 then return end
          local msg = ("%s up %s failed: %s"):format(tool, host, vim.trim(up.stderr or ""))
          vim.schedule(function() notify(msg, vim.log.levels.WARN, state.sock) end)
        end)
      end)
    end
  end
end

-- The newest local tunnel to HOST whose host session has no UI.
local function detached_tunnel(host)
  local best, best_active
  for _, sock in ipairs(tunnel_sockets(host)) do
    local info = request(sock, "nvim_eval", "[len(nvim_list_uis()), v:useractive]")
    if info and info[1] == 0 and (not best or info[2] > best_active) then
      best, best_active = sock, info[2]
    end
  end
  return best
end

-- Poll the host through SOCK. When a UI attaches, set its "addr" and
-- call ON_ATTACH. Stop after ATTACH_TIMEOUT_MS.
local function when_attached(sock, on_attach)
  local waited = 0
  local timer = assert(uv.new_timer())
  timer:start(
    0,
    POLL_MS,
    vim.schedule_wrap(function()
      if timer:is_closing() then return end
      local info = host_call(sock, "set_addr", sock)
      waited = waited + POLL_MS
      if info and info.uis > 0 then
        timer:close()
        on_attach()
      elseif waited >= ATTACH_TIMEOUT_MS then
        timer:close()
      end
    end)
  )
end

function M.connect(target)
  local host = host_of(target)
  local state = {}
  start_side_channels(host, state)

  -- A tunnel with no UI keeps the old session at its other end.
  local tunnel = detached_tunnel(host)
  if tunnel then
    state.sock = tunnel
    host_call(tunnel, "set_addr_on_attach", tunnel)
    return vim.cmd.connect { tunnel, magic = { file = false } }
  end

  local before = {}
  for _, sock in ipairs(tunnel_sockets(host)) do
    before[sock] = true
  end
  local uri = vim.startswith(target, "ssh://") and target or ("ssh://" .. target)
  vim.cmd.connect { uri, magic = { file = false } }

  -- This Neovim owns the new tunnel and stays up with no UI.
  -- No new socket means that the user said no, or the connect failed.
  for _, sock in ipairs(tunnel_sockets(host)) do
    if not before[sock] then state.sock = sock end
  end
  if not state.sock then return end
  when_attached(state.sock, function() host_call(state.sock, "reattach", state.sock) end)
end

function M.setup()
  vim.api.nvim_create_user_command("RemoteConnect", function(cmd) M.connect(cmd.args) end, {
    nargs = 1,
    complete = function(lead)
      local ok, ssh = pcall(require, "vim.net._ssh")
      local hosts = ok and ssh.get_hosts() or {}
      return vim.tbl_filter(function(h) return vim.startswith(h, lead) end, hosts)
    end,
    desc = "Open or resume a remote-ssh session on a host",
  })
end

return M
