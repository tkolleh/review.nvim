local M = {}

local config = require("review.config")
local highlights = require("review.highlights")
local hooks = require("review.hooks")
local keymaps = require("review.keymaps")
local storage = require("review.storage")
local store = require("review.store")
local export = require("review.export")
local comments = require("review.comments")

local initialized = false
local scopes = {}
local loaded_scope, opening_scope

local function select_scope(scope)
  if scope then
    scope()
  else
    storage.clear_revisions()
  end
  store.reset()
  loaded_scope = scope
end

local function attach(session, requested_scope)
  if not session or session.kind ~= "diff" then return end
  local tab = session.tabpage
  if tab ~= vim.api.nvim_get_current_tabpage() then return end
  local scope = requested_scope or scopes[tab] or storage.capture_scope()
  scopes[tab] = scope
  if loaded_scope ~= scope then
    select_scope(scope)
    store.sync_from_storage(function(ok)
      if ok and loaded_scope == scope and hooks.get_current_tabpage() == tab then
        require("review.marks").refresh(tab)
      end
    end)
  end
  hooks.on_session_created(tab)
  keymaps.setup_keymaps(tab)
end

local function forget(tab)
  hooks.on_session_closed(tab)
  if scopes[tab] and scopes[tab] == loaded_scope then
    select_scope(nil)
  end
  scopes[tab] = nil
end

---@param opts? ReviewConfig
function M.setup(opts)
  if initialized then return end
  config.setup(opts)
  highlights.setup()

  local diff = require("review.diff")
  local events = diff.EVENTS()
  local group = vim.api.nvim_create_augroup("review", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group, pattern = events.open,
    callback = function(args) attach(args.data, opening_scope) end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group, pattern = events.file_changed,
    callback = function(args)
      local tab = args.data.tabpage
      if hooks.get_current_tabpage() ~= tab then return end
      hooks.on_file_changed(tab)
      keymaps.setup_keymaps(tab)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group, pattern = events.close,
    callback = function(args) forget(args.data.tabpage) end,
  })
  vim.api.nvim_create_autocmd("TabLeave", {
    group = group,
    callback = function()
      hooks.on_session_closed(vim.api.nvim_get_current_tabpage())
      -- The engine switches tabs inside open(); its open event claims this
      -- scope synchronously. An ordinary tab switch cancels a pending open.
      if loaded_scope and not opening_scope then select_scope(nil) end
    end,
  })
  vim.api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = function() attach(diff.get_session(vim.api.nvim_get_current_tabpage())) end,
  })
  vim.api.nvim_create_autocmd("TabClosed", {
    group = group,
    callback = function()
      -- <amatch> is a tab number, not a stable tabpage handle.
      for tab in pairs(scopes) do
        if not vim.api.nvim_tabpage_is_valid(tab) then forget(tab) end
      end
    end,
  })
  initialized = true
end

local function open_diff_with_revisions(rev1, rev2, open)
  if not require("review.diff").available() then return end
  local scope = storage.capture_scope(rev1, rev2)
  local origin = vim.api.nvim_get_current_tabpage()
  hooks.on_session_closed(origin)
  select_scope(scope)
  store.sync_from_storage(function(_, err)
    if loaded_scope ~= scope then return end
    if origin ~= vim.api.nvim_get_current_tabpage() then
      select_scope(nil)
      return
    end
    if err then
      vim.notify("review.nvim: failed to load comments: " .. err, vim.log.levels.WARN, { title = "review.nvim" })
    end
    opening_scope = scope
    local opened = open()
    opening_scope = nil
    if not opened then
      select_scope(nil)
      attach(require("review.diff").get_session(origin))
    end
  end)
end

function M.open()
  open_diff_with_revisions(nil, nil, require("review.diff").open_worktree)
end

function M.open_commits(rev1, rev2)
  local diff = require("review.diff")
  if not rev1 then
    require("review.picker").open(function(r1, r2)
      if r1 then M.open_commits(r1, r2) end
    end)
  elseif rev2 then
    open_diff_with_revisions(rev1, rev2, function() return diff.open_range(rev1, rev2) end)
  else
    open_diff_with_revisions(rev1 .. "^", rev1, function() return diff.open_commit(rev1) end)
  end
end

---@alias review.MergeBaseResult {ok: true, sha: string}|{ok: false, err: string}

