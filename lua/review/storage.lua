local M = {}

local duckdb = require("review.duckdb")

-- Overridable so concurrent test processes each get an isolated storage
-- dir; sharing the real XDG path would hit DuckDB's single-writer lock.
local data_dir = os.getenv("REVIEW_NVIM_TEST_DATA_DIR") or (vim.fn.stdpath("data") .. "/review")

-- A review tab retains its resolved scope even if HEAD or cwd changes.
local active_scope

function M.clear_revisions()
  active_scope = nil
end

---@return string|nil
local function get_git_root()
  local handle = io.popen("git rev-parse --show-toplevel 2>/dev/null")
  if handle then
    local result = handle:read("*a")
    handle:close()
    if result and result ~= "" then
      return result:gsub("%s+$", "")
    end
  end
  return nil
end

---@return string|nil
local function get_git_branch()
  local handle = io.popen("git rev-parse --abbrev-ref HEAD 2>/dev/null")
  if handle then
    local result = handle:read("*a")
    handle:close()
    if result and result ~= "" then
      return result:gsub("%s+$", "")
    end
  end
  return nil
end

---@param str string
---@return string
local function hash(str)
  local h = 0
  for i = 1, #str do
    h = ((h * 31) + string.byte(str, i)) % 2147483647
  end
  return string.format("%x", h)
end

-- argv form (no shell): rev comes from the user. Nil if it isn't a commit.
---@param rev string
---@return string|nil
local function rev_parse_short(rev)
  if rev:sub(1, 1) == "-" then
    return nil
  end
  local ok, done = pcall(function()
    return vim.system({ "git", "rev-parse", "--verify", "--quiet", "--short=8", rev .. "^{commit}" }, { text = true, timeout = 5000 }):wait()
  end)
  local sha = ok and vim.trim(done.stdout or "") or ""
  return (ok and done.code == 0 and sha ~= "") and sha or nil
end

-- The moving tip: follow the branch so comments survive new commits; fall
-- back to the short SHA when detached (abbrev-ref prints "HEAD" there).
---@return string
local function head_key()
  local branch = get_git_branch()
  if branch and branch ~= "HEAD" then
    return branch
  end
  return rev_parse_short("HEAD") or "HEAD"
end

