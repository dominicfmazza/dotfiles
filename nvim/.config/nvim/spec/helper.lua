--- Shared helpers for the tasks specs. Every spec runs against a real vault
--- in a temp directory, so the parse, write, and scan paths all run for real.
local H = {}

---@type string? the vault of the current spec
H.root = nil

---@param files table<string, string[]>? lines, keyed by the path in the vault
---@return string root the new vault, which `OBSIDIAN_VAULT_ROOT` now names
function H.vault(files)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  vim.env.OBSIDIAN_VAULT_ROOT = root
  H.root = root

  for rel, lines in pairs(files or {}) do
    H.write(root, rel, lines)
  end

  require("tasks").invalidate()
  return root
end

---@param rel string path relative to the root. Makes the parent directory.
---@return string abs
function H.write(root, rel, lines)
  local abs = vim.fs.joinpath(root, rel)
  vim.fn.mkdir(vim.fs.dirname(abs), "p")
  vim.fn.writefile(lines, abs)
  return abs
end

---@param rel string path relative to the vault root
---@return string[] lines empty when the note does not exist
function H.read(rel)
  local abs = H.abs(rel)
  if not vim.uv.fs_stat(abs) then return {} end
  return vim.fn.readfile(abs)
end

---@param rel string path relative to the vault root
---@return string abs
function H.abs(rel) return vim.fs.joinpath(H.vault_root(), rel) end

-- Plenary swaps the global `assert` for one that returns 3 values, which a
-- trailing argument position would pass on.
function H.vault_root()
  local root = H.root
  if type(root) ~= "string" then error "no vault: call H.vault first" end
  return root
end

---@param kind string the note kind, written to the `status` field
---@param tasks string[]? raw task lines
function H.note(kind, tasks)
  local lines = { "---", "status: " .. kind, "---", "", "## Tasks", "" }
  vim.list_extend(lines, tasks or {})
  return lines
end

--- Drop every buffer, so a later spec never reads a stale one.
function H.wipe_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
  end
end

--- Reload the module with no cache and no buffers.
---@return table tasks
function H.reset()
  H.wipe_buffers()
  package.loaded.tasks = nil
  local tasks = require "tasks"
  tasks.invalidate()
  -- Two writes inside the real window would share one stat.
  tasks.config.cache_ms = 0
  return tasks
end

---@return string date today, in the format the module writes
function H.today() return tostring(os.date "%Y-%m-%d") end

---@param offset integer days from today
---@return string rel the daily note path
function H.daily(offset)
  local stamp = os.time() + (offset or 0) * 86400
  return vim.fs.joinpath("Daily Notes", tostring(os.date("%Y-%m-%d", stamp)) .. ".md")
end

---@param text string matched as a plain substring of the task text
---@return table? task
function H.find(tasks, text)
  for _, task in ipairs(tasks) do
    if task.text:find(text, 1, true) then return task end
  end
  return nil
end

---@param label string the group heading text
---@return table? group
function H.group(groups, label)
  for _, group in ipairs(groups) do
    if group.label == label then return group end
  end
  return nil
end

return H
