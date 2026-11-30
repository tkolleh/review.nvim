# AGENTS.md

## Project Overview
review.nvim is a Neovim plugin that adds code review annotations on top of
[diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim): comment on lines/ranges in a diff
view, persist comments per git branch, export as AI-friendly Markdown. Plain Lua plugin
(`lua/review/*` + `plugin/review.lua`), tested with plenary.nvim.

`tkolleh/review.nvim` (`origin`) is a **hard fork** of `georgeguimaraes/review.nvim` (`upstream`
remote), diverged as of `v2.0.0`: storage was rewritten onto DuckDB (multi-writer) and the
direction shifted toward general-purpose multi-author commenting.

## Architecture
- Layering: `store.lua` (in-memory cache, sync reads) -> `storage.lua` (DuckDB persistence, schema
  bootstrap) -> `duckdb.lua` (short-lived `duckdb <db> -c "<sql>"` subprocess
  per call via `vim.system`; `query_with_retry` retries on lock contention only).
- Loading persisted comments is async: `store.sync_from_storage(callback)` (renamed from
  `store.load()`; grep for `store.load(` before trusting a remaining caller).
- DB files live in `~/.local/share/nvim/review/{project-hash}-{branch}.duckdb`, scoped per git
  branch or explicit revision range (`storage.set_revisions`, which resolves keys once: a literal
  REV2 `HEAD` keys on the branch; other HEAD-relative revs and SHAs on the short SHA; ref names whole).
  `:Review merge-base` resolves `git merge-base`, then reuses the range flow.
- `review_comments.color_dark`/`color_light` are `GENERATED ALWAYS AS` columns. The schema and the
  key logic are mirrored in `skills/review-nvim/main.py` (`SCHEMA_SQL`, `_rev_key`) — keep in sync.
- `specs/review-storage.allium` is the behavioural spec for storage; consult it before changing
  `storage.lua`/`duckdb.lua` semantics. `docs/research/` is background, not authoritative.

## Commands
- For plugins under active local development, use the working checkout for source, API docs,
  configuration and integration tests. DiffBandit's checkout is `~/ws/diffbandit.nvim`;
  set `DIFFBANDIT_DIR` to that path for headless validation so uncommitted engine edits are included.
- Run `just --list`; `just test` runs the full suite, `just test-file tests/<name>_spec.lua` one spec.
- Needs Neovim >= 0.11, diffbandit.nvim, nui.nvim, and the `duckdb` CLI on `$PATH`. Tests clone
  plenary.nvim into `/tmp/plenary.nvim` if `PLENARY_DIR` is unset.
- No linter/formatter is configured; match the style of the file you're editing.

## Conventions
- Never add a long-lived DuckDB connection or FFI binding (crash isolation, `vim.system` timeout).
- Preserve per-branch/revision-range storage scoping so comments don't leak across reviews.
- Only `lua/review/diff.lua` accesses the engine. `pcall(require, "diffbandit")` before use; on failure `vim.notify(..., ERROR)` with title
  `"review.nvim"`.
- Favor pure helpers and tagged shapes over optional-field soup. `vim.json.decode` turns JSON
  `null` into `vim.NIL`, not `nil` — see `OptionalFieldsPersistAsAbsent` in the Allium spec.
- New setup-time side effects in `init.lua` go behind its `initialized` guard; keep the
  `vim.g.loaded_review` guard in `plugin/review.lua`.
- Add a spec in `tests/` (one file per concern) with every change; keep diffs small.

## Gotchas
- DiffBandit registers the session before firing `DiffBanditSessionOpen`. Use its public getters
  and `User` events; keep editability and pane focus under the engine's control.
- Tests run as concurrent `nvim --headless` processes; each needs its own
  `REVIEW_NVIM_TEST_DATA_DIR` (see `tests/minimal_init.lua`) or they hit DuckDB's single-writer lock.
- DuckDB rejects `ALTER TABLE ... ADD COLUMN ... GENERATED ALWAYS AS`, and bootstrap is
  `CREATE TABLE IF NOT EXISTS`, so new generated columns never reach old `.duckdb` files. By
  design: `:Review clear` is the reset path; no migration code.
- Never expire or automatically clear review databases. Only an explicitly confirmed `:Review clear` resets the current scope.
- Releases are automated by `release-please`; never hand-edit `CHANGELOG.md`,
  `.release-please-manifest.json`, or versions. A major bump comes from a `BREAKING CHANGE:` footer.

## Agent Rules
- For anything touching comment storage/schema, use the repo's `skills/review-nvim/SKILL.md`
  instead of ad-hoc DuckDB queries.
- Never run destructive commands (force-push, hard reset, branch deletion, production deploys)
  without explicit human confirmation.
- Do NOT commit secrets, credentials, or PII.

## When You're Stuck
- Ask 1 targeted question instead of guessing.
- If commands fail due to environment/tooling, report the exact error and STOP rather than looping.
- Prefer the smallest reproducible check that validates the change.
- When uncertain about architectural decisions, ask before implementing.

<!-- gortex:communities:start -->
## Community Skills

| Area | Description | Explore |
|------|-------------|---------|
| Review Notify | 28 symbols | `analyze(operation:"communities", id:"community-0")` |
| 1 Dirs Run Duckdb | 18 symbols | `analyze(operation:"communities", id:"community-17")` |
| Review Literal | 18 symbols | `analyze(operation:"communities", id:"community-14")` |
| 1 Dirs Cmd Read | 16 symbols | `analyze(operation:"communities", id:"community-19")` |
| Review Render For Buffer | 14 symbols | `analyze(operation:"communities", id:"community-7")` |
| Review To Clipboard | 13 symbols | `analyze(operation:"communities", id:"community-1")` |
| Review Get Session | 13 symbols | `analyze(operation:"communities", id:"community-4")` |
| 1 Dirs Get Storage Path | 13 symbols | `analyze(operation:"communities", id:"community-18")` |
| Review Open | 12 symbols | `analyze(operation:"communities", id:"community-8")` |
| Review On Session Created | 12 symbols | `analyze(operation:"communities", id:"community-3")` |
| Review M Storage | 12 symbols | `analyze(operation:"communities", id:"community-13")` |
| Review Get Storage Path | 10 symbols | `analyze(operation:"communities", id:"community-10")` |
| 1 Dirs Rev Key | 10 symbols | `analyze(operation:"communities", id:"community-16")` |
| Review Set | 9 symbols | `analyze(operation:"communities", id:"community-5")` |
| 1 Dirs Join | 5 symbols | `analyze(operation:"communities", id:"community-15")` |
| Review Show Help | 5 symbols | `analyze(operation:"communities", id:"community-6")` |
| Tests Delete | 4 symbols | `analyze(operation:"communities", id:"community-20")` |
| Review Restore Focus | 4 symbols | `analyze(operation:"communities", id:"community-9")` |
| Review Rev Key | 4 symbols | `analyze(operation:"communities", id:"community-11")` |
| Review List | 4 symbols | `analyze(operation:"communities", id:"community-12")` |

<!-- gortex:communities:end -->
