local review = require("review")
local diff = require("review.diff")
local storage = require("review.storage")
local store = require("review.store")
local duckdb = require("review.duckdb")

-- Real tab events and real database keys. Hold just the SELECT completions so
-- the races can be exercised in either order, without sleeping for a poll.
describe("review tab storage ownership", function()
  local repo, cwd, origin, sessions, opens, reads, original

  local function git(...)
    local result = vim.system({ "git", "-C", repo, ... }, { text = true }):wait()
    assert.equals(0, result.code, result.stderr)
  end

  local function open(base, tip)
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    sessions[tab] = { kind = "diff", tabpage = tab, left_relpath = "test.lua", right_relpath = "test.lua" }
    opens[#opens + 1] = { tab = tab, base = base, tip = tip }
    vim.api.nvim_exec_autocmds("User", { pattern = diff.EVENTS().open, data = sessions[tab] })
    return true
  end

  local function finish(read, label)
    read.complete(true, { { id = label, file_path = "test.lua", line_start = 1, content = label } })
  end

  local function only(label)
    assert.equals(1, store.count())
    assert.equals(label, store.get_all()[1].text)
  end

  before_each(function()
    cwd, repo = vim.fn.getcwd(), vim.fn.tempname()
    vim.fn.mkdir(repo, "p")
    git("init", "-q", "-b", "main")
    git("-c", "user.name=test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "root")
    origin = vim.api.nvim_get_current_tabpage()
    sessions, opens, reads = {}, {}, {}
    original = { diff.available, diff.get_session, diff.open_worktree, diff.open_range, storage.ensure_schema, duckdb.query }
    diff.available = function() return true end
    diff.get_session = function(tab) return sessions[tab] end
    diff.open_worktree, diff.open_range = open, open
    storage.ensure_schema = function(_, cb) cb(true) end
    duckdb.query = function(path, _, _, cb) reads[#reads + 1] = { path = path, complete = cb } end
    review.setup()
    vim.cmd("cd " .. vim.fn.fnameescape(repo))
  end)

  after_each(function()
    vim.api.nvim_set_current_tabpage(origin)
    for tab in pairs(sessions) do
      if vim.api.nvim_tabpage_is_valid(tab) then
        vim.cmd("tabclose " .. vim.api.nvim_tabpage_get_number(tab))
      end
    end
    diff.available, diff.get_session, diff.open_worktree, diff.open_range, storage.ensure_schema, duckdb.query = unpack(original)
    storage.clear_revisions()
    store.reset()
    vim.cmd("cd " .. vim.fn.fnameescape(cwd))
    vim.fn.delete(repo, "rf")
  end)

  it("restores both range databases and the worktree database after a checkout", function()
    review.open_commits("base-one", "HEAD")
    finish(reads[1], "range one")
    local first = opens[1].tab
    store.sync_from_storage()
    local stale = reads[2]

    review.open_commits("base-two", "HEAD")
    finish(reads[3], "range two")
    local second = opens[2].tab
    review.open()
    finish(reads[4], "branch")
    local worktree = opens[3].tab
    assert.are_not.equal(reads[1].path, reads[3].path)
    assert.are_not.equal(reads[3].path, reads[4].path)
    git("switch", "-c", "other")

    local function revisit(tab, path, label)
      vim.api.nvim_set_current_tabpage(tab)
      assert.equals(path, storage.get_storage_path())
      assert.equals(path, reads[#reads].path)
      assert.equals(0, store.count())
      finish(reads[#reads], label)
      only(label)
    end
    revisit(second, reads[3].path, "range two")
    revisit(worktree, reads[4].path, "branch")
    assert.equals("main", storage.current_session().branch_name)
    revisit(first, reads[1].path, "range one")
    -- Even the path matches again; a read from the old cache must not apply.
    finish(stale, "obsolete")
    only("range one")
  end)

  it("only dispatches the latest overlapping open and rejects older rows", function()
    review.open_commits("older", "HEAD")
    review.open_commits("winner", "HEAD")
    finish(reads[2], "winner")
    finish(reads[1], "older")
    assert.equals(1, #opens)
    assert.equals("winner", opens[1].base)
    assert.equals(reads[2].path, storage.get_storage_path())
    only("winner")
  end)
end)
