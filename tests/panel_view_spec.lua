local api = vim.api
local comments = require("review.comments")
local hooks = require("review.hooks")
local store = require("review.store")

describe(":Review list navigation", function()
  local origin, tab, left_win, right_win, left, right, choice, choose, label, jumped
  local saved_diff, saved_tab, saved_select, saved_all

  before_each(function()
    origin = api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    tab = api.nvim_get_current_tabpage()
    left_win = api.nvim_get_current_win()
    vim.cmd.vsplit()
    right_win = api.nvim_get_current_win()
    left, right = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
    for _, buf in ipairs({ left, right }) do
      api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four" })
    end
    saved_diff, saved_tab = package.loaded["review.diff"], hooks.get_current_tabpage
    saved_select, saved_all = vim.ui.select, store.get_all
    hooks.get_current_tabpage = api.nvim_get_current_tabpage
    choice = { type = "note", file = "before.lua", side = "left", line = 2, line_end = 3, text = "a note" }
    jumped = false
    package.loaded["review.diff"] = {
      jump_to_file = function(t, file)
        assert.equals(tab, t)
        assert.equals(choice.file, file)
        api.nvim_win_set_buf(left_win, left)
        api.nvim_win_set_buf(right_win, right)
        jumped = true
        return true
      end,
      get_buffers = function(t)
        assert.is_true(jumped)
        assert.equals(tab, t)
        return left, right
      end,
      get_paths = function() return "before.lua", "after.lua" end,
    }
    store.get_all = function() return { choice } end
    vim.ui.select = function(items, opts, callback)
      label = opts.format_item(items[1])
      choose = function() callback(items[1]) end
    end
  end)

  after_each(function()
    package.loaded["review.diff"], hooks.get_current_tabpage = saved_diff, saved_tab
    vim.ui.select, store.get_all = saved_select, saved_all
    api.nvim_set_current_tabpage(tab)
    vim.cmd("tabclose!")
    for _, buf in ipairs({ left, right }) do
      if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
    end
  end)

  it("jumps to the renamed left path and range start in the originating tab", function()
    comments.list()
    assert.is_truthy(label:find("before.lua:~2-~3", 1, true))
    api.nvim_set_current_tabpage(origin)
    choose()
    assert.equals(left_win, api.nvim_get_current_win())
    assert.same({ 2, 0 }, api.nvim_win_get_cursor(left_win))
  end)

  it("focuses the right pane for a right-side comment", function()
    choice.side, choice.file, choice.line = "right", "after.lua", 3
    api.nvim_set_current_win(left_win)
    comments.list()
    choose()
    assert.equals(right_win, api.nvim_get_current_win())
    assert.same({ 3, 0 }, api.nvim_win_get_cursor(right_win))
  end)

  it("places a file comment at line one on its matching rename path", function()
    choice.side, choice.line, choice.line_end = nil, 0, nil
    comments.list()
    choose()
    assert.equals(left_win, api.nvim_get_current_win())
    assert.same({ 1, 0 }, api.nvim_win_get_cursor(left_win))
  end)

  it("does not move focus or cursor when the file jump fails", function()
    package.loaded["review.diff"].jump_to_file = function() return false end
    comments.list()
    api.nvim_set_current_tabpage(origin)
    local win, cursor = api.nvim_get_current_win(), api.nvim_win_get_cursor(0)
    choose()
    assert.equals(win, api.nvim_get_current_win())
    assert.same(cursor, api.nvim_win_get_cursor(win))
  end)
end)
