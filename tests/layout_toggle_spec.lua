local review = require("review")
local diff = require("review.diff")
local store = require("review.store")
local helpers = require("tests.helpers")
local hooks = require("review.hooks")

-- The engine may reuse a pane buffer or replace it without entering the new
-- buffer. Drive the public events, inspecting actual mappings and extmarks.
describe("review session events", function()
  local tab, session, buffers, events, original
  local ns = vim.api.nvim_create_namespace("review")
  local function pane()
    local buf = vim.api.nvim_create_buf(false, true)
    table.insert(buffers, buf)
    return buf
  end
  local function emit(pattern, data)
    vim.api.nvim_exec_autocmds("User", { pattern = pattern, data = data })
  end
  local function count(buf)
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
  end
  local function mapping(buf)
    local key = require("review.config").get().keymaps.close
    return vim.api.nvim_buf_call(buf, function() return vim.fn.maparg(key, "n", false, true).desc end)
  end

  before_each(function()
    buffers = {}
    tab = vim.api.nvim_get_current_tabpage()
    events = diff.EVENTS()
    session = { tabpage = tab, kind = "diff", left_buf = pane(), right_buf = pane() }
    original = { diff.get_session, diff.get_buffers, diff.get_paths }
    diff.get_session = function(t) if t == tab then return session end end
    diff.get_buffers = function(t) if t == tab then return session.left_buf, session.right_buf end end
    diff.get_paths = function(t) if t == tab then return "before.lua", "after.lua" end end
    review.setup()
    store.clear()
  end)
  after_each(function()
    emit(events.close, { tabpage = tab, kind = "diff" })
    while vim.fn.tabpagenr("$") > 1 do vim.cmd("tabclose") end
    diff.get_session, diff.get_buffers, diff.get_paths = unpack(original)
    for _, buf in ipairs(buffers) do vim.api.nvim_buf_delete(buf, { force = true }) end
  end)

  it("moves marks and mappings when panes change, preserving the displaced mapping", function()
    helpers.add(store, "after.lua", 1, "note", "destination", nil, "right")
    emit(events.open, session)
    assert.is_true(vim.wait(2000, function() return count(session.right_buf) == 1 end))
    local first = session.right_buf
    local second = pane()
    vim.keymap.set("n", require("review.config").get().keymaps.close, "<Nop>", { buffer = second, desc = "mine" })
    for _, buf in ipairs({ first, second, second, first }) do
      session.right_buf = buf
      emit(events.file_changed, { tabpage = tab, kind = "diff" })
      assert.equals(1, count(buf))
      assert.equals(0, count(buf == first and second or first))
      assert.is_true(vim.wait(500, function() return mapping(buf) == "Close" end))
    end
    assert.equals("mine", mapping(second))
  end)

  it("ignores background events, detaches on leave and restores on re-entry", function()
    emit(events.open, session)
    vim.cmd("tabnew")
    local other = vim.api.nvim_get_current_tabpage()
    emit(events.file_changed, { tabpage = tab, kind = "diff" })
    assert.is_nil(hooks.get_current_tabpage())
    assert.is_nil(mapping(session.right_buf))
    vim.api.nvim_set_current_tabpage(tab)
    emit(events.close, { tabpage = other, kind = "diff" })
    assert.equals(tab, hooks.get_current_tabpage())
    assert.is_true(vim.wait(500, function() return mapping(session.right_buf) == "Close" end))
  end)
end)
