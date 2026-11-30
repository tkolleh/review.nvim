local api = vim.api
local marks = require("review.marks")
local hooks = require("review.hooks")
local store = require("review.store")
local helpers = require("tests.helpers")

describe("independent pane marks", function()
  local left, right, tab, win, saved_buffers, saved_paths

  before_each(function()
    store.clear()
    tab = api.nvim_get_current_tabpage()
    left, right = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
    for _, buf in ipairs({ left, right }) do
      api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four", "five" })
    end
    win = api.nvim_get_current_win()
    api.nvim_win_set_buf(win, right)
    saved_buffers, saved_paths = hooks.get_buffers, hooks.get_paths
    hooks.get_buffers = function(t)
      assert.equals(tab, t)
      return left, right
    end
    hooks.get_paths = function(t)
      assert.equals(tab, t)
      return "before.lua", "after.lua"
    end
  end)

  after_each(function()
    hooks.get_buffers, hooks.get_paths = saved_buffers, saved_paths
    for _, buf in ipairs({ left, right }) do api.nvim_buf_delete(buf, { force = true }) end
  end)

  it("renders a left-side comment without adding virtual lines to the right", function()
    helpers.add(store, "before.lua", 3, "note", "left only", nil, "left")
    marks.refresh(tab)
    local rendered = api.nvim_buf_get_extmarks(left, api.nvim_create_namespace("review"), 0, -1, {})
    assert.equals(1, #rendered)
    assert.equals(2, rendered[1][2])
    assert.same({}, api.nvim_buf_get_extmarks(right, -1, 0, -1, {}))
  end)

  it("reveals file comments when the first line is visible", function()
    helpers.add(store, "after.lua", 0, "note", "File note")
    marks.refresh(tab)
    assert.equals(3, vim.fn.winsaveview().topfill)
  end)

  it("does not scroll back to a file comment above the viewport", function()
    api.nvim_win_set_cursor(win, { 5, 0 })
    vim.cmd("normal! zt")
    helpers.add(store, "after.lua", 0, "note", "File note")
    marks.refresh(tab)
    assert.equals(0, vim.fn.winsaveview().topfill)
  end)
end)
