local H = dofile(vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "helper.lua"))

describe("tasks write", function()
  local tasks

  before_each(function() tasks = H.reset() end)

  describe("set_status", function()
    it("writes the status given", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.equals("/", tasks.set_status(H.abs "Projects/p.md", 7, "/"))
      assert.equals("- [/] a", H.read("Projects/p.md")[7])
    end)

    it("steps through the order with no status", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      local abs = H.abs "Projects/p.md"

      assert.equals("/", tasks.set_status(abs, 7))
      assert.equals("x", tasks.set_status(abs, 7))
      assert.equals("-", tasks.set_status(abs, 7))
      assert.equals(" ", tasks.set_status(abs, 7))
    end)

    it("starts the cycle over for a status outside the order", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [?] a" }) }
      assert.equals(" ", tasks.set_status(H.abs "Projects/p.md", 7))
    end)

    it("stamps the done date when a task closes", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] ship it" }) }
      tasks.set_status(H.abs "Projects/p.md", 7, "x")
      assert.equals("- [x] ship it ✅ " .. H.today(), H.read("Projects/p.md")[7])
    end)

    it("stamps the done date for the cancelled status too", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] drop it" }) }
      tasks.set_status(H.abs "Projects/p.md", 7, "-")
      assert.equals("- [-] drop it ✅ " .. H.today(), H.read("Projects/p.md")[7])
    end)

    it("stamps the done date once, not twice", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [x] a ✅ 2026-01-01" }) }
      tasks.set_status(H.abs "Projects/p.md", 7, "-")
      assert.equals("- [-] a ✅ 2026-01-01", H.read("Projects/p.md")[7])
    end)

    it("strips the done date when a task reopens", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [x] a ✅ 2026-01-01" }) }
      tasks.set_status(H.abs "Projects/p.md", 7, " ")
      assert.equals("- [ ] a", H.read("Projects/p.md")[7])
    end)

    it("leaves the other fields in place", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a 📅 2026-02-01 #work" }) }
      tasks.set_status(H.abs "Projects/p.md", 7, "x")
      assert.equals("- [x] a 📅 2026-02-01 #work ✅ " .. H.today(), H.read("Projects/p.md")[7])
    end)

    it("skips the done date when the config turns it off", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      tasks.config.done_date = false
      tasks.set_status(H.abs "Projects/p.md", 7, "x")
      assert.equals("- [x] a", H.read("Projects/p.md")[7])
    end)

    it("keeps the indent and the bullet", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] parent", "  * [ ] child" }) }
      tasks.set_status(H.abs "Projects/p.md", 8, "/")
      assert.equals("  * [/] child", H.read("Projects/p.md")[8])
    end)

    it("returns nil for a line that holds no task", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      local abs = H.abs "Projects/p.md"
      assert.is_nil(tasks.set_status(abs, 5, "x"))
      assert.is_nil(tasks.set_status(abs, 999, "x"))
    end)
  end)

  describe("set_status_many", function()
    it("writes one status to every task given", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [/] b", "- [x] c" }) }
      local found = tasks.collect()
      assert.equals(3, tasks.set_status_many(found, "-"))

      local lines = H.read "Projects/p.md"
      for row = 7, 9 do
        assert.equals("-", lines[row]:match "^%- %[(.)%]")
      end
    end)

    it("cycles each task from its own status with no status", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [/] b" }) }
      tasks.set_status_many(tasks.collect(), nil)

      local lines = H.read "Projects/p.md"
      assert.equals("- [/] a", lines[7])
      assert.equals("x", lines[8]:match "^%- %[(.)%]")
    end)

    it("spans more than one note in one call", function()
      H.vault {
        ["Projects/a.md"] = H.note("project", { "- [ ] one" }),
        ["Projects/b.md"] = H.note("project", { "- [ ] two" }),
      }
      assert.equals(2, tasks.set_status_many(tasks.collect(), "x"))
      assert.equals("x", H.read("Projects/a.md")[7]:match "%[(.)%]")
      assert.equals("x", H.read("Projects/b.md")[7]:match "%[(.)%]")
    end)

    it("counts nothing for an empty list", function() assert.equals(0, tasks.set_status_many({}, "x")) end)
  end)

  describe("set_text", function()
    it("replaces the text, keeping the indent, bullet, and status", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "  * [/] old text" }) }
      assert.is_true(tasks.set_text(H.abs "Projects/p.md", 7, "new text"))
      assert.equals("  * [/] new text", H.read("Projects/p.md")[7])
    end)

    it("trims the text given", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] old" }) }
      tasks.set_text(H.abs "Projects/p.md", 7, "   padded   ")
      assert.equals("- [ ] padded", H.read("Projects/p.md")[7])
    end)

    it("refuses an empty text", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] keep" }) }
      assert.is_false(tasks.set_text(H.abs "Projects/p.md", 7, "   "))
      assert.equals("- [ ] keep", H.read("Projects/p.md")[7])
    end)

    it("refuses a line that holds no task", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.is_false(tasks.set_text(H.abs "Projects/p.md", 5, "nope"))
      assert.is_false(tasks.set_text(H.abs "Projects/p.md", 999, "nope"))
    end)
  end)

  describe("delete_many", function()
    it("drops the lines given, and leaves the rest", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [ ] b", "- [ ] c" }) }
      local found = tasks.collect()
      local drop = { H.find(found, "a"), H.find(found, "c") }

      assert.equals(2, tasks.delete_many(drop))
      local lines = H.read "Projects/p.md"
      assert.equals("- [ ] b", lines[7])
      assert.equals(7, #lines)
    end)

    it("drops a run of lines without a shift error", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [ ] b", "- [ ] c", "- [ ] d" }) }
      assert.equals(4, tasks.delete_many(tasks.collect()))
      assert.equals(6, #H.read "Projects/p.md")
    end)

    it("spans more than one note", function()
      H.vault {
        ["Projects/a.md"] = H.note("project", { "- [ ] one" }),
        ["Projects/b.md"] = H.note("project", { "- [ ] two" }),
      }
      assert.equals(2, tasks.delete_many(tasks.collect()))
      assert.equals(6, #H.read "Projects/a.md")
      assert.equals(6, #H.read "Projects/b.md")
    end)

    it("counts nothing for an empty list", function() assert.equals(0, tasks.delete_many {}) end)
  end)

  describe("set_front_field", function()
    it("rewrites a field that exists", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.is_true(tasks.set_front_field(H.abs "Projects/p.md", "status", "finished_project"))
      assert.equals("status: finished_project", H.read("Projects/p.md")[2])
    end)

    it("adds a field that is absent", function()
      H.vault { ["Projects/p.md"] = { "---", "status: project", "---", "", "# p" } }
      assert.is_true(tasks.set_front_field(H.abs "Projects/p.md", "title", "New Title"))

      local lines = H.read "Projects/p.md"
      assert.equals("title: New Title", lines[3])
      assert.equals("---", lines[4])
    end)

    it("adds a frontmatter block to a note that has none", function()
      H.vault { ["Projects/p.md"] = { "# Heading", "", "- [ ] a" } }
      assert.is_true(tasks.set_front_field(H.abs "Projects/p.md", "status", "project"))

      local lines = H.read "Projects/p.md"
      assert.equals("---", lines[1])
      assert.equals("status: project", lines[2])
      assert.equals("---", lines[3])
      assert.equals("# Heading", lines[5])
    end)

    it("refuses an empty note", function()
      local root = H.vault {}
      local abs = H.write(root, "Projects/empty.md", {})
      assert.is_false(tasks.set_front_field(abs, "status", "project"))
    end)
  end)

  describe("set_note_status and set_note_title", function()
    it("writes the kind to the configured field", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.is_true(tasks.set_note_status(H.abs "Projects/p.md", "cancelled_project"))
      assert.equals("status: cancelled_project", H.read("Projects/p.md")[2])
    end)

    it("writes the title, so the file name stays", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.is_true(tasks.set_note_title(H.abs "Projects/p.md", "Nice Name"))

      local lines = H.read "Projects/p.md"
      assert.equals("title: Nice Name", lines[3])
      assert.is_true(vim.uv.fs_stat(H.abs "Projects/p.md") ~= nil)
    end)

    it("refuses an empty title", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      assert.is_false(tasks.set_note_title(H.abs "Projects/p.md", "  "))
    end)
  end)

  describe("add_to", function()
    it("appends under the task heading", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] first" }) }
      assert.is_true(tasks.add_to(H.abs "Projects/p.md", "second", { quiet = true }))

      local found = tasks.parse_file(H.vault_root(), "Projects/p.md")
      assert.equals(2, #found)
      assert.equals("second", found[2].text)
    end)

    it("takes the status given", function()
      H.vault { ["Projects/p.md"] = H.note("project", {}) }
      tasks.add_to(H.abs "Projects/p.md", "doing", { status = "/", quiet = true })
      assert.equals("/", tasks.parse_file(H.vault_root(), "Projects/p.md")[1].status)
    end)

    it("refuses an empty text", function()
      H.vault { ["Projects/p.md"] = H.note("project", {}) }
      assert.is_false(tasks.add_to(H.abs "Projects/p.md", "  ", { quiet = true }))
    end)

    it("refuses a note that does not exist", function()
      H.vault {}
      assert.is_false(tasks.add_to(H.abs "Projects/absent.md", "a", { quiet = true }))
    end)

    it("stamps the created date when the config asks for it", function()
      H.vault { ["Projects/p.md"] = H.note("project", {}) }
      tasks.config.created_date = true
      tasks.add_to(H.abs "Projects/p.md", "stamped", { quiet = true })
      assert.equals("stamped ➕ " .. H.today(), tasks.parse_file(H.vault_root(), "Projects/p.md")[1].text)
    end)

    it("skips the created date with raw, which a paste uses", function()
      H.vault { ["Projects/p.md"] = H.note("project", {}) }
      tasks.config.created_date = true
      tasks.add_to(H.abs "Projects/p.md", "plain", { raw = true, quiet = true })
      assert.equals("plain", tasks.parse_file(H.vault_root(), "Projects/p.md")[1].text)
    end)
  end)

  describe("cut and paste", function()
    it("removes the tasks and holds them", function()
      H.vault { ["Projects/a.md"] = H.note("project", { "- [ ] one", "- [/] two" }) }
      assert.equals(2, tasks.cut(tasks.collect()))

      assert.equals(6, #H.read "Projects/a.md")
      local held = tasks.clipboard()
      assert.equals(2, #held)
      assert.equals("one", held[1].text)
      assert.equals(" ", held[1].status)
      assert.equals("/", held[2].status)
    end)

    it("counts nothing and holds nothing for an empty list", function()
      H.vault { ["Projects/a.md"] = H.note("project", { "- [ ] one" }) }
      assert.equals(0, tasks.cut {})
      assert.equals(0, #tasks.clipboard())
    end)

    it("moves a task between notes, keeping the status and the text", function()
      H.vault {
        ["Projects/from.md"] = H.note("project", { "- [/] carry me 📅 2026-03-01" }),
        ["Projects/to.md"] = H.note("project", {}),
      }

      tasks.cut(tasks.collect())
      assert.equals(1, tasks.paste(H.abs "Projects/to.md"))

      local moved = tasks.parse_file(H.vault_root(), "Projects/to.md")[1]
      assert.equals("/", moved.status)
      assert.equals("carry me 📅 2026-03-01", moved.text)
      assert.equals(6, #H.read "Projects/from.md")
    end)

    it("empties the clipboard after a paste", function()
      H.vault {
        ["Projects/from.md"] = H.note("project", { "- [ ] a" }),
        ["Projects/to.md"] = H.note("project", {}),
      }
      tasks.cut(tasks.collect())
      tasks.paste(H.abs "Projects/to.md")
      assert.equals(0, #tasks.clipboard())
    end)

    it("holds the clipboard with keep, so a paste can repeat", function()
      H.vault {
        ["Projects/from.md"] = H.note("project", { "- [ ] a" }),
        ["Projects/one.md"] = H.note("project", {}),
        ["Projects/two.md"] = H.note("project", {}),
      }
      tasks.cut(tasks.collect())
      assert.equals(1, tasks.paste(H.abs "Projects/one.md", { keep = true }))
      assert.equals(1, #tasks.clipboard())
      assert.equals(1, tasks.paste(H.abs "Projects/two.md"))
    end)

    it("pastes nothing when the clipboard is empty", function()
      H.vault { ["Projects/to.md"] = H.note("project", {}) }
      assert.equals(0, tasks.paste(H.abs "Projects/to.md"))
    end)

    it("keeps the clipboard when every write fails", function()
      H.vault { ["Projects/from.md"] = H.note("project", { "- [ ] a" }) }
      tasks.cut(tasks.collect())
      assert.equals(0, tasks.paste(H.abs "Projects/absent.md"))
      assert.equals(1, #tasks.clipboard())
    end)

    it("keeps the cut order across the paste", function()
      H.vault {
        ["Projects/from.md"] = H.note("project", { "- [ ] first", "- [ ] second", "- [ ] third" }),
        ["Projects/to.md"] = H.note("project", {}),
      }

      local found = tasks.collect()
      table.sort(found, function(a, b) return a.lnum < b.lnum end)
      tasks.cut(found)
      tasks.paste(H.abs "Projects/to.md")

      local moved = tasks.parse_file(H.vault_root(), "Projects/to.md")
      assert.equals("first", moved[1].text)
      assert.equals("second", moved[2].text)
      assert.equals("third", moved[3].text)
    end)
  end)

  describe("create_project", function()
    it("writes the frontmatter and the configured headings", function()
      H.vault {}
      local abs = tasks.create_project("New Thing", { open = false })
      assert.is_not_nil(abs)

      local lines = vim.fn.readfile(abs)
      assert.equals("---", lines[1])
      assert.is_true(vim.tbl_contains(lines, "status: project"))
      assert.is_true(vim.tbl_contains(lines, "title: New Thing"))
      assert.is_true(vim.tbl_contains(lines, "## Tasks"))
      assert.is_true(vim.tbl_contains(lines, "## Description"))
    end)

    it("lands the note in the project folder", function()
      local root = H.vault {}
      local abs = tasks.create_project("New Thing", { open = false })
      assert.equals(vim.fs.joinpath(root, "Projects", "New Thing.md"), abs)
    end)

    it("takes a subfolder from the title", function()
      local root = H.vault {}
      local abs = tasks.create_project("Sim/Migration", { open = false })
      assert.equals(vim.fs.joinpath(root, "Projects", "Sim", "Migration.md"), abs)
      -- The title field holds the leaf, not the path.
      assert.is_true(vim.tbl_contains(vim.fn.readfile(abs), "title: Migration"))
    end)

    it("reads as an open project that the board can fill", function()
      H.vault {}
      tasks.create_project("New Thing", { open = false })
      tasks.invalidate()

      local info = tasks.note_info("Projects/New Thing.md", H.read "Projects/New Thing.md")
      assert.equals("project", info.kind)
      assert.is_true(info.declared)
      assert.is_false(info.done)

      assert.is_true(tasks.add_to(H.abs "Projects/New Thing.md", "a task", { quiet = true }))
    end)

    it("never overwrites a note that exists", function()
      H.vault { ["Projects/Keep.md"] = H.note("project", { "- [ ] precious" }) }
      tasks.create_project("Keep", { open = false })
      assert.is_true(vim.tbl_contains(H.read "Projects/Keep.md", "- [ ] precious"))
    end)

    it("refuses an empty title", function()
      H.vault {}
      assert.is_nil(tasks.create_project("  ", { open = false }))
    end)
  end)

  describe("buffer writes", function()
    it("writes a status through a loaded buffer, and to the file", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      local abs = H.abs "Projects/p.md"
      vim.cmd.edit { args = { abs } }

      tasks.set_status(abs, 7, "x")
      assert.equals("x", vim.api.nvim_buf_get_lines(0, 6, 7, false)[1]:match "%[(.)%]")
      assert.equals("x", H.read("Projects/p.md")[7]:match "%[(.)%]")
    end)

    it("deletes through a loaded buffer, and from the file", function()
      H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] a" }) }
      local abs = H.abs "Projects/p.md"
      vim.cmd.edit { args = { abs } }

      assert.equals(1, tasks.delete_many(tasks.collect()))
      assert.equals(6, vim.api.nvim_buf_line_count(0))
      assert.equals(6, #H.read "Projects/p.md")
    end)
  end)
end)
