-- Runtime path for the spec run. Loads plenary, nui, and obsidian from the
-- plugin directory that `vim.pack` fills, plus the parser directory.
local site = vim.fn.stdpath "data" .. "/site"
for _, plugin in ipairs { "plenary.nvim", "nui.nvim", "obsidian.nvim" } do
  vim.opt.rtp:append(site .. "/pack/core/opt/" .. plugin)
end
vim.opt.rtp:append(site)

-- The config directory itself, so `require "tasks"` finds lua/tasks.lua.
local this = debug.getinfo(1, "S").source:sub(2)
vim.opt.rtp:prepend(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(this, ":p"))))

vim.cmd "runtime plugin/plenary.vim"
vim.o.swapfile = false
vim.o.more = false