-- Plain `git merge-base` (not --fork-point, which depends on a local reflog
-- that gc can expire). Exit 1 with empty stdout means unrelated histories.
---@param rev1 string
---@param rev2 string
---@return review.MergeBaseResult
function M.resolve_merge_base(rev1, rev2)
  -- A leading "-" would be parsed as a git option (--all, --is-ancestor, ...).
  for _, rev in ipairs({ rev1, rev2 }) do
    if rev:sub(1, 1) == "-" then
      return { ok = false, err = "invalid revision: " .. rev }
    end
  end
  local ran, done = pcall(function()
    return vim.system({ "git", "merge-base", rev1, rev2 }, { text = true, timeout = 5000 }):wait()
  end)
  if not ran then
    return { ok = false, err = "could not run git: " .. tostring(done) }
  end
  local sha = vim.trim(done.stdout or "")
  if done.code == 0 and sha ~= "" then
    return { ok = true, sha = sha }
  end
  if done.code == 1 then
    return { ok = false, err = string.format("no common ancestor between %s and %s", rev1, rev2) }
  end
  local stderr = vim.trim(done.stderr or "")
  return { ok = false, err = stderr ~= "" and stderr or "git merge-base failed" }
end

---Reviews only what `rev2` (default HEAD) adds on top of its merge base with `rev1`,
---like a pull request, instead of a tip-to-tip diff that also shows `rev1`'s own commits.
---@param rev1 string|nil
---@param rev2 string|nil
function M.open_merge_base(rev1, rev2)
  if not rev1 then
    vim.notify("Usage: :Review merge-base REV1 [REV2]", vim.log.levels.WARN, { title = "review.nvim" })
    return
  end
  local target = rev2 or "HEAD"
  local result = M.resolve_merge_base(rev1, target)
  if not result.ok then
    vim.notify(result.err, vim.log.levels.ERROR, { title = "review.nvim" })
    return
  end
  open_diff_with_revisions(result.sha, target, function()
    return require("review.diff").open_merge_base(result.sha, target)
  end)
end

function M.close()
  local tab = hooks.get_current_tabpage()
  if not tab then
    vim.notify("No active review session", vim.log.levels.WARN, { title = "review.nvim" })
    return
  end

  local count = store.count()
  if count > 0 then
    local markdown = export.generate_markdown()
    vim.fn.setreg("+", markdown)
    vim.fn.setreg("*", markdown)
    vim.notify(string.format("Exported %d comment(s) to clipboard", count), vim.log.levels.INFO, { title = "review.nvim" })
  end

  if not pcall(vim.cmd, "tabclose") then
    vim.notify("Could not close review tab", vim.log.levels.WARN, { title = "review.nvim" })
  end
  forget(tab)
end

function M.export()
  export.to_clipboard()
end

function M.preview()
  export.preview()
end

---Deletes this session's storage file outright -- the `:Review clear` reset
---path for a stale/incompatible schema (AGENTS.md's Gotchas). Distinct from
---M.clear_comments() below, which soft-deletes rows and leaves the file
---intact; unlike that path, this one is genuinely unrecoverable, hence the
---confirmation prompt.
function M.clear()
  local choice = vim.fn.confirm(
    "Delete the entire review database for this review? This cannot be undone.",
    "&No\n&Yes",
    1
  )
  if choice ~= 2 then
    return
  end

  local ok, err = store.clear()
  if not ok then
    vim.notify("Failed to reset storage: " .. err, vim.log.levels.ERROR, { title = "review.nvim" })
    return
  end
  require("review.marks").clear_all()
  vim.notify("Storage reset", vim.log.levels.INFO, { title = "review.nvim" })
end

---Soft-deletes every comment in the current review, regardless of author.
---Rows remain recoverable via direct storage access.
function M.clear_comments()
  local choice = vim.fn.confirm("Clear all comments in this review?", "&No\n&Yes", 1)
  if choice ~= 2 then
    return
  end

  store.clear_comments(function(ok, err)
    if not ok then
      vim.notify(
        "review.nvim: failed to clear comments: " .. (err or "unknown error"),
        vim.log.levels.ERROR,
        { title = "review.nvim" }
      )
      return
    end

    require("review.marks").clear_all()
    vim.notify("All comments cleared", vim.log.levels.INFO, { title = "review.nvim" })
  end)
end

function M.count()
  return store.count()
end

function M.add_note()
  comments.add_at_cursor("note")
end

function M.add_suggestion()
  comments.add_at_cursor("suggestion")
end

function M.add_issue()
  comments.add_at_cursor("issue")
end

function M.add_praise()
  comments.add_at_cursor("praise")
end

return M
