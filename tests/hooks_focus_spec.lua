local hooks = require("review.hooks")
local marks = require("review.marks")
local store = require("review.store")
local diff = require("review.diff")

describe("foreground review hooks", function()
  local tab, right, original, rendered

  before_each(function()
    tab = vim.api.nvim_get_current_tabpage()
    right = vim.api.nvim_create_buf(false, true)
    rendered = {}
    original = { diff.get_buffers, marks.refresh, store.sync_from_storage }
    diff.get_buffers = function(t) assert.equals(tab, t); return nil, right end
    marks.refresh = function(t) table.insert(rendered, t) end
  end)

  after_each(function()
    hooks.on_session_closed(tab)
    diff.get_buffers, marks.refresh, store.sync_from_storage = unpack(original)
    vim.api.nvim_buf_delete(right, { force = true })
  end)

  it("leaves focus and the working-tree buffer's editability to the engine", function()
    local win = vim.api.nvim_get_current_win()
    hooks.on_session_created(tab)
    assert.is_true(vim.wait(500, function() return #rendered == 1 end))
    hooks.on_file_changed(tab)
    assert.equals(win, vim.api.nvim_get_current_win())
    assert.is_true(vim.bo[right].modifiable)
    assert.is_false(vim.bo[right].readonly)
    assert.are.same({ tab, tab }, rendered)
  end)

  it("discards a poll completion after closing and reopening the same tab", function()
    local complete
    store.sync_from_storage = function(callback) complete = callback end
    hooks.on_session_created(tab)
    assert.is_true(vim.wait(3000, function() return complete ~= nil end))
    hooks.on_session_closed(tab)
    hooks.on_session_created(tab)
    assert.is_true(vim.wait(500, function() return #rendered == 2 end))
    complete(true)
    assert.are.same({ tab, tab }, rendered)
  end)
end)
