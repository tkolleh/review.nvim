local keymaps = require("review.keymaps")
local config = require("review.config")

-- Covers the readonly-only-and-bracket-keymaps plan's target keymap table:
-- comment actions collapsed to a single <localleader> letter each, and the
-- motions that scheme frees up (e, f, F, i, d) left untouched by review so
-- they fall through to Neovim's built-ins.
describe("keymaps single-letter comment scheme", function()
  local orig_buf, mod_buf
  local real_diff
  local km

  local function is_mapped(lhs)
    local mapping = vim.fn.maparg(lhs, "n", false, true)
    return not vim.tbl_isempty(mapping)
  end

  local function settle()
    local done = false
    vim.schedule(function() done = true end)
    assert.is_true(vim.wait(1000, function() return done end))
  end

  before_each(function()
    config.setup()
    km = config.get().keymaps

    orig_buf = vim.api.nvim_create_buf(false, true)
    mod_buf = vim.api.nvim_create_buf(false, true)

    real_diff = package.loaded["review.diff"]
    package.loaded["review.diff"] = {
      get_buffers = function(tabpage)
        assert.equals(vim.api.nvim_get_current_tabpage(), tabpage)
        return orig_buf, mod_buf
      end,
    }

    vim.api.nvim_set_current_buf(mod_buf)
    keymaps.setup_keymaps(vim.api.nvim_get_current_tabpage())
    settle()
  end)

  after_each(function()
    keymaps.cleanup()
    package.loaded["review.diff"] = real_diff

    for _, buf in ipairs({ orig_buf, mod_buf }) do
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
  end)

  it("layers review after a queued engine reassertion and restores the engine callback", function()
    keymaps.cleanup()
    local engine_close = function() end
    local observed = {}
    local function engine_setup()
      vim.keymap.set("n", "q", engine_close, { buffer = mod_buf })
      vim.schedule(function()
        observed[#observed + 1] = vim.fn.maparg("q", "n", false, true).callback
        vim.keymap.set("n", "q", engine_close, { buffer = mod_buf })
      end)
    end
    engine_setup()
    vim.api.nvim_create_autocmd("LspAttach", {
      buffer = mod_buf, once = true, callback = function()
        vim.schedule(function()
          observed[#observed + 1] = vim.fn.maparg("q", "n", false, true).callback
          vim.keymap.set("n", "q", engine_close, { buffer = mod_buf })
        end)
      end,
    })
    keymaps.setup_keymaps(vim.api.nvim_get_current_tabpage())
    settle()
    assert.equals("Close", vim.fn.maparg("q", "n", false, true).desc)
    vim.api.nvim_exec_autocmds("LspAttach", { buffer = mod_buf })
    settle()
    assert.equals("Close", vim.fn.maparg("q", "n", false, true).desc)
    keymaps.cleanup()
    assert.same({ engine_close, engine_close }, observed)
    assert.equals(engine_close, vim.fn.maparg("q", "n", false, true).callback)
  end)

  it("binds X on both panes without taking the commit panel's C", function()
    for _, buf in ipairs({ orig_buf, mod_buf }) do
      vim.api.nvim_buf_call(buf, function()
        assert.equals("Export to clipboard", vim.fn.maparg("X", "n", false, true).desc)
        assert.is_false(is_mapped("C"))
      end)
    end
  end)

  it("restores the previous file's mappings on file change, even from a panel", function()
    local tab = vim.api.nvim_get_current_tabpage()
    local prior, panel = mod_buf, vim.api.nvim_create_buf(false, true)
    keymaps.clear_keymaps()
    vim.keymap.set("n", "X", "<Nop>", { buffer = prior, desc = "prior" })
    keymaps.setup_keymaps(tab)
    settle()
    mod_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(panel)
    keymaps.setup_keymaps(tab)
    settle()
    assert.is_false(is_mapped("X"))
    vim.api.nvim_buf_call(prior, function()
      assert.equals("prior", vim.fn.maparg("X", "n", false, true).desc)
    end)
    vim.api.nvim_buf_call(mod_buf, function() assert.is_true(is_mapped("X")) end)
    vim.api.nvim_buf_delete(prior, { force = true })
    vim.api.nvim_buf_delete(panel, { force = true })
  end)

  it("leaves shared working-tree buffers unmapped outside the session tab", function()
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    vim.api.nvim_set_current_buf(mod_buf)
    keymaps.setup_keymaps(tab) -- a background file-change event
    settle()
    assert.is_nil(vim.fn.maparg(km.add_comment, "x", false, true).desc)
    local leaked = is_mapped("X")
    vim.cmd("tabclose!")
    assert.is_false(leaked)
  end)

  it("binds the four localleader comment actions", function()
    assert.is_true(is_mapped(km.add_comment), "add_comment not bound")
    assert.is_true(is_mapped(km.add_file_comment), "add_file_comment not bound")
    assert.is_true(is_mapped(km.edit_comment), "edit_comment not bound")
    assert.is_true(is_mapped(km.delete_comment), "delete_comment not bound")
  end)

  it("leaves the freed motions e, f, F, i, d with no buffer-local mapping", function()
    for _, key in ipairs({ "e", "f", "F", "i", "d" }) do
      assert.is_false(is_mapped(key), key .. " should have no buffer-local mapping")
    end
  end)

  it("no longer binds the removed toggle_readonly and file-panel keys", function()
    for _, key in ipairs({ "R", "<Tab>", "<S-Tab>" }) do
      assert.is_false(is_mapped(key), key .. " should have no buffer-local mapping")
    end
  end)
end)
