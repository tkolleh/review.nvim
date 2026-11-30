local review = require("review")
local storage = require("review.storage")
local store = require("review.store")
local diff = require("review.diff")
local helpers = require("tests.helpers")

local function query(path, sql, readonly)
  local ok, rows, err
  require("review.duckdb").query(path, sql, { readonly = readonly }, function(...)
    ok, rows, err = ...
  end)
  assert(vim.wait(2000, function() return ok ~= nil end), "timed out: " .. sql)
  assert(ok, err)
  return rows
end

local function add(text)
  return helpers.add(store, "test.lua", 1, "note", text)
end

describe("explicit database clearing", function()
  local confirm, notify, unlink, available, get_session, open_range, origin

  before_each(function()
    confirm, notify, unlink = vim.fn.confirm, vim.notify, vim.uv.fs_unlink
    available, get_session, open_range = diff.available, diff.get_session, diff.open_range
    origin = vim.api.nvim_get_current_tabpage()
    vim.cmd("runtime plugin/review.lua")
    storage.clear_revisions()
    store.clear()
    store.reset()
  end)

  after_each(function()
    if vim.api.nvim_get_current_tabpage() ~= origin then vim.cmd("tabclose") end
    diff.available, diff.get_session, diff.open_range = available, get_session, open_range
    vim.fn.confirm, vim.notify, vim.uv.fs_unlink = confirm, notify, unlink
    storage.clear_revisions()
    store.reset()
  end)

  it("keeps an aged branch database and aged soft-cleared range rows through setup, open and close", function()
    local branch = storage.get_storage_path()
    local saved = add("old branch comment")
    local ago = os.time() - 30 * 86400
    assert(vim.uv.fs_utime(branch, ago, ago))
    storage.set_revisions("base", "tip")
    store.reset()
    local range = storage.get_storage_path()
    local cleared = add("hidden range comment")
    vim.fn.confirm = function() return 2 end
    review.clear_comments()
    assert(vim.wait(2000, function() return store.count() == 0 end))
    query(range, "UPDATE review_comments SET deleted_at = now() - INTERVAL '30 days' WHERE deleted_at IS NOT NULL")
    storage.clear_revisions()

    local session
    diff.available = function() return true end
    diff.get_session = function(tab) return session and session.tabpage == tab and session end
    diff.open_range = function()
      vim.cmd("tabnew")
      session = { kind = "diff", tabpage = vim.api.nvim_get_current_tabpage(), left_relpath = "test.lua", right_relpath = "test.lua" }
      vim.api.nvim_exec_autocmds("User", { pattern = diff.EVENTS().open, data = session })
      return true
    end
    review.setup()
    review.open_commits("base", "tip")
    assert(vim.wait(2000, function() return session ~= nil end))
    assert.equals(range, storage.get_storage_path())
    assert.equals(0, store.count())
    review.close()
    assert.equals(origin, vim.api.nvim_get_current_tabpage())
    assert.same({ { id = saved.id } }, query(branch, "SELECT id FROM review_comments", true))
    assert.same({ { id = cleared.id } }, query(range, "SELECT id FROM review_comments WHERE deleted_at IS NOT NULL", true))
  end)

  it("cancels by default and resets only the confirmed range, including subsequent writes", function()
    local branch = storage.get_storage_path()
    local saved = add("branch")
    storage.set_revisions("reset-base", "reset-tip")
    store.reset()
    local range = storage.get_storage_path()
    local prior = add("original range")
    vim.fn.confirm = function(_, choices, default)
      assert.equals("&No\n&Yes", choices)
      assert.equals(1, default)
      return default
    end
    vim.cmd("Review clear")
    assert.equals(prior.id, store.get_all()[1].id)
    assert.same({ { id = prior.id } }, query(range, "SELECT id FROM review_comments", true))

    vim.fn.confirm = function() return 2 end
    vim.cmd("Review clear")
    assert.equals(0, vim.fn.filereadable(range))
    assert.equals(0, store.count())
    assert.equals(range, storage.get_storage_path())
    local fresh = add("new range")
    assert.same({ { id = fresh.id } }, query(range, "SELECT id FROM review_comments", true))
    assert.same({ { id = saved.id } }, query(branch, "SELECT id FROM review_comments", true))
  end)

  it("reports unlink errors without discarding comments or claiming success", function()
    local saved = add("keep me")
    local messages = {}
    vim.notify = function(msg, level) table.insert(messages, { msg, level }) end
    vim.fn.confirm = function() return 2 end
    vim.uv.fs_unlink = function() return nil, "EACCES: permission denied" end
    vim.cmd("Review clear")
    assert.equals(1, #messages)
    assert.matches("EACCES: permission denied", messages[1][1])
    assert.equals(vim.log.levels.ERROR, messages[1][2])
    assert.equals(saved.id, store.get_all()[1].id)
  end)
end)
