local store = require("review.store")
local helpers = require("tests.helpers")
local marks = require("review.marks")
local config = require("review.config")

describe("path relativization for comment rendering", function()
  local bufnr

  before_each(function()
    store.clear()
    config.setup()

    bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
      "local M = {}",
      "",
      "function M.hello()",
      "  print('hello')",
      "end",
      "",
      "return M",
    })
    vim.api.nvim_set_current_buf(bufnr)
  end)

  after_each(function()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
  end)

  describe("monorepo path mismatch", function()
    -- Simulates the real bug: CWD is a subdirectory of git_root (e.g., backend/ngen/),
    -- so lifecycle.get_paths() returns paths relative to CWD (e.g., ".github/workflows/ci.yml")
    -- but comments are stored relative to git_root (e.g., "backend/ngen/.github/workflows/ci.yml").
    -- render_for_buffer must use the git_root-relative path to find stored comments.

    it("finds comments when stored with git-root-relative path but buffer uses CWD-relative path", function()
      -- Comment stored with full git-root-relative path (as get_cursor_position does)
      helpers.add(store, "backend/ngen/.github/workflows/ci.yml", 3, "issue", "Fix this workflow")

      -- Rendering uses git-root-relative path via file_override (after relativization fix)
      marks.render_for_buffer(bufnr, "right", "backend/ngen/.github/workflows/ci.yml")

      local ns_id = vim.api.nvim_create_namespace("review")
      local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(1, #extmarks)
    end)

    it("does NOT find comments when file_override uses wrong relative base", function()
      -- Comment stored with git-root-relative path
      helpers.add(store, "backend/ngen/.github/workflows/ci.yml", 3, "issue", "Fix this workflow")

      -- If we pass CWD-relative path (the bug), it won't match
      marks.render_for_buffer(bufnr, "right", ".github/workflows/ci.yml")

      local ns_id = vim.api.nvim_create_namespace("review")
      local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(0, #extmarks)
    end)

    it("renders on both sides with git-root-relative paths", function()
      helpers.add(store, "backend/ngen/src/app.lua", 3, "note", "Left side note", nil, "left")
      helpers.add(store, "backend/ngen/src/app.lua", 3, "suggestion", "Right side suggestion", nil, "right")

      local orig_buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(orig_buf, 0, -1, false, {
        "line 1", "line 2", "line 3", "line 4",
      })

      marks.render_for_buffer(orig_buf, "left", "backend/ngen/src/app.lua")
      marks.render_for_buffer(bufnr, "right", "backend/ngen/src/app.lua")

      local ns_id = vim.api.nvim_create_namespace("review")
      local orig_marks = vim.api.nvim_buf_get_extmarks(orig_buf, ns_id, 0, -1, { details = true })
      local mod_marks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(1, #orig_marks)
      assert.equals(1, #mod_marks)

      vim.api.nvim_buf_delete(orig_buf, { force = true })
    end)
  end)

  describe("path consistency between store and render", function()
    it("comment stored and rendered with same normalized path are found", function()
      local path = "src/components/Button.tsx"
      helpers.add(store, path, 3, "issue", "Needs accessibility attrs")
      marks.render_for_buffer(bufnr, "right", path)

      local ns_id = vim.api.nvim_create_namespace("review")
      local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(1, #extmarks)
    end)

    it("comment stored with leading ./ is found when rendered without", function()
      -- normalize_path strips leading ./ so both should match
      helpers.add(store, "src/app.lua", 3, "issue", "Fix")
      marks.render_for_buffer(bufnr, nil, "./src/app.lua")

      local ns_id = vim.api.nvim_create_namespace("review")
      local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(1, #extmarks)
    end)

    it("multiple comments on same git-root-relative file all render", function()
      local path = "backend/ngen/lib/utils.ex"
      helpers.add(store, path, 1, "note", "First")
      helpers.add(store, path, 3, "issue", "Second")
      helpers.add(store, path, 5, "suggestion", "Third")

      marks.render_for_buffer(bufnr, nil, path)

      local ns_id = vim.api.nvim_create_namespace("review")
      local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

      assert.equals(3, #extmarks)
    end)
  end)
end)