-- `is_tip` is true only for the end of the range: a literal "HEAD" there
-- follows the branch, while HEAD-relative revs elsewhere (e.g. the "HEAD^"
-- that `:Review commits HEAD` builds) pin to a commit so each reviewed commit
-- keeps its own file. Ref names stay whole: truncating made "origin/main" and
-- "origin/master" collide.
---@param rev string
---@param is_tip boolean
---@return string
local function rev_key(rev, is_tip)
  local stripped = rev:gsub("%^$", "")
  local base
  if is_tip and stripped == "HEAD" then
    base = head_key()
  elseif stripped:match("^HEAD") or stripped:match("^%x+$") then
    -- All-hex names may be abbreviated SHAs or digit-only tags; let git decide.
    -- Unresolvable hex of SHA length is shortened as before.
    base = rev_parse_short(stripped) or (stripped:match("^%x+$") and #stripped >= 7 and stripped:sub(1, 8)) or stripped
  else
    base = stripped
  end
  -- A ref name like "origin/main" must not leak its "/" into the filename, or
  -- DuckDB fails to open the resulting non-existent nested directory.
  return (base:gsub("[^%w%-_]", "_"))
end

local function branch_scope()
  return { scope = "branch", project_root = get_git_root(), branch_name = get_git_branch() }
end

---Capture a tab's database identity once. Calling the returned function
---selects it without consulting the current checkout again.
function M.capture_scope(rev1, rev2)
  local scope
  if rev1 and rev2 then
    scope = { scope = "revision_range", project_root = get_git_root(), rev1 = rev_key(rev1, false), rev2 = rev_key(rev2, true) }
  else
    scope = branch_scope()
  end
  return function() active_scope = scope end
end

function M.set_revisions(rev1, rev2)
  if rev1 and rev2 then
    M.capture_scope(rev1, rev2)()
  else
    M.clear_revisions()
  end
end

---@return table
function M.current_session()
  local now = os.time()
  return vim.tbl_extend("force", active_scope or branch_scope(), { created_at = now, updated_at = now })
end

---@param _session table
---@param scope "review"|"file"|"line"
---@return table
function M.session_comments(_session, scope)
  if scope == "review" then
    return {}
  end

  local store = require("review.store")
  local all = store.get_all()
  local filtered = {}
  for _, comment in ipairs(all) do
    local is_file_scope = comment.line == 0
    if (scope == "file" and is_file_scope) or (scope == "line" and not is_file_scope) then
      table.insert(filtered, comment)
    end
  end
  return filtered
end

---@return string|nil
function M.get_storage_path()
  local scope = active_scope or branch_scope()
  local git_root = scope.project_root
  if not git_root then
    return nil
  end

  local project_hash = hash(git_root)

  -- pcall since mkdir errors if the directory already exists
  pcall(vim.fn.mkdir, data_dir, "p")

  if scope.scope == "revision_range" then
    return string.format("%s/%s-%s_%s.duckdb", data_dir, project_hash, scope.rev1, scope.rev2)
  end

  local branch = scope.branch_name
  if not branch then
    return nil
  end

  local safe_branch = branch:gsub("[^%w%-_]", "_")
  return string.format("%s/%s-%s.duckdb", data_dir, project_hash, safe_branch)
end

-- Same hash bucket in both palettes so an author keeps one hue identity
-- across `:set background`; both are WCAG AA-contrast validated.
-- Mirrored in skills/review-nvim/main.py's SCHEMA_SQL -- keep both in sync.
local AUTHOR_PALETTE_DARK = {
  "#89b4fa", "#f38ba8", "#a6e3a1", "#fab387",
  "#cba6f7", "#94e2d5", "#f9e2af", "#eba0ac",
}
local AUTHOR_PALETTE_LIGHT = {
  "#0a5de3", "#d3144a", "#2a7723", "#b14807",
  "#8733ed", "#207567", "#825c0a", "#cc2944",
}

---Builds a `list_extract(...)` SQL expression that deterministically maps
---the `author` column into one entry of palette via DuckDB's own hash().
---@param palette string[]
---@return string sql_expr
local function author_color_expr(palette)
  local quoted = {}
  for i, hex in ipairs(palette) do
    quoted[i] = "'" .. hex .. "'"
  end
  return string.format(
    "list_extract([%s], CAST(hash(author) %% %d AS BIGINT) + 1)",
    table.concat(quoted, ", "),
    #palette
  )
end

-- Both CREATE TABLEs batched into a single -c invocation so schema bootstrap
-- is one short-lived open-write-close subprocess call, not two.
--
-- color_dark/color_light are GENERATED ALWAYS AS columns, computed by DuckDB
-- at insert time -- not retrofittable onto an existing table (DuckDB rejects
-- `ALTER TABLE ... ADD COLUMN ... GENERATED`), so a pre-existing .duckdb file
-- predating this column won't gain it. Comments are disposable, and
-- `:Review clear` already resets a session's storage file on demand.
--
-- deleted_at is a plain (non-generated) column, so unlike color_dark/light
-- above it CAN reach a pre-existing .duckdb file: `ALTER TABLE ... ADD
-- COLUMN IF NOT EXISTS` is idempotent for a plain column (verified against
-- DuckDB 1.5.5 directly -- its docs don't state this either way), so it runs
-- unconditionally alongside the CREATE TABLEs on every bootstrap.
local SCHEMA_SQL = string.format([[
CREATE TABLE IF NOT EXISTS review_sessions (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_root    VARCHAR NOT NULL,
    branch_name     VARCHAR,
    rev1            VARCHAR,
    rev2            VARCHAR,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS review_comments (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    comment_scope   VARCHAR NOT NULL CHECK (comment_scope IN ('review', 'file', 'line')),
    file_path       VARCHAR,
    line_start      INTEGER,
    line_end        INTEGER,
    side            VARCHAR CHECK (side IN ('left', 'right')),
    comment_type    VARCHAR NOT NULL CHECK (comment_type IN ('note', 'suggestion', 'issue', 'praise')),
    content         VARCHAR NOT NULL,
    author          VARCHAR NOT NULL DEFAULT 'user',
    color_dark      VARCHAR GENERATED ALWAYS AS (%s),
    color_light     VARCHAR GENERATED ALWAYS AS (%s),
    lifecycle_state VARCHAR NOT NULL DEFAULT 'submitted',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_comments_file ON review_comments(file_path);
ALTER TABLE review_comments ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
]], author_color_expr(AUTHOR_PALETTE_DARK), author_color_expr(AUTHOR_PALETTE_LIGHT))

---@type table<string, boolean>
local schema_ready = {}

---Ensures review_sessions/review_comments exist in db_path, running the DDL
---at most once per db_path per Neovim process. Every store.lua write funnels
---through this before its own statement.
---@param db_path string
---@param callback fun(ok: boolean, err: string|nil)
function M.ensure_schema(db_path, callback)
  if schema_ready[db_path] then
    callback(true, nil)
    return
  end

  duckdb.query(db_path, SCHEMA_SQL, nil, function(ok, _, err)
    if ok then
      schema_ready[db_path] = true
    end
    callback(ok, err)
  end)
end

M.config = {
  write_contention_max_retries = 3,
  write_contention_backoff_ms = 50,
}

---@return boolean ok, string|nil err
function M.clear()
  local path = M.get_storage_path()
  if not path then return false, "No storage path for this review" end

  local ok, err = vim.uv.fs_unlink(path)
  if not ok then return false, err end
  schema_ready[path] = nil
  return true
end

return M
