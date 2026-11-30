-- Run from the review.nvim checkout:
-- DIFFBANDIT_DIR=/path/to/diffbandit.nvim nvim --headless -u NONE -i NONE -l tests/live_keymaps.lua
local api = vim.api
local repo = vim.fn.getcwd()
vim.opt.rtp:prepend(repo)
vim.opt.rtp:prepend(assert(vim.env.DIFFBANDIT_DIR, "set DIFFBANDIT_DIR to a local engine checkout"))
vim.env.REVIEW_NVIM_TEST_DATA_DIR = vim.fn.tempname()
local clipboard = {}
local function copy(reg)
  return function(lines) clipboard[reg] = table.concat(lines, "\n") end
end
local function paste() return { {}, "v" } end
vim.g.clipboard = { name = "isolated-test", copy = { ["+"] = copy("+"), ["*"] = copy("*") },
  paste = { ["+"] = paste, ["*"] = paste }, cache_enabled = 0 }

local fixture = vim.fn.tempname()
local clone = vim.system({ "git", "clone", "--quiet", "--local", repo, fixture }):wait()
assert(clone.code == 0, clone.stderr)
vim.cmd.cd(vim.fn.fnameescape(fixture))
local review, diff, store = require("review"), require("review.diff"), require("review.store")
local paths = { "README.md", "lua/review/init.lua" }
local function prior_close() error("displaced user mapping invoked") end
local user_buffers = {}
for _, path in ipairs(paths) do
  assert(vim.fn.writefile({ "", "live keymap check" }, path, "a") == 0)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.keymap.set("n", "q", prior_close, { buffer = buf })
  user_buffers[path] = buf
end
local function map(buf, lhs)
  return api.nvim_buf_call(buf, function() return vim.fn.maparg(lhs, "n", false, true) end)
end
local function drain()
  local done = false
  vim.schedule(function() done = true end)
  assert(vim.wait(2000, function() return done end), "event queue did not drain")
end
local function check_panes(tab)
  drain()
  local left, right = diff.get_buffers(tab)
  assert(left and right, "missing pane")
  for _, buf in ipairs({ left, right }) do
    assert(map(buf, "q").desc == "Close", "wrong q: " .. vim.inspect(map(buf, "q")))
    assert(map(buf, "X").desc == "Export to clipboard")
    assert((map(buf, "C").desc or ""):match("DiffBandit"), "lost engine commit-panel map")
  end
end
local origin = api.nvim_get_current_tabpage()
review.setup()
review.open()
assert(vim.wait(5000, function() return api.nvim_get_current_tabpage() ~= origin end), "worktree did not open")
local tab = api.nvim_get_current_tabpage()
check_panes(tab)
local _, first = diff.get_paths(tab)
local next_path = paths[first == paths[1] and 2 or 1]
assert(diff.jump_to_file(tab, next_path))
check_panes(tab)
assert(map(user_buffers[first], "q").callback == prior_close, "previous file lost its user mapping")
api.nvim_set_current_tabpage(origin)
api.nvim_set_current_tabpage(tab)
check_panes(tab)
local _, right = diff.get_buffers(tab)
assert(right == user_buffers[next_path], "expected the editable worktree buffer")
api.nvim_set_current_win(vim.fn.bufwinid(right))
check_panes(tab)
local added, err
store.add(next_path, 1, "note", "live q exports this comment", nil, "right", "live-test", function(c, e)
  added, err = c, e
end)
assert(vim.wait(3000, function() return added or err end) and added, tostring(err))
api.nvim_feedkeys("q", "mx", false)
assert(vim.wait(2000, function() return not api.nvim_tabpage_is_valid(tab) end), "mapped q did not close")
drain()
for _, reg in ipairs({ "+", "*" }) do
  assert((clipboard[reg] or ""):find("live q exports this comment", 1, true), "q did not export to " .. reg)
end
assert(map(right, "q").callback == prior_close, "closed session lost its user mapping")
print("PASS: both panes on open, file change and re-entry; mapped q exported and restored the working-tree maps")
