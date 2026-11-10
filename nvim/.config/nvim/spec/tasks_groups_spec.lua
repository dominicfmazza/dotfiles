local H = dofile(vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "helper.lua"))

describe("tasks groups", function()
  local tasks

  before_each(function() tasks = H.reset() end)

  it("pins Today and Tomorrow, with no note on disk", function()
    H.vault {}
    local groups = tasks.groups()

    assert.equals(2, #groups)
    assert.equals("Today", groups[1].suffix)
    assert.equals("Tomorrow", groups[2].suffix)
    assert.equals(0, groups[1].offset)
    assert.equals(1, groups[2].offset)
    assert.is_true(groups[1].pinned)
    assert.is_false(groups[1].exists)
  end)

  it("marks a pinned group that has a note as present", function()
    H.vault { [H.daily(0)] = H.note("daily", { "- [ ] a" }) }
    local today = H.group(tasks.groups(), tostring(os.date "%Y-%m-%d"))
    assert.is_not_nil(today)
    assert.is_true(today.exists)
    assert.equals(1, #today.tasks)
  end)

  it("shows an open project with no task", function()
    H.vault { ["Projects/empty.md"] = H.note("project", {}) }
    local group = H.group(tasks.groups(), "empty")

    assert.is_not_nil(group)
    assert.equals("project", group.kind)
    assert.equals(0, #group.tasks)
  end)

  it("hides a closed project, and shows it with all", function()
    H.vault { ["Projects/shut.md"] = H.note("finished_project", { "- [ ] a" }) }
    assert.is_nil(H.group(tasks.groups(), "shut"))
    assert.is_not_nil(H.group(tasks.groups { all = true }, "shut"))
  end)

  it("takes no group from a note that only references a task word", function()
    H.vault { ["References/r.md"] = { "# Reference", "", "prose about a task" } }
    assert.is_nil(H.group(tasks.groups(), "Reference"))
  end)

  it("shows an old daily note while it holds open work", function()
    H.vault { ["Daily Notes/2020-01-01.md"] = H.note("daily", { "- [ ] still open" }) }
    local group = H.group(tasks.groups(), "2020-01-01")
    assert.is_not_nil(group)
    assert.equals(1, #group.tasks)
  end)

  it("drops an old daily note once every task in it closes", function()
    H.vault { ["Daily Notes/2020-01-01.md"] = H.note("daily", { "- [x] done", "- [-] cancelled" }) }
    assert.is_nil(H.group(tasks.groups(), "2020-01-01"))
    assert.is_not_nil(H.group(tasks.groups { all = true }, "2020-01-01"))
  end)

  it("counts the closed tasks of a group", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [x] b", "- [-] c", "- [/] d" }) }
    local group = H.group(tasks.groups(), "p")
    assert.equals(4, #group.tasks)
    assert.equals(2, group.done)
  end)

  it("orders the pinned dailies first, then the older ones, then the projects", function()
    H.vault {
      ["Projects/zebra.md"] = H.note("project", { "- [ ] z" }),
      ["Projects/alpha.md"] = H.note("project", { "- [ ] a" }),
      ["Daily Notes/2020-01-01.md"] = H.note("daily", { "- [ ] old" }),
      ["Daily Notes/2020-06-01.md"] = H.note("daily", { "- [ ] newer" }),
    }

    local labels = vim.tbl_map(function(g) return g.label end, tasks.groups())
    assert.equals(tostring(os.date "%Y-%m-%d"), labels[1])
    assert.equals("2020-06-01", labels[3])
    assert.equals("2020-01-01", labels[4])
    assert.equals("alpha", labels[5])
    assert.equals("zebra", labels[6])
  end)

  it("orders the tasks of a group by line", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] first", "- [ ] second", "- [ ] third" }) }
    local group = H.group(tasks.groups(), "p")
    assert.equals("first", group.tasks[1].text)
    assert.equals("second", group.tasks[2].text)
    assert.equals("third", group.tasks[3].text)
  end)

  it("uses the frontmatter title as the heading", function()
    H.vault { ["Projects/slug-name.md"] = { "---", "status: project", "title: Pretty Name", "---", "", "## Tasks", "", "- [ ] a" } }
    assert.is_not_nil(H.group(tasks.groups(), "Pretty Name"))
    assert.is_nil(H.group(tasks.groups(), "slug-name"))
  end)

  it("reports the file of each group, for a write", function()
    H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
    assert.equals("Projects/p.md", H.group(tasks.groups(), "p").file)
  end)

  describe("set_group_kind", function()
    it("writes the kind to the note of the group", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      local group = H.group(tasks.groups(), "p")

      assert.is_true(tasks.set_group_kind(group, "finished_project"))
      assert.equals("status: finished_project", H.read("Projects/p.md")[2])

      tasks.invalidate()
      assert.is_nil(H.group(tasks.groups(), "p"))
    end)

    it("refuses a group with no note", function()
      H.vault {}
      local today = tasks.groups()[1]
      today.file = nil
      assert.is_false(tasks.set_group_kind(today, "finished_project"))
    end)
  end)

  describe("in_task_section", function()
    it("is true under the task heading, and false elsewhere", function()
      H.vault { ["Projects/p.md"] = { "---", "status: project", "---", "", "## Tasks", "", "- [ ] a", "", "## Notes", "", "prose" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      local bufnr = vim.api.nvim_get_current_buf()

      assert.is_true(tasks.in_task_section(bufnr, 7))
      assert.is_false(tasks.in_task_section(bufnr, 11))
      assert.is_false(tasks.in_task_section(bufnr, 1))
    end)

    it("reads the heading from the config", function()
      H.vault { ["Projects/p.md"] = { "## Backlog", "", "- [ ] a" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      local bufnr = vim.api.nvim_get_current_buf()

      assert.is_false(tasks.in_task_section(bufnr, 3))
      tasks.config.section = "Backlog"
      assert.is_true(tasks.in_task_section(bufnr, 3))
    end)

    it("ignores a heading inside a fenced code block", function()
      H.vault { ["Projects/p.md"] = { "## Tasks", "", "```md", "## Notes", "```", "", "- [ ] a" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      assert.is_true(tasks.in_task_section(vim.api.nvim_get_current_buf(), 7))
    end)
  end)

  describe("toggle_current", function()
    it("steps the status of the task under the cursor", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 7, 0 })

      tasks.toggle_current()
      assert.equals("- [/] a", vim.api.nvim_buf_get_lines(0, 6, 7, false)[1])
    end)

    it("turns a plain list item into an open task", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- plain item" }) }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 7, 0 })

      tasks.toggle_current()
      assert.equals("- [ ] plain item", vim.api.nvim_buf_get_lines(0, 6, 7, false)[1])
    end)

    it("leaves a line that is neither a task nor a list item", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "plain prose" }) }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 7, 0 })

      tasks.toggle_current()
      assert.equals("plain prose", vim.api.nvim_buf_get_lines(0, 6, 7, false)[1])
    end)
  end)

  describe("new_task_line", function()
    it("appends after the last task of the section", function()
      H.vault { ["Projects/p.md"] = { "## Tasks", "", "- [ ] one", "- [ ] two", "", "## Notes", "", "prose" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 3, 0 })

      assert.is_true(tasks.new_task_line())
      vim.cmd.stopinsert()
      assert.equals("- [ ] ", vim.api.nvim_buf_get_lines(0, 4, 5, false)[1])
    end)

    it("matches the indent and the bullet of the task above", function()
      H.vault { ["Projects/p.md"] = { "## Tasks", "", "  * [ ] nested" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 3, 0 })

      tasks.new_task_line()
      vim.cmd.stopinsert()
      assert.equals("  * [ ] ", vim.api.nvim_buf_get_lines(0, 3, 4, false)[1])
    end)

    it("takes the status given", function()
      H.vault { ["Projects/p.md"] = { "## Tasks", "", "- [ ] one" } }
      vim.cmd.edit { args = { H.abs "Projects/p.md" } }
      vim.api.nvim_win_set_cursor(0, { 3, 0 })

      tasks.new_task_line { status = "/" }
      vim.cmd.stopinsert()
      assert.equals("- [/] ", vim.api.nvim_buf_get_lines(0, 3, 4, false)[1])
    end)

    it("refuses a buffer that is not markdown", function()
      H.wipe_buffers()
      vim.cmd.enew()
      vim.bo.filetype = "lua"
      assert.is_false(tasks.new_task_line())
    end)
  end)
end)
