local M = {}

local config = require("review.config")
local comments = require("review.comments")
local export = require("review.export")

-- Track which buffers have keymaps set and what keys were mapped
local keymapped_buffers = {}

--- Check if a keymap is enabled (not false, nil, or empty string)
---@param key string|false|nil
---@return boolean
local function is_enabled(key)
  return key ~= nil and key ~= false and key ~= ""
end

--- Capture a pre-existing buffer-local mapping so it can be restored later.
--- maparg()/mapset() only ever operate on the current buffer, so both this
--- and the restore in del_keymap must hop into bufnr's context explicitly.
---@param bufnr number
---@param mode string
---@param lhs string
---@return table|nil
local function capture_prior_mapping(bufnr, mode, lhs)
  local prior
  vim.api.nvim_buf_call(bufnr, function()
    local existing = vim.fn.maparg(lhs, mode, false, true)
    if existing.buffer == 1 then
      prior = existing
    end
  end)
  return prior
end

--- Delete a keymap from a buffer if it exists, restoring whatever
--- buffer-local mapping review's own setup displaced.
---@param bufnr number
local function del_keymap(bufnr, entry)
  local current = capture_prior_mapping(bufnr, entry.mode, entry.lhs)
  -- The engine may already have restored this key while replacing sources.
  if not current or (current.callback or current.rhs) ~= entry.rhs then return end
  vim.keymap.del(entry.mode, entry.lhs, { buffer = bufnr })
  if entry.prior then
    vim.api.nvim_buf_call(bufnr, function() vim.fn.mapset(entry.prior) end)
  end
end

--- Delete all tracked keymaps from a buffer
---@param bufnr number
local function clear_buffer_keymaps(bufnr)
  local tracked = keymapped_buffers[bufnr]
  if tracked and vim.api.nvim_buf_is_loaded(bufnr) then
    for i = #tracked, 1, -1 do
      del_keymap(bufnr, tracked[i])
    end
  end
end

--- Format a keymap string for display
---@param key string
---@return string
local function format_key(key)
  local inner = key:match("^<(.+)>$")
  if not inner then return key end
  if inner:lower() == "leader" or inner:lower() == "localleader" then return key end

  -- Handle modifiers: C- -> Ctrl-, S- stays as S-
  inner = inner:gsub("^C%-", "Ctrl-")
  return inner
end

