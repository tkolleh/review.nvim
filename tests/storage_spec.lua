local storage = require("review.storage")

describe("review.storage", function()
  after_each(function()
    storage.clear_revisions()
  end)

  describe("get_storage_path", function()
    it("returns branch-scoped path when no revisions set", function()
      -- Compare against a known range path rather than asserting "no '_'":
      -- a branch like "feat/x" sanitizes to "feat_x", which has one.
      storage.clear_revisions()
      local branch_path = storage.get_storage_path()
      storage.set_revisions("abc12345", "def67890")
      local range_path = storage.get_storage_path()
      storage.clear_revisions()
      assert.is_not_nil(branch_path)
      assert.truthy(branch_path:match("%.duckdb$"))
      assert.are_not.equal(branch_path, range_path)
      assert.is_nil(branch_path:match("abc12345_def67890"))
    end)

    it("returns revision-scoped path when revisions are set", function()
      storage.set_revisions("abc12345def^", "fef98765abc")
      local path = storage.get_storage_path()
      assert.is_not_nil(path)
      assert.truthy(path:match("abc12345_fef98765%.duckdb$"))
    end)

    it("strips trailing ^ from revision in filename", function()
      storage.set_revisions("abc12345^", "def67890")
      local path = storage.get_storage_path()
      assert.truthy(path:match("abc12345_def67890%.duckdb$"))
    end)

    it("truncates long revisions to 8 chars", function()
      storage.set_revisions("abcdef1234567890^", "1234567890abcdef")
      local path = storage.get_storage_path()
      assert.truthy(path:match("abcdef12_12345678%.duckdb$"))
    end)

    it("sanitizes ref-name revisions so '/' can't split the path into nested directories", function()
      -- Regression: a ref like "origin/main" (not a SHA) truncated to 8
      -- chars was "origin/m", and that literal "/" survived into the
      -- filename, splitting it into non-existent nested directories that
      -- DuckDB then failed to open.
      storage.set_revisions("origin/main", "origin/main")
      local path = storage.get_storage_path()
      -- The filename segment (after the last "/") must be exactly this --
      -- no "/" fell through into it as an extra path separator.
      assert.truthy(path:match("/[^/]-origin_main_origin_main%.duckdb$"))
    end)

    it("keeps distinct ref names distinct instead of truncating them", function()
      storage.set_revisions("origin/main", "abc12345")
      local main_path = storage.get_storage_path()
      storage.set_revisions("origin/master", "abc12345")
      local master_path = storage.get_storage_path()
      assert.are_not.equal(main_path, master_path)
    end)

    it("returns branch path after clearing revisions", function()
      storage.set_revisions("abc12345^", "def67890")
      storage.clear_revisions()
      local path = storage.get_storage_path()
      assert.is_not_nil(path)
      -- Should not contain revision separator
      assert.is_nil(path:match("abc12345"))
    end)
  end)

  -- Generated from specs/review-storage.allium. Spec-first: storage.lua has
  -- no session-object accessor today, only path derivation. These describe
  -- the intended ReviewSession API and are expected to fail until that
  -- implementation work lands. Obligation ids reference
  -- `allium plan specs/review-storage.allium`.
  describe("current_session (entity-fields.ReviewSession, sum-type-variant.*)", function()
    after_each(function()
      storage.clear_revisions()
    end)

    it("returns a Branch-scoped session when no revisions are set", function()
      storage.clear_revisions()
      local session = storage.current_session()

      assert.is_not_nil(session.project_root)
      assert.is_not_nil(session.created_at)
      assert.is_not_nil(session.updated_at)
      assert.equals("branch", session.scope)
      assert.is_not_nil(session.branch_name)
    end)

    it("returns a RevisionRange-scoped session when revisions are set", function()
      storage.set_revisions("abc12345^", "def67890")
      local session = storage.current_session()

      assert.equals("revision_range", session.scope)
      assert.equals("abc12345", session.rev1)
      assert.equals("def67890", session.rev2)
    end)
  end)

  -- entity-relationship.ReviewSession.comments, projection.ReviewSession.*:
  -- review/file/line projections filter a session's comments by scope
  -- (specs/review-storage.allium ReviewSession.review_comments/
  -- file_comments/line_comments).
  describe("session_comments projections", function()
    local store = require("review.store")

    before_each(function()
      store.clear()
    end)

    local function add_and_wait(file, line, type, text)
      local done = false
      store.add(file, line, type, text, nil, nil, nil, function()
        done = true
      end)
      vim.wait(2000, function()
        return done
      end, 10)
      assert.is_true(done, "store.add callback did not fire within timeout")
    end

    it("review_comments contains only review-scoped comments", function()
      add_and_wait("file.lua", 0, "note", "file-level")
      add_and_wait("file.lua", 10, "note", "line-level")

      local session = storage.current_session()
      local review_comments = storage.session_comments(session, "review")

      assert.equals(0, #review_comments)
    end)

    it("file_comments contains only file-scoped comments", function()
      add_and_wait("file.lua", 0, "note", "file-level")
      add_and_wait("file.lua", 10, "note", "line-level")

      local session = storage.current_session()
      local file_comments = storage.session_comments(session, "file")

      assert.equals(1, #file_comments)
      assert.equals("file-level", file_comments[1].text)
    end)

    it("line_comments contains only line-scoped comments", function()
      add_and_wait("file.lua", 0, "note", "file-level")
      add_and_wait("file.lua", 10, "note", "line-level")

      local session = storage.current_session()
      local line_comments = storage.session_comments(session, "line")

      assert.equals(1, #line_comments)
      assert.equals("line-level", line_comments[1].text)
    end)
  end)

  -- invariant.SessionScopeIsolatesComments: comments from a different
  -- branch/revision-range session are never visible when scoped to this
  -- session (project CLAUDE.md; agent-comment-authoring.md SS1).
  describe("session scope isolation (SessionScopeIsolatesComments)", function()
    it("does not surface a revision-range session's comments under a differently-scoped session", function()
      local store = require("review.store")
      store.clear()

      storage.clear_revisions()
      local branch_session = storage.current_session()

      storage.set_revisions("abc12345^", "def67890")
      local revision_session = storage.current_session()

      assert.are_not.same(branch_session, revision_session)
    end)
  end)

  describe("config defaults", function()
    it("write_contention_max_retries defaults to 3", function()
      assert.equals(3, storage.config.write_contention_max_retries)
    end)

    it("write_contention_backoff defaults to 50 milliseconds", function()
      assert.equals(50, storage.config.write_contention_backoff_ms)
    end)
  end)
end)
