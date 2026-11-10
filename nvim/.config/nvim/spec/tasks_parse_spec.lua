local H = dofile(vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "helper.lua"))

describe("tasks parse", function()
  local tasks

  before_each(function() tasks = H.reset() end)

  describe("note_info", function()
    it("reads the title from the frontmatter", function()
      local info = tasks.note_info("Projects/x.md", { "---", "title: Real Title", "status: project", "---" })
      assert.equals("Real Title", info.title)
      assert.equals("project", info.kind)
      assert.is_true(info.declared)
      assert.is_false(info.done)
    end)

    it("falls back on the first heading, then on the file name", function()
      local heading = tasks.note_info("Projects/x.md", { "# From Heading", "", "- [ ] a" })
      assert.equals("From Heading", heading.title)

      local stem = tasks.note_info("Projects/Plain Name.md", { "- [ ] a" })
      assert.equals("Plain Name", stem.title)
    end)

    it("strips the quotes from a frontmatter value", function()
      local info = tasks.note_info("Projects/x.md", { "---", 'title: "Quoted"', "---" })
      assert.equals("Quoted", info.title)
    end)

    it("reads every closed kind as done", function()
      for _, kind in ipairs { "finished_project", "cancelled_project" } do
        local info = tasks.note_info("Projects/x.md", { "---", "status: " .. kind, "---" })
        assert.equals(kind, info.kind)
        assert.is_true(info.done)
      end
    end)

    it("normalises a kind written with a space or a dash", function()
      for _, raw in ipairs { "finished project", "finished-project", "Finished_Project" } do
        local info = tasks.note_info("Projects/x.md", { "---", "status: " .. raw, "---" })
        assert.equals("finished_project", info.kind)
        assert.is_true(info.declared)
      end
    end)

    it("guesses the kind from the folder when the frontmatter has none", function()
      local daily = tasks.note_info(H.daily(0), { "- [ ] a" })
      assert.equals("daily", daily.kind)
      assert.is_true(daily.daily)
      assert.is_false(daily.declared)

      local project = tasks.note_info("Projects/x.md", { "- [ ] a" })
      assert.equals("project", project.kind)
      assert.is_false(project.declared)
    end)

    it("ignores an unknown kind and guesses instead", function()
      local info = tasks.note_info("Projects/x.md", { "---", "status: nonsense", "---" })
      assert.equals("project", info.kind)
      assert.is_false(info.declared)
    end)

    it("takes no heading from inside the frontmatter", function()
      local info = tasks.note_info("Projects/x.md", { "---", "tags: a", "---", "# Body Heading" })
      assert.equals("Body Heading", info.title)
    end)
  end)

  describe("is_daily_path", function()
    it("matches a path in the daily folder only", function()
      assert.is_true(tasks.is_daily_path "Daily Notes/2026-01-01.md")
      assert.is_false(tasks.is_daily_path "Projects/x.md")
      -- A prefix match is not enough. The folder needs the separator.
      assert.is_false(tasks.is_daily_path "Daily Notes Archive/x.md")
    end)

    it("reads the folder from the config", function()
      tasks.config.daily_folder = "Journal"
      assert.equals("Journal", tasks.daily_folder())
      assert.is_true(tasks.is_daily_path "Journal/2026-01-01.md")
      assert.is_false(tasks.is_daily_path "Daily Notes/2026-01-01.md")
    end)
  end)

  describe("excluded", function()
    it("matches the configured globs", function()
      assert.is_true(tasks.excluded "Templates/Daily Note.md")
      assert.is_true(tasks.excluded "Archive/old/x.md")
      assert.is_true(tasks.excluded ".obsidian/workspace.json")
      assert.is_false(tasks.excluded "Projects/x.md")
      assert.is_false(tasks.excluded(H.daily(0)))
    end)

    it("takes a new glob from the config", function()
      tasks.config.exclude = { "Scratch/**" }
      assert.is_true(tasks.excluded "Scratch/x.md")
      assert.is_false(tasks.excluded "Templates/x.md")
    end)
  end)

  describe("parse_file", function()
    it("reads each bullet style and each status", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", {
          "- [ ] dash open",
          "* [x] star done",
          "+ [/] plus doing",
          "1. [-] ordered cancelled",
          "2) [>] paren forwarded",
        }),
      }

      local found = tasks.parse_file(root, "Projects/p.md")
      assert.equals(5, #found)

      local by_text = {}
      for _, task in ipairs(found) do
        by_text[task.text] = task.status
      end
      assert.equals(" ", by_text["dash open"])
      assert.equals("x", by_text["star done"])
      assert.equals("/", by_text["plus doing"])
      assert.equals("-", by_text["ordered cancelled"])
      assert.equals(">", by_text["paren forwarded"])
    end)

    it("records the line number, the file, and the note fields", function()
      local root = H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] only" }) }
      local task = tasks.parse_file(root, "Projects/p.md")[1]

      assert.equals("Projects/p.md", task.file)
      assert.equals(7, task.lnum)
      assert.equals("p", task.title)
      assert.equals("project", task.kind)
      assert.is_false(task.note_done)
      assert.is_false(task.daily)
      assert.equals("- [ ] only", task.line)
    end)

    it("keeps a nested task, with its indent in the line", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- [ ] parent", "  - [ ] child" }),
      }
      local found = tasks.parse_file(root, "Projects/p.md")
      assert.equals(2, #found)
      assert.equals("child", found[2].text)
      assert.equals("  - [ ] child", found[2].line)
    end)

    it("takes no task from a fenced code block", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- [ ] real", "", "```markdown", "- [ ] example", "```" }),
      }
      local found = tasks.parse_file(root, "Projects/p.md")
      assert.equals(1, #found)
      assert.equals("real", found[1].text)
    end)

    it("takes no task from a plain list item or a plain line", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- plain bullet", "not a list", "- [ ] real" }),
      }
      local found = tasks.parse_file(root, "Projects/p.md")
      assert.equals(1, #found)
      assert.equals("real", found[1].text)
    end)

    it("keeps the task fields in the text", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- [x] shipped ✅ 2026-01-02 #work ⏫" }),
      }
      local task = tasks.parse_file(root, "Projects/p.md")[1]
      assert.equals("shipped ✅ 2026-01-02 #work ⏫", task.text)
    end)

    it("returns nothing for a missing file", function()
      local root = H.vault {}
      assert.same({}, tasks.parse_file(root, "Projects/absent.md"))
    end)

    it("reads an unsaved buffer instead of the file", function()
      local root = H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] on disk" }) }
      local abs = vim.fs.joinpath(root, "Projects/p.md")

      vim.cmd.edit { args = { abs } }
      vim.api.nvim_buf_set_lines(0, 6, 7, false, { "- [ ] in buffer" })

      local found = tasks.parse_file(root, "Projects/p.md")
      assert.equals("in buffer", found[1].text)
      -- The file still holds the old line, so the buffer never caches.
      assert.equals("- [ ] on disk", H.read("Projects/p.md")[7])
    end)

    it("reparses after a write, and keeps the result between reads", function()
      local root = H.vault { ["Projects/p.md"] = H.note("project", { "- [ ] first" }) }
      assert.equals("first", tasks.parse_file(root, "Projects/p.md")[1].text)

      H.write(root, "Projects/p.md", H.note("project", { "- [ ] second" }))
      tasks.invalidate()
      assert.equals("second", tasks.parse_file(root, "Projects/p.md")[1].text)
    end)
  end)

  describe("scan", function()
    it("reports a note that holds a task", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- [ ] a" }),
        ["References/r.md"] = { "# Reference", "", "plain prose" },
      }

      local with_tasks = tasks.scan(root)
      assert.is_true(vim.tbl_contains(with_tasks, "Projects/p.md"))
      assert.is_false(vim.tbl_contains(with_tasks, "References/r.md"))
    end)

    it("reports a note that declares a kind but holds no task", function()
      local root = H.vault { ["Projects/empty.md"] = H.note("project", {}) }
      local with_tasks, declared = tasks.scan(root)
      assert.is_false(vim.tbl_contains(with_tasks, "Projects/empty.md"))
      assert.is_true(declared["Projects/empty.md"])
    end)

    it("skips an excluded path", function()
      local root = H.vault {
        ["Templates/Daily Note.md"] = H.note("daily", { "- [ ] from a template" }),
        ["Projects/p.md"] = H.note("project", { "- [ ] real" }),
      }
      local with_tasks = tasks.scan(root)
      assert.is_false(vim.tbl_contains(with_tasks, "Templates/Daily Note.md"))
      assert.is_true(vim.tbl_contains(with_tasks, "Projects/p.md"))
    end)

    it("reports each note once, whatever its task count", function()
      local root = H.vault {
        ["Projects/p.md"] = H.note("project", { "- [ ] a", "- [ ] b", "- [x] c" }),
      }
      local with_tasks = tasks.scan(root)
      local hits = 0
      for _, rel in ipairs(with_tasks) do
        if rel == "Projects/p.md" then hits = hits + 1 end
      end
      assert.equals(1, hits)
    end)
  end)

  describe("collect", function()
    it("returns every task in the vault", function()
      H.vault {
        ["Projects/a.md"] = H.note("project", { "- [ ] one", "- [x] two" }),
        ["Projects/b.md"] = H.note("project", { "- [/] three" }),
      }

      local found = tasks.collect()
      assert.equals(3, #found)
      assert.is_not_nil(H.find(found, "one"))
      assert.is_not_nil(H.find(found, "two"))
      assert.is_not_nil(H.find(found, "three"))
    end)

    it("hides a closed task with open_only", function()
      H.vault {
        ["Projects/a.md"] = H.note("project", { "- [ ] open", "- [x] done", "- [-] cancelled" }),
      }

      local found = tasks.collect { open_only = true }
      assert.equals(1, #found)
      assert.equals("open", found[1].text)
    end)

    it("hides every task of a closed note with open_only", function()
      H.vault {
        ["Projects/live.md"] = H.note("project", { "- [ ] keep" }),
        ["Projects/shut.md"] = H.note("finished_project", { "- [ ] drop" }),
      }

      local found = tasks.collect { open_only = true }
      assert.equals(1, #found)
      assert.equals("keep", found[1].text)
    end)

    it("orders by file, newest first, then by line", function()
      H.vault {
        ["Daily Notes/2026-01-01.md"] = H.note("daily", { "- [ ] older" }),
        ["Daily Notes/2026-01-02.md"] = H.note("daily", { "- [ ] newer", "- [ ] second" }),
      }

      local found = tasks.collect()
      assert.equals("newer", found[1].text)
      assert.equals("second", found[2].text)
      assert.equals("older", found[3].text)
    end)
  end)
end)
