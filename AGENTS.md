# AGENTS.md

## Project Overview

review.nvim is a Lua plugin for annotating local Git diffs in Neovim. DiffBandit provides
both panes; review.nvim adds file, line, and range comments and exports them as Markdown.
`tkolleh/review.nvim` is a hard fork of `georgeguimaraes/review.nvim` as of `v2.0.0`:
Neovim and external reviewers share comments through DuckDB.

## Repo Map

- `plugin/review.lua` registers `:Review`; `lua/review/init.lua` handles setup and review lifecycle.
- `lua/review/diff.lua` is the DiffBandit adapter; `lua/review/hooks.lua` handles session events.
- `lua/review/comments.lua` handles comment actions; `lua/review/export.lua` builds the Markdown.
- `lua/review/store.lua` owns the in-memory comment cache, synchronous reads, and async writes.
- `lua/review/storage.lua` selects the database and bootstraps its schema; `lua/review/duckdb.lua` runs queries.
- `specs/review-diff-integration.allium` defines the DiffBandit contract; `specs/review-workflow.allium` covers review actions and `specs/review-storage.allium` covers persistence.
- `skills/review-nvim/` contains the external reviewer's CLI (`main.py`) and usage guide (`SKILL.md`).
- `tests/*_spec.lua` are Plenary specs. `tests/minimal_init.lua` sets up the headless test environment.

## Setup

- Runtime: Neovim ≥ 0.11, Git, `duckdb` on `PATH`, nui.nvim, and DiffBandit with session events and `goto_file`.
- Install the plugin and its dependencies using the lazy.nvim example in `README.md` → Installation.
- Run the commands below from the checkout root. The test recipes require `just`; there is no Lua build step.
- Plenary is cloned if missing. Set `PLENARY_DIR` to reuse a checkout; the default is `/tmp/plenary.nvim`.
- For DiffBandit development, use the working engine checkout (`~/ws/diffbandit.nvim` here) for API docs,
  configuration, and live checks so uncommitted engine changes are included.

## Common Commands

| Command | Purpose |
|---------|---------|
| `just --list` | List the available recipes. |
| `just test-file tests/comments_spec.lua` | Quick: run one spec; substitute the file for your change. |
| `just test` | Full Plenary suite. |
| `DIFFBANDIT_DIR="$HOME/ws/diffbandit.nvim" nvim --headless -u NONE -i NONE -l tests/live_keymaps.lua` | Check pane keymaps, restoration, and close/export against the local engine. Adjust the checkout path as needed. |

## Coding Conventions

- Match the surrounding Lua style. There is no configured formatter or linter.
- Keep setup side effects behind `initialized` in `init.lua`; preserve `vim.g.loaded_review` in the plugin entrypoint.
- Access DiffBandit only through `diff.lua`. Guard the import with `pcall(require, "diffbandit")`;
  report a missing engine with `vim.notify` at ERROR level, title `"review.nvim"`.
- Refresh persisted comments with `store.sync_from_storage(callback)` (formerly `store.load()`).
  Put work that needs fresh data in the callback; synchronous reads see the cache.
- Keep DuckDB calls short-lived: one CLI subprocess via `vim.system` with a timeout, no persistent connection
  or FFI binding. `query_with_retry` retries only on lock contention.
- Favor pure helpers and tagged shapes. JSON `null` decodes to `vim.NIL`; normalize absent optional fields
  as specified by `OptionalFieldsPersistAsAbsent`.
- For storage or schema changes, consult the Allium spec and `skills/review-nvim/SKILL.md`; use the skill
  for comment access rather than ad-hoc SQL. Mirror schema and revision-key changes in Python's `SCHEMA_SQL` and `_rev_key`.

## Change Workflow

1. Start in the owning module and keep the diff focused on one behavior.
2. Add or update its spec in `tests/` (one file per concern), then run the single-spec recipe.
3. Run `just test` for changes shared across concerns. For pane keymap changes, also run the live check above.
4. Leave `CHANGELOG.md`, `.release-please-manifest.json`, and versions to release-please.
   Use a `BREAKING CHANGE:` commit footer for a major bump.
5. Get explicit confirmation before destructive actions (force-push, hard reset, branch deletion, deployment).
   Do not commit secrets, credentials, or PII.

## Gotchas

- DiffBandit registers the session before `DiffBanditSessionOpen` fires. Use public getters and `User` events;
  leave pane focus and editability to the engine.
- Capture each tab's database scope once (`storage.capture_scope`). Files under `stdpath("data")/review/`
  are keyed by project hash plus branch or revision range; switching tabs or changing cwd must not redirect writes.
- In a range, tip `HEAD` follows the branch (short SHA if detached); other HEAD-relative revisions and SHAs
  pin to a commit. Keep ref names whole before filename sanitization. `:Review merge-base` reuses the range flow.
- Plenary runs specs in concurrent Neovim processes. Each must mint its own `REVIEW_NVIM_TEST_DATA_DIR`;
  inheriting the parent's directory reintroduces DuckDB writer-lock collisions.
- `color_dark` and `color_light` are generated columns. `CREATE TABLE IF NOT EXISTS` does not upgrade old
  databases, and DuckDB cannot add generated columns with `ALTER TABLE`. Never migrate, expire, or clear
  databases automatically. Export or back up comments before an explicitly confirmed `:Review clear` resets that scope.

## When You're Stuck

- Prefer the smallest reproducible check that exercises the change.
- If a command fails due to environment or tooling, report the exact error and stop rather than looping.
- Ask one targeted question instead of guessing, especially before making an architectural decision.
