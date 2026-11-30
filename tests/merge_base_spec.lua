local review = require("review")
local diff = require("review.diff")

local function git(dir, ...)
  local out = vim.system({
    "git", "-C", dir,
    "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
    ...,
  }, { text = true }):wait()
  assert.are.equal(0, out.code, out.stderr)
  return vim.trim(out.stdout)
end

local function commit(dir, msg)
  git(dir, "commit", "--allow-empty", "-m", msg)
  return git(dir, "rev-parse", "HEAD")
end

describe("review merge-base", function()
  local repo, orig_cwd

  before_each(function()
    orig_cwd = vim.fn.getcwd()
    repo = vim.fn.tempname()
    vim.fn.mkdir(repo, "p")
    git(repo, "init", "-q", "-b", "main")
    vim.cmd("cd " .. vim.fn.fnameescape(repo))
  end)

  after_each(function()
    vim.cmd("cd " .. vim.fn.fnameescape(orig_cwd))
    vim.fn.delete(repo, "rf")
  end)

  describe("resolve_merge_base", function()
    it("returns the fork commit, ignoring commits added to the base since", function()
      local fork = commit(repo, "fork")
      git(repo, "checkout", "-q", "-b", "topic")
      commit(repo, "mine")
      git(repo, "checkout", "-q", "main")
      commit(repo, "theirs")

      local result = review.resolve_merge_base("main", "topic")

      assert.is_true(result.ok)
      assert.are.equal(fork, result.sha)
    end)

    it("reports unrelated histories as no common ancestor", function()
      commit(repo, "root")
      git(repo, "checkout", "-q", "--orphan", "unrelated")
      commit(repo, "other root")

      local result = review.resolve_merge_base("main", "unrelated")

      assert.is_false(result.ok)
      assert.truthy(result.err:match("no common ancestor between main and unrelated"))
    end)

    it("rejects a revision git would parse as an option", function()
      commit(repo, "root")

      for _, args in ipairs({ { "--all", "main" }, { "main", "--is-ancestor" } }) do
        local result = review.resolve_merge_base(args[1], args[2])
        assert.is_false(result.ok)
        assert.truthy(result.err:match("invalid revision"))
      end
    end)

    it("surfaces git's error for an unknown ref", function()
      commit(repo, "root")

      local result = review.resolve_merge_base("main", "nonexistent")

      assert.is_false(result.ok)
      assert.truthy(result.err:match("nonexistent"))
    end)
  end)

  describe("review openers", function()
    local store = require("review.store")
    local storage = require("review.storage")
    local original, calls

    before_each(function()
      original = { diff.available, diff.open_worktree, diff.open_commit, diff.open_range, diff.get_session, store.sync_from_storage }
      calls = {}
      diff.available = function() return true end
      for _, method in ipairs({ "open_worktree", "open_commit", "open_range" }) do
        diff[method] = function(...)
          table.insert(calls, { method, ... })
          return true
        end
      end
      store.sync_from_storage = function(cb) cb(true) end
    end)
    after_each(function()
      diff.available, diff.open_worktree, diff.open_commit, diff.open_range, diff.get_session, store.sync_from_storage = unpack(original)
      storage.clear_revisions()
    end)

    it("dispatches worktree, single commit and direct range to distinct adapter openers", function()
      commit(repo, "initial")
      commit(repo, "second")
      review.open()
      review.open_commits("HEAD")
      review.open_commits("main", "HEAD")
      assert.are.same({ { "open_worktree" }, { "open_commit", "HEAD" }, { "open_range", "main", "HEAD" } }, calls)
    end)

    it("releases the requested storage scope when the adapter declines the open", function()
      commit(repo, "initial")
      local branch_path = storage.get_storage_path()
      diff.open_range = function() return false end
      diff.get_session = function() return nil end
      review.open_commits("main", "HEAD")
      assert.equals(branch_path, storage.get_storage_path())
    end)
  end)

  describe("open_merge_base", function()
    local orig_resolve, orig_notify, notified

    before_each(function()
      orig_resolve = review.resolve_merge_base
      orig_notify = vim.notify
      notified = {}
      vim.notify = function(msg, level)
        table.insert(notified, { msg = msg, level = level })
      end
    end)

    after_each(function()
      review.resolve_merge_base = orig_resolve
      vim.notify = orig_notify
    end)

    it("warns with usage and resolves nothing when REV1 is missing", function()
      local called = false
      review.resolve_merge_base = function()
        called = true
        return { ok = false, err = "unreachable" }
      end

      review.open_merge_base(nil, nil)

      assert.is_false(called)
      assert.are.equal(vim.log.levels.WARN, notified[1].level)
      assert.truthy(notified[1].msg:match("Usage"))
    end)

    it("defaults REV2 to HEAD", function()
      local seen
      review.resolve_merge_base = function(rev1, rev2)
        seen = { rev1, rev2 }
        return { ok = false, err = "stop here" }
      end

      review.open_merge_base("origin/main")

      assert.are.same({ "origin/main", "HEAD" }, seen)
    end)

    it("requests a merge-base comparison on the fork SHA and scopes storage to it", function()
      review.resolve_merge_base = orig_resolve
      local storage = require("review.storage")
      local fork = commit(repo, "fork")
      git(repo, "checkout", "-q", "-b", "topic")
      commit(repo, "mine")
      git(repo, "checkout", "-q", "main")
      commit(repo, "theirs")
      git(repo, "checkout", "-q", "topic")

      local available, open = diff.available, diff.open_merge_base
      local issued
      diff.available = function() return true end
      diff.open_merge_base = function(base, target)
        issued = { base, target }
        return true
      end

      review.open_merge_base("main")
      vim.wait(5000, function() return issued ~= nil end, 50)

      diff.available, diff.open_merge_base = available, open
      local path = storage.get_storage_path()
      storage.clear_revisions()

      assert.are.same({ fork, "HEAD" }, issued)
      assert.truthy(path:match("%-" .. fork:sub(1, 8) .. "_topic%.duckdb$"))
    end)

    it("notifies an error and opens nothing when resolution fails", function()
      review.resolve_merge_base = function()
        return { ok = false, err = "no common ancestor between a and b" }
      end

      review.open_merge_base("a", "b")

      assert.are.equal(vim.log.levels.ERROR, notified[1].level)
      assert.are.equal("no common ancestor between a and b", notified[1].msg)
    end)
  end)
end)
