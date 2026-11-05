local highlight_yank_group = vim.api.nvim_create_augroup("kickstart-highlight-yank", { clear = true })
vim.api.nvim_create_autocmd("TextYankPost", {
  desc = "Highlight when yanking (copying) text",
  group = highlight_yank_group,
  callback = function() vim.hl.hl_op { timeout = 100 } end,
})

vim.api.nvim_create_autocmd("TextPutPost", {
  desc = "Highlight when putting (pasting) text",
  group = highlight_yank_group,
  callback = function() vim.hl.hl_op { timeout = 100 } end,
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = { "help", "man", "terminal", "qf" },
  command = "wincmd L",
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = { "gitcommit", "gitrebase", "gitconfig" },
  command = "set bufhidden=delete",
})

local function file_exists_in_cwd(filename)
  local cwd = vim.fn.getcwd()
  local full_path = cwd .. "/" .. filename

  -- Check if the file exists using vim.loop.fs_stat
  local stat = vim.uv.fs_stat(full_path)
  if stat and stat.type == "file" then
    return true
  else
    return false
  end
end

vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("MyFileOpenGroup", { clear = true }),
  callback = function(_)
    if file_exists_in_cwd "CMakeLists.txt" then
      vim.g.current_compiler = "cmake"

      vim.opt.makeprg = "cmake $*"

      vim.opt.errorformat = {
        "%-G%f:%s:,",
        "%f:%l:%c: %trror: %m,",
        "%f:%l:%c: %tarning: %m,",
        "%I%f:%l:%c: note: %m,",
        "%f:%l:%c: %m,",
        "%f:%l: %trror: %m,",
        "%f:%l: %tarning: %m,",
        "%I%f:%l: note: %m,",
        "%f:%l: %m",
      }
    end
  end,
})

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.server_capabilities then client.server_capabilities.semanticTokensProvider = nil end
  end,
})
-- Auto resize splits when the terminal's window is resized
vim.api.nvim_create_autocmd({ "VimResized", "WinClosed" }, {
  command = "wincmd =",
})

-- shpool replays no kitty keyboard flags on a reattach, so the new kitty
-- window has flags 0. CSI = 3 ; 1 u sets flags 3, the flags that the Nvim
-- TUI pushes at start. A reattach resizes the pty before shpool sends the
-- restore buffer to the client, so a write at the resize can arrive before
-- the client does. The second write comes after the restore buffer.
if vim.env.SHPOOL_SESSION_NAME and vim.env.TERM == "xterm-kitty" and vim.api.nvim_ui_send then
  local function set_flags() vim.api.nvim_ui_send "\027[=3;1u" end
  vim.api.nvim_create_autocmd({ "VimResized", "FocusGained" }, {
    group = vim.api.nvim_create_augroup("shpool-kitty-keyboard", { clear = true }),
    callback = function()
      set_flags()
      vim.defer_fn(set_flags, 300)
    end,
  })
end
