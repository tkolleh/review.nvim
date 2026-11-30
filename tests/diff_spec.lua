local diff = require("review.diff")

describe("review.diff", function()
  local prior, preload, notify, line
  local tab, buf, session, queue, mod

  before_each(function()
    prior, preload = package.loaded.diffbandit, package.preload.diffbandit
    notify, line = vim.notify, vim.fn.line
    tab, buf = vim.api.nvim_get_current_tabpage(), vim.api.nvim_get_current_buf()
    session = {
      kind = "diff", tabpage = tab, git_root = "/repo",
      left_buf = buf, right_buf = buf + 1,
      left_relpath = "before.lua", right_relpath = "after.lua",
    }
    queue = nil
    mod = {
      get_session = function(t) if t == nil or t == tab then return session end end,
      get_session_files = function(t) assert.equals(tab, t); return queue end,
    }
    package.loaded.diffbandit = mod
  end)

  after_each(function()
    package.loaded.diffbandit, package.preload.diffbandit = prior, preload
    vim.notify, vim.fn.line = notify, line
  end)

  it("exposes only diff sessions, even when folder sessions have pane buffers", function()
    assert.is_true(diff.available())
    assert.equals(session, diff.get_session(tab))
    assert.is_nil(diff.get_session(tab + 1))
    assert.equals("/repo", diff.get_git_root(tab))
    assert.same({ buf, buf + 1 }, { diff.get_buffers(tab) })
    for _, kind in ipairs({ "folder", "merge" }) do
      session.kind = kind
      assert.is_nil(diff.get_session(tab))
      assert.is_nil(diff.get_git_root(tab))
      assert.same({}, { diff.get_buffers(tab) })
      assert.same({}, { diff.get_paths(tab) })
      assert.is_nil(diff.side_for_buffer(tab, buf))
    end
  end)

  it("keeps each pane's rename path and ignores non-content buffers", function()
    session.left_path, session.right_path = "/repo/other", "/repo/other"
    assert.same({ "before.lua", "after.lua" }, { diff.get_paths(tab) })
    assert.equals("left", diff.side_for_buffer(tab, buf))
    assert.equals("right", diff.side_for_buffer(tab, buf + 1))
    assert.is_nil(diff.side_for_buffer(tab, buf + 2))
    local row = vim.api.nvim_win_get_cursor(0)[1]
    assert.same({ "before.lua", row, "left" }, { diff.get_cursor_position() })
    session.left_buf, session.right_buf = buf + 1, buf
    assert.same({ "after.lua", row, "right" }, { diff.get_cursor_position() })
    session.right_buf = buf + 2
    assert.same({}, { diff.get_cursor_position() })
    assert.same({}, { diff.get_visual_range() })
  end)

  it("uses the active queue entry for missing relpaths and preserves an explicit side", function()
    queue = { file_index = 2, files = { { path = "other" }, { path = "dst", old_path = "src" } } }
    session.right_relpath = nil
    assert.same({ "before.lua", "dst" }, { diff.get_paths(tab) })
    session.left_relpath = nil
    assert.same({ "src", "dst" }, { diff.get_paths(tab) })
    queue.files[2].old_path = nil
    assert.same({ "dst", "dst" }, { diff.get_paths(tab) })
  end)

  it("relativizes non-queue paths to the root, then to the cwd", function()
    session.left_relpath, session.right_relpath = nil, nil
    local cwd = vim.fn.getcwd()
    session.git_root = cwd .. "/repo/"
    session.left_path, session.right_path = cwd .. "/repo/sub/file", cwd .. "/repo-other/file"
    assert.same({ "sub/file", "repo-other/file" }, { diff.get_paths(tab) })
    session.git_root, session.left_path = nil, nil
    local left, right = diff.get_paths(tab)
    assert.is_nil(left)
    assert.equals("repo-other/file", right)
    assert.same({}, { diff.get_cursor_position() })
  end)

  it("returns ordered visual line bounds with the selected pane's path and side", function()
    vim.fn.line = function(mark) return ({ ["'<"] = 8, ["'>"] = 3 })[mark] end
    assert.same({ "before.lua", 3, 8, "left" }, { diff.get_visual_range() })
    vim.fn.line = function() return 0 end
    assert.same({}, { diff.get_visual_range() })
  end)

  it("dispatches all four openers even when the commands return nothing", function()
    local calls = {}
    for _, method in ipairs({ "git", "git_compare", "git_commit" }) do
      mod[method] = function(...) table.insert(calls, { method, ... }) end
    end
    assert.is_true(diff.open_worktree())
    assert.is_true(diff.open_range("main", "HEAD"))
    assert.is_true(diff.open_merge_base("main", "HEAD"))
    assert.is_true(diff.open_commit("HEAD~1"))
    assert.same({
      { "git", {} }, { "git_compare", "main", "HEAD", { direct = true } },
      { "git_compare", "main", "HEAD" }, { "git_commit", "HEAD~1" },
    }, calls)
  end)

  it("reports an explicit opener error", function()
    mod.git_commit = function() return nil, "unknown revision" end
    local message
    vim.notify = function(msg) message = msg end
    assert.is_false(diff.open_commit("missing"))
    assert.equals("unknown revision", message)
  end)

  it("delegates file jumps and preserves a queue miss", function()
    mod.goto_file = function(t, path) assert.equals(tab, t); return path == "before.lua" end
    assert.is_true(diff.jump_to_file(tab, "before.lua"))
    assert.is_false(diff.jump_to_file(tab, "missing"))
  end)

  it("exposes diffbandit's User event names", function()
    assert.same({
      open = "DiffBanditSessionOpen", close = "DiffBanditSessionClose", file_changed = "DiffBanditFileChanged",
    }, diff.EVENTS())
  end)

  it("reports an unavailable engine and declines dispatch", function()
    package.loaded.diffbandit = nil
    package.preload.diffbandit = function() error("missing dependency") end
    local notice
    vim.notify = function(msg, level, opts) notice = { msg, level, opts.title } end
    assert.is_false(diff.available())
    assert.matches("diffbandit", notice[1])
    assert.equals(vim.log.levels.ERROR, notice[2])
    assert.equals("review.nvim", notice[3])
    assert.is_false(diff.open_worktree())
    assert.is_nil(diff.get_session(tab))
    assert.is_false(diff.jump_to_file(tab, "before.lua"))
  end)
end)
