local M = {}

local marks = require("review.marks")
local store = require("review.store")

-- Only the foreground review owns buffer-local UI and the storage poll.
-- A timer handle doubles as the generation token for queued callbacks.
local active_tab, sync_timer
local previous_left, previous_right
local SYNC_POLL_INTERVAL_MS = 1000

function M.get_current_tabpage()
  if active_tab == vim.api.nvim_get_current_tabpage() then
    return active_tab
  end
end

function M.get_session()
  return require("review.diff").get_session(vim.api.nvim_get_current_tabpage())
end

function M.get_buffers(tabpage)
  return require("review.diff").get_buffers(tabpage or vim.api.nvim_get_current_tabpage())
end

function M.get_paths(tabpage)
  return require("review.diff").get_paths(tabpage or vim.api.nvim_get_current_tabpage())
end

function M.get_cursor_position()
  return require("review.diff").get_cursor_position()
end

function M.get_visual_range()
  return require("review.diff").get_visual_range()
end

function M.on_session_closed(tabpage)
  if not active_tab or active_tab ~= tabpage then return end
  active_tab = nil
  previous_left, previous_right = nil, nil
  sync_timer:stop()
  sync_timer:close()
  sync_timer = nil
  require("review.keymaps").cleanup()
  marks.clear_all()
end

function M.on_session_created(tabpage)
  if tabpage ~= vim.api.nvim_get_current_tabpage() then return end
  if active_tab ~= tabpage then
    M.on_session_closed(active_tab)
    active_tab = tabpage
    local timer = vim.uv.new_timer()
    sync_timer = timer
    local function current()
      return sync_timer == timer and M.get_current_tabpage() == tabpage
    end
    local loading = false
    timer:start(SYNC_POLL_INTERVAL_MS, SYNC_POLL_INTERVAL_MS, vim.schedule_wrap(function()
      if not current() or loading then return end
      loading = true
      store.sync_from_storage(function(ok)
        loading = false
        if ok and current() then marks.refresh(tabpage) end
      end)
    end))
  end
  -- Let the engine finish laying out its panes before the initial render.
  local generation = sync_timer
  vim.schedule(function()
    if sync_timer == generation then M.on_file_changed(tabpage) end
  end)
end

function M.on_file_changed(tabpage)
  if not tabpage or tabpage ~= M.get_current_tabpage() then return end
  local left, right = M.get_buffers(tabpage)
  if (previous_left and previous_left ~= left) or (previous_right and previous_right ~= right) then
    marks.clear_all()
  end
  previous_left, previous_right = left, right
  marks.refresh(tabpage)
end

return M
