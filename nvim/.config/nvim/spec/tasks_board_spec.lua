local H = dofile(vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "helper.lua"))

---@param key string the lhs, as the config spells it
local function press(key) vim.api.nvim_feedkeys(vim.keycode(key), "x", false) end

---@return string every board line, joined
local function board_text() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end

--- Wait for the first paint. `board_render` fills the window on a later tick.
local function board_ready()
  local ok = vim.wait(2000, function() return not board_text():find("Reading the vault", 1, true) end, 10)
  assert.is_true(ok, "the board never painted")
end

---@param label string the group heading
---@return integer row of the heading itself
local function goto_group(label)
  board_ready()
  for row = 1, vim.api.nvim_buf_line_count(0) do
    local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
    if line:find("┄", 1, true) and line:find(label, 1, true) then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      return row
    end
  end
  error("no heading for " .. label)
end

---@param label string the group heading
---@return integer row of the first task under that heading
local function goto_task(label)
  local head = goto_group(label)
  for row = head + 1, vim.api.nvim_buf_line_count(0) do
    local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
    if line:find("┄", 1, true) or not line:find "%S" then break end
    if not line:find("󰗡", 1, true) then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      return row
    end
  end
  error("no task row under " .. label)
end

describe("tasks board", function()
  local tasks

  before_each(function()
    tasks = H.reset()
    tasks.config.board.size = { width = 80, height = 20 }
  end)

  after_each(function()
    tasks.teardown()
    H.wipe_buffers()
  end)

  it("opens and closes on the toggle", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
    tasks.setup()

    tasks.board_toggle()

    board_ready()
    assert.equals("obsidian-tasks", vim.bo.filetype)

    tasks.board_toggle()

    board_ready()
    assert.not_equals("obsidian-tasks", vim.bo.filetype)
  end)

  it("shows a group heading and its tasks", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] first task", "- [ ] second task" }) }
    tasks.setup()
    tasks.board_toggle()
    board_ready()

    local text = board_text()
    assert.is_truthy(text:find("first task", 1, true))
    assert.is_truthy(text:find("second task", 1, true))
  end)

  it("shows a closed task, because the filter works on groups", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] alpha", "- [x] omega" }) }
    tasks.setup()
    tasks.board_toggle()
    board_ready()

    local text = board_text()
    assert.is_truthy(text:find("alpha", 1, true))
    assert.is_truthy(text:find("omega", 1, true))
    -- The heading count reports 1 of 2 closed.
    assert.is_truthy(text:find("1/2", 1, true))
  end)

  it("hides a closed project until the filter turns off", function()
    H.vault {
      ["Projects/live.md"] = H.note("project", { "- [ ] keep me" }),
      ["Projects/shut.md"] = H.note("finished_project", { "- [ ] hidden task" }),
    }
    tasks.setup()
    tasks.board_toggle()
    board_ready()

    assert.is_truthy(board_text():find("keep me", 1, true))
    assert.is_nil(board_text():find("hidden task", 1, true))

    press(tasks.config.board.keys.filter)
    assert.is_truthy(board_text():find("hidden task", 1, true))
  end)

  describe("the done key", function()
    it("writes the done status and the date to the task row", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] ship it" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      goto_task "p"

      press(tasks.config.board.keys.done)
      assert.equals("- [x] ship it ✅ " .. H.today(), H.read("Projects/p.md")[7])
    end)

    it("writes the done status to every task under a heading", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [/] b" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      goto_group "p"

      press(tasks.config.board.keys.done)
      local lines = H.read "Projects/p.md"
      assert.equals("x", lines[7]:match "%[(.)%]")
      assert.equals("x", lines[8]:match "%[(.)%]")
    end)
  end)

  describe("the cancel key", function()
    it("writes the cancelled status to the task row", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] drop it" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      goto_task "p"

      press(tasks.config.board.keys.cancel)
      assert.equals("- [-] drop it ✅ " .. H.today(), H.read("Projects/p.md")[7])
    end)

    it("leaves the other tasks of the note alone", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] first", "- [ ] second" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      goto_task "p"

      press(tasks.config.board.keys.cancel)
      local lines = H.read "Projects/p.md"
      assert.equals("-", lines[7]:match "%[(.)%]")
      assert.equals(" ", lines[8]:match "%[(.)%]")
    end)
  end)

  it("steps the status on the toggle key", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
    tasks.setup()
    tasks.board_toggle()
    board_ready()
    goto_task "p"

    press(tasks.config.board.keys.toggle)
    assert.equals("/", H.read("Projects/p.md")[7]:match "%[(.)%]")
  end)

  describe("cut and paste", function()
    it("cuts on the cut key, and pastes into another group", function()
      H.vault {
        ["Projects/from.md"] = H.note("project", { "- [/] carry me" }),
        ["Projects/to.md"] = H.note("project", { "- [ ] already here" }),
      }
      tasks.setup()
      tasks.board_toggle()
      board_ready()

      goto_task "from"
      press(tasks.config.board.keys.cut)
      assert.equals(1, #tasks.clipboard())
      assert.equals(6, #H.read "Projects/from.md")

      goto_task "to"
      press(tasks.config.board.keys.paste)

      local moved = tasks.parse_file(H.vault_root(), "Projects/to.md")
      local carried = H.find(moved, "carry me")
      assert.is_not_nil(carried)
      assert.equals("/", carried.status)
    end)

    it("creates no project note on the paste key", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      goto_task "p"

      local before = tasks.scan(H.vault_root())
      press(tasks.config.board.keys.paste)
      assert.equals(#before, #tasks.scan(H.vault_root()))
    end)
  end)

  describe("cursor", function()
    ---@return string the text of the board line under the cursor
    local function cursor_line()
      local row = vim.api.nvim_win_get_cursor(0)[1]
      return vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
    end

    it("stays on its task across the filter and the refresh keys", function()
      H.vault {
        ["Projects/xray.md"] = H.note("project", { "- [ ] alpha task" }),
        ["Projects/zulu.md"] = H.note("project", { "- [ ] zulu task" }),
      }
      tasks.setup()
      tasks.board_toggle()
      board_ready()

      -- The toggle key saves the cursor on xray.
      goto_task "xray"
      press(tasks.config.board.keys.toggle)

      goto_task "zulu"
      press(tasks.config.board.keys.refresh)
      assert.is_truthy(cursor_line():find("zulu task", 1, true))

      press(tasks.config.board.keys.filter)
      assert.is_truthy(cursor_line():find("zulu task", 1, true))
    end)

    it("forgets the old heading after a visual cut", function()
      H.vault {
        ["Projects/xray.md"] = H.note("project", { "- [ ] alpha task" }),
        ["Projects/zulu.md"] = H.note("project", { "- [ ] bravo one", "- [ ] bravo two", "- [ ] bravo three" }),
      }
      tasks.setup()
      tasks.board_toggle()
      board_ready()

      -- A refresh on the xray heading saves that heading.
      goto_group "xray"
      press(tasks.config.board.keys.refresh)

      local row = goto_task "zulu"
      press("V" .. tasks.config.board.keys.cut)
      assert.equals(1, #tasks.clipboard())
      assert.equals(row, vim.api.nvim_win_get_cursor(0)[1])
      assert.is_falsy(cursor_line():find("┄", 1, true))
    end)

    it("lands on the heading of an empty group", function()
      -- The heading and the "no tasks" row both hold the group. The cursor
      -- takes the first of the two.
      local files = { ["Projects/zz-empty.md"] = H.note("project", {}) }
      for i = 1, 30 do
        local rows = {}
        for k = 1, 5 do
          rows[k] = string.format("- [ ] task %d.%d", i, k)
        end
        files[string.format("Projects/p%02d.md", i)] = H.note("project", rows)
      end
      H.vault(files)
      tasks.config.board.size = { width = 80, height = 40 }
      tasks.setup()
      tasks.board_toggle()
      board_ready()

      goto_group "zz-empty"
      press(tasks.config.board.keys.refresh)
      assert.is_truthy(cursor_line():find("┄", 1, true), "cursor left the heading: " .. cursor_line())
    end)
  end)

  it("jumps to the Today group on the group key", function()
    H.vault {
      [H.daily(0)] = H.note("daily", { "- [ ] today task" }),
      ["Projects/p.md"] = H.note("project", { "- [ ] project task" }),
    }
    tasks.setup()
    tasks.board_toggle()
    board_ready()

    press(tasks.config.board.keys.group)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
    assert.is_truthy(line:find("Today", 1, true))
  end)

  it("closes on the close key", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
    tasks.setup()
    tasks.board_toggle()
    board_ready()
    assert.equals("obsidian-tasks", vim.bo.filetype)

    press "q"
    assert.not_equals("obsidian-tasks", vim.bo.filetype)
  end)

  describe("the help popup", function()
    it("opens and closes on the help key", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()

      assert.is_false(tasks.help_open())
      press(tasks.config.board.keys.help)
      assert.is_true(tasks.help_open())

      press(tasks.config.board.keys.help)
      assert.is_false(tasks.help_open())
    end)

    it("lists the done key and the cancel key", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      press(tasks.config.board.keys.help)

      local text
      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        local lines = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
        if lines:find("On a task", 1, true) then text = lines end
      end

      assert.is_not_nil(text)
      assert.is_truthy(text:find("mark done", 1, true))
      assert.is_truthy(text:find("mark cancelled", 1, true))
      tasks.help_close()
    end)

    it("closes the popup first, then the board, on the close key", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      tasks.setup()
      tasks.board_toggle()
      board_ready()
      press(tasks.config.board.keys.help)

      press "q"
      assert.is_false(tasks.help_open())
      assert.equals("obsidian-tasks", vim.bo.filetype)

      press "q"
      assert.not_equals("obsidian-tasks", vim.bo.filetype)
    end)
  end)

  it("drops the board and the popup on teardown", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
    tasks.setup()
    tasks.board_toggle()
    board_ready()
    tasks.help_toggle(50, "board")

    tasks.teardown()
    assert.is_false(tasks.help_open())
  end)
end)
