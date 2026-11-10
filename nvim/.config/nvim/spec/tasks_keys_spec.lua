local H = dofile(vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "helper.lua"))

---@param spec string|string[] one key, or a list of them
---@return string[] keys
local function keys_of(spec) return type(spec) == "table" and spec or { spec } end

---@param keys table<string, string|string[]>
---@return string[] clashes one line for each key that two names share
local function clashes(keys)
  local seen, found = {}, {}
  for _, name in ipairs(vim.fn.sort(vim.tbl_keys(keys))) do
    for _, key in ipairs(keys_of(keys[name])) do
      if seen[key] then found[#found + 1] = string.format("%s and %s both bind %s", seen[key], name, key) end
      seen[key] = name
    end
  end
  return found
end

---@return string[] maps every key the module sets outside a buffer
local function global_maps()
  local found = {}
  for _, mode in ipairs { "n", "x", "t" } do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if (map.desc or ""):find "^Tasks: " then found[#found + 1] = mode .. " " .. map.lhs end
    end
  end
  table.sort(found)
  return found
end

describe("tasks keys", function()
  local tasks

  before_each(function() tasks = H.reset() end)

  it("binds each board key once", function() assert.same({}, clashes(tasks.config.board.keys)) end)

  it("binds each picker key once", function() assert.same({}, clashes(tasks.config.keys)) end)

  it("keeps p for paste and shift-P for a new project", function()
    local keys = tasks.config.board.keys
    assert.equals("p", keys.paste)
    assert.equals("P", keys.project)
  end)

  it("keeps d for done and x for cancelled", function()
    local keys = tasks.config.board.keys
    assert.equals("d", keys.done)
    assert.equals("x", keys.cancel)
  end)

  it("names a status the config knows for each status key", function()
    local cfg = tasks.config
    assert.equals("x", cfg.done)
    assert.equals("-", cfg.cancelled)
    assert.is_true(cfg.closed[cfg.done])
    assert.is_true(cfg.closed[cfg.cancelled])
    assert.is_not_nil(cfg.names[cfg.done])
    assert.is_not_nil(cfg.names[cfg.cancelled])
  end)

  it("binds cut apart from paste and from the status keys", function()
    local keys = tasks.config.board.keys
    assert.not_equals(keys.cut, keys.paste)
    assert.not_equals(keys.cut, keys.done)
    assert.not_equals(keys.cut, keys.cancel)
  end)

  it("leaves the cursor motions free on the board", function()
    local reserved = { j = true, k = true, h = true, l = true, G = true, V = true, v = true }
    for name, spec in pairs(tasks.config.board.keys) do
      for _, key in ipairs(keys_of(spec)) do
        assert.is_nil(reserved[key], string.format("%s binds the motion key %s", name, key))
      end
    end
  end)

  it("reports a clash that a config override introduces", function()
    tasks.config.board.keys.paste = tasks.config.board.keys.cut
    assert.equals(1, #clashes(tasks.config.board.keys))
  end)

  describe("setup", function()
    after_each(function() tasks.teardown() end)

    it("maps every global key once", function()
      tasks.setup()
      local maps = global_maps()
      assert.is_true(#maps > 0)

      local seen, repeated = {}, {}
      for _, map in ipairs(maps) do
        if seen[map] then repeated[#repeated + 1] = map end
        seen[map] = true
      end
      assert.same({}, repeated)
    end)

    it("takes no key that another module already owns", function()
      vim.keymap.set("n", "<leader>kz", function() end, { desc = "Other module" })

      local before = {}
      for _, map in ipairs(vim.api.nvim_get_keymap "n") do
        before[map.lhs] = map.desc or ""
      end

      tasks.setup()

      local stolen = {}
      for _, map in ipairs(vim.api.nvim_get_keymap "n") do
        local was = before[map.lhs] or ""
        local now = map.desc or ""
        if was ~= "" and not was:find "^Tasks: " and now:find "^Tasks: " then stolen[#stolen + 1] = map.lhs end
      end

      assert.same({}, stolen)
      pcall(vim.keymap.del, "n", "<leader>kz")
    end)

    it("drops every key it set on teardown", function()
      tasks.setup()
      assert.is_true(#global_maps() > 0)
      tasks.teardown()
      assert.same({}, global_maps())
    end)

    it("registers the user command, and drops it on teardown", function()
      tasks.setup()
      assert.is_not_nil(vim.api.nvim_get_commands({}).Tasks)
      tasks.teardown()
      assert.is_nil(vim.api.nvim_get_commands({}).Tasks)
    end)

    it("opens the board on the configured key", function()
      tasks.setup()
      assert.is_true(vim.tbl_contains(global_maps(), "n " .. tasks.config.board.open_key))
    end)
  end)
end)
