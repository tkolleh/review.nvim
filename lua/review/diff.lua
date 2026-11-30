local M = {}

local function notify_error(message)
  vim.notify(message, vim.log.levels.ERROR, { title = "review.nvim" })
end

local function engine()
  local ok, mod = pcall(require, "diffbandit")
  if ok then return mod end
  notify_error("Unable to load diffbandit: " .. tostring(mod))
end

function M.available()
  return engine() ~= nil
end

function M.get_session(tabpage)
  local mod = engine()
  local session = mod and mod.get_session(tabpage)
  if session and session.kind == "diff" then return session end
  return nil
end

function M.get_buffers(tabpage)
  local session = M.get_session(tabpage)
  if not session then return nil, nil end
  return session.left_buf, session.right_buf
end

function M.get_git_root(tabpage)
  local session = M.get_session(tabpage)
  return session and session.git_root
end

local function side_for(session, bufnr)
  if not session or not bufnr then return nil end
  if bufnr == session.left_buf then return "left" end
  if bufnr == session.right_buf then return "right" end
  return nil
end

function M.side_for_buffer(tabpage, bufnr)
  return side_for(M.get_session(tabpage), bufnr)
end

local function relative(path, root)
  if not path or path == "" then return nil end
  return (root and vim.fs.relpath(root, path)) or vim.fn.fnamemodify(path, ":.")
end

local function paths(session)
  local left, right = session.left_relpath, session.right_relpath
  if not left or not right then
    local entry = session.files and session.files[session.file_index]
    if not entry then
      local queue = engine().get_session_files(session.tabpage)
      entry = queue and queue.files[queue.file_index]
    end
    if entry then
      left = left or entry.old_path or entry.path
      right = right or entry.path
    end
  end
  return left or relative(session.left_path, session.git_root), right or relative(session.right_path, session.git_root)
end

function M.get_paths(tabpage)
  local session = M.get_session(tabpage)
  if not session then return nil, nil end
  return paths(session)
end

function M.get_cursor_position()
  local session = M.get_session(vim.api.nvim_get_current_tabpage())
  local side = side_for(session, vim.api.nvim_get_current_buf())
  if side then
    local left, right = paths(session)
    local file = right
    if side == "left" then file = left end
    if file then return file, vim.api.nvim_win_get_cursor(0)[1], side end
  end
  return nil, nil, nil
end

function M.get_visual_range()
  local file, _, side = M.get_cursor_position()
  if file then
    local first, last = vim.fn.line("'<"), vim.fn.line("'>")
    if first > 0 and last > 0 then
      return file, math.min(first, last), math.max(first, last), side
    end
  end
  return nil, nil, nil, nil
end

-- Openers acknowledge dispatch; a session object is not required for success.
local function dispatch(method, ...)
  local mod = engine()
  if not mod then return false end
  local ok, result, err = pcall(mod[method], ...)
  if not ok or err then
    notify_error(tostring(err or result))
    return false
  end
  return true
end

function M.open_worktree()
  return dispatch("git", {})
end

function M.open_range(rev1, rev2)
  return dispatch("git_compare", rev1, rev2, { direct = true })
end

function M.open_merge_base(rev1, rev2)
  return dispatch("git_compare", rev1, rev2)
end

function M.open_commit(rev)
  return dispatch("git_commit", rev)
end

function M.jump_to_file(tabpage, path)
  local mod = engine()
  return mod and mod.goto_file(tabpage, path) or false
end

function M.EVENTS()
  return {
    open = "DiffBanditSessionOpen",
    close = "DiffBanditSessionClose",
    file_changed = "DiffBanditFileChanged",
  }
end

return M