--- Build help lines for a section
---@param entries {key: string, desc: string}[]
---@param title string
---@param lines string[]
---@param max_key_width number
local function add_section(entries, title, lines, max_key_width)
  if #entries == 0 then return end
  table.insert(lines, "")
  table.insert(lines, "  " .. title)
  for _, entry in ipairs(entries) do
    local padding = string.rep(" ", max_key_width - #entry.key + 3)
    table.insert(lines, "   " .. entry.key .. padding .. entry.desc)
  end
end

local help_popup = nil

local function close_help()
  if help_popup then
    help_popup:unmount()
    help_popup = nil
  end
end

local function show_help()
  if help_popup then
    close_help()
    return
  end

  local cfg = config.get()
  local km = cfg.keymaps

  local comment_entries = {}
  local nav_entries = {}
  local action_entries = {}

  local function entry(key_name, desc, tbl)
    local key = km[key_name]
    if not is_enabled(key) then return end
    table.insert(tbl, { key = format_key(key), desc = desc })
  end

  entry("add_comment", "Add comment (pick type)", comment_entries)
  entry("add_file_comment", "File comment", comment_entries)
  entry("edit_comment", "Edit comment", comment_entries)
  entry("delete_comment", "Delete comment", comment_entries)

  entry("next_comment", "Next comment", nav_entries)
  entry("prev_comment", "Previous comment", nav_entries)
  entry("list_comments", "List comments", nav_entries)

  entry("export_clipboard", "Export to clipboard", action_entries)
  entry("send_sidekick", "Send to sidekick", action_entries)
  entry("clear_comments", "Clear all", action_entries)
  entry("close", "Export & close review", action_entries)
  entry("show_help", "This help", action_entries)

  local all_entries = {}
  vim.list_extend(all_entries, comment_entries)
  vim.list_extend(all_entries, nav_entries)
  vim.list_extend(all_entries, action_entries)

  local max_key_width = 0
  for _, e in ipairs(all_entries) do
    max_key_width = math.max(max_key_width, #e.key)
  end

  local lines = {}
  add_section(comment_entries, "Comments", lines, max_key_width)
  add_section(nav_entries, "Navigation", lines, max_key_width)
  add_section(action_entries, "Actions", lines, max_key_width)
  table.insert(lines, "")

  local max_line_width = 0
  for _, line in ipairs(lines) do
    max_line_width = math.max(max_line_width, #line)
  end

  local width = math.max(max_line_width + 2, 30)
  local height = #lines

  local Popup = require("nui.popup")
  help_popup = Popup({
    position = "50%",
    size = { width = width, height = height },
    border = {
      style = "rounded",
      text = {
        top = " Review Keymaps ",
        top_align = "center",
      },
    },
    buf_options = {
      modifiable = false,
      buftype = "nofile",
    },
  })

  help_popup:mount()

  local buf = help_popup.bufnr
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })

  vim.api.nvim_set_current_win(help_popup.winid)

  local map_opts = { noremap = true, nowait = true }
  help_popup:map("n", "?", close_help, map_opts)
  help_popup:map("n", "q", close_help, map_opts)
  help_popup:map("n", "<Esc>", close_help, map_opts)
end

---@param bufnr number
local function set_buffer_keymaps(bufnr)
  local cfg = config.get()
  local km = cfg.keymaps
  local mapped = {}

  local function set(lhs, rhs, desc, mode)
    if not is_enabled(lhs) then return end
    mode = mode or "n"
    local prior = capture_prior_mapping(bufnr, mode, lhs)
    vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, noremap = true, silent = true, nowait = true, desc = desc })
    table.insert(mapped, { mode = mode, lhs = lhs, rhs = rhs, prior = prior })
  end

  set(km.add_comment, function() comments.add_with_menu() end, "Add comment (pick type)")
  set(km.add_comment, ":<C-u>lua require('review.comments').add_for_range()<CR>", "Add comment for selection", "x")
  set(km.add_file_comment, function() comments.file_comment() end, "File comment")
  set(km.delete_comment, function() comments.delete_at_cursor() end, "Delete comment")
  set(km.edit_comment, function() comments.edit_at_cursor() end, "Edit comment")
  set(km.list_comments, function() comments.list() end, "List all comments")
  set(km.export_clipboard, function() export.to_clipboard() end, "Export to clipboard")
  set(km.send_sidekick, function() export.to_sidekick() end, "Send to sidekick")
  set(km.clear_comments, function() require("review").clear_comments() end, "Clear all comments")
  set(km.next_comment, function() comments.goto_next() end, "Next comment")
  set(km.prev_comment, function() comments.goto_prev() end, "Previous comment")

  set(km.close, function() require("review").close() end, "Close")
  set(km.show_help, show_help, "Show help")

  keymapped_buffers[bufnr] = mapped
end

local augroup, pending

---@param tabpage number
function M.setup_keymaps(tabpage)
  if tabpage ~= vim.api.nvim_get_current_tabpage() then return end
  local left, right = require("review.diff").get_buffers(tabpage)

  -- The engine queues its keymap reassertion before publishing open/file
  -- change, and again on BufEnter/LspAttach. Release our layer before it
  -- snapshots displaced maps; install after it in the same scheduled queue.
  local function after_engine()
    M.clear_keymaps()
    local request = {}
    pending = request
    vim.schedule(function()
      if pending ~= request or tabpage ~= vim.api.nvim_get_current_tabpage() then return end
      pending = nil
      for _, buf in pairs({ left, right }) do
        if vim.api.nvim_buf_is_loaded(buf) and not keymapped_buffers[buf] then set_buffer_keymaps(buf) end
      end
    end)
  end

  -- Re-register after the engine's new source-buffer handlers on file change.
  augroup = vim.api.nvim_create_augroup("review_keymaps", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "LspAttach" }, {
    group = augroup,
    callback = function(args)
      if args.buf == left or args.buf == right then after_engine() end
    end,
  })
  vim.api.nvim_create_autocmd("TabLeave", { group = augroup, callback = M.clear_keymaps })
  after_engine()
end

function M.clear_keymaps()
  pending = nil
  for bufnr in pairs(keymapped_buffers) do
    clear_buffer_keymaps(bufnr)
  end
  keymapped_buffers = {}
end

function M.cleanup()
  if augroup then
    vim.api.nvim_del_augroup_by_id(augroup)
    augroup = nil
  end
  close_help()
  M.clear_keymaps()
end

M._test = {
  format_key = format_key,
  add_section = add_section,
  is_enabled = is_enabled,
}

return M
