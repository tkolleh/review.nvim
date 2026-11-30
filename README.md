# review.nvim 🧐

Annotate local Git diffs in DiffBandit’s left and right panes, then share the comments as Markdown.

> **Hard fork** of [georgeguimaraes/review.nvim](https://github.com/georgeguimaraes/review.nvim) as of `v2.0.0`: storage was rewritten onto DuckDB (multi-writer safe), and the focus is now general-purpose multi-author commenting.

## Scope

review.nvim reviews local diffs (working tree, commits, revision ranges) — it does not integrate with GitHub/GitLab pull or merge requests. For reviewing and commenting on PRs/MRs from within Neovim, see [octo.nvim](https://github.com/pwntester/octo.nvim).

## Features

- Add comments to specific lines in diff view (Note, Suggestion, Issue, Praise)
- Comment borders are colored per author and adapt to `:set background`
- Comments persist per branch in a local DuckDB file (`~/.local/share/nvim/review/`), safe for concurrent writers (e.g. you and an AI agent)
- An AI agent can read and add comments in that file via a bundled [skill](skills/review-nvim), without opening Neovim
- Auto-export comments to clipboard when closing
- Send comments directly to [sidekick.nvim](https://github.com/folke/sidekick.nvim) for AI chat
- Commit picker modal to select specific commits to review
- Annotate either pane of a diffbandit.nvim diff

## Requirements

- Neovim >= 0.11 and Git
- [diffbandit.nvim](https://github.com/tkolleh/diffbandit.nvim/tree/feat/integation) with the session events and `goto_file` API (tested at `d760271`)
- [nui.nvim](https://github.com/MunifTanjim/nui.nvim)
- [`duckdb`](https://duckdb.org) CLI on your `$PATH` (used for comment storage)

## Installation

Using lazy.nvim with a local DiffBandit checkout (adjust `dir` to its location):

```lua
{
  "tkolleh/review.nvim",
  dependencies = {
    -- For local development, load the working checkout, including uncommitted changes.
    { dir = vim.fn.expand("~/ws/diffbandit.nvim") },
    "MunifTanjim/nui.nvim",
  },
  cmd = { "Review" },
  keys = {
    { "<leader>r", "<cmd>Review<cr>", desc = "Review" },
    { "<leader>R", "<cmd>Review commits<cr>", desc = "Review commits" },
  },
  opts = {},
}
```

## Usage

```vim
:Review              " Open a working-tree diff with review keymaps
:Review open         " Same as above
:Review commits      " Select commits to review (picker modal)
:Review commits SHA  " Review a single commit (diffs SHA^ against SHA)
:Review commits REV1 REV2  " Review specific revision range (skips picker)
:Review merge-base REV1 [REV2]  " Review REV2 (default HEAD) since its merge base with REV1, like a PR
:Review close        " Close and export comments to clipboard
:Review export       " Export comments to clipboard
:Review preview      " Preview exported markdown in split
:Review sidekick     " Send comments to sidekick.nvim
:Review list         " List all comments
:Review clear        " Clear all comments
```

## Workflow

Open a review with `:Review` (staged/unstaged changes) or `:Review commits` (pick specific commits). For a PR-style review, run `:Review merge-base origin/main`. DiffBandit owns the two panes: the left shows the source, and the right shows the destination. In a working-tree diff you can edit the file in the right pane; commit and range snapshots stay read-only.

Press `<localleader>c` on a line to comment; pick a type (note, suggestion, issue, praise) from the menu. The comment renders as a box below the line with a sign in the gutter.

Visually select a range before `<localleader>c` for a multi-line comment, or press `<localleader>f` for a file-level comment. Line and range comments appear only on the pane where you placed them.

Use `]n`/`[n` to jump between comments, `<localleader>e` to edit, `<localleader>d` to delete, `c` to list and jump to any comment.

Press `q` to copy all comments as [Markdown](#export-format) and close the review. Press `X` to copy and preview them without closing, or `S` to send them to sidekick.nvim. Comments persist per branch or revision range without an expiry date. Closing a review or Neovim never deletes its database.

Author border colors are computed by DuckDB (a `GENERATED ALWAYS AS` column), so they only apply to sessions created after upgrading; run `:Review clear` to reset an older session file.

## Agent comments

An AI agent can read and add comments in the same DuckDB file from the CLI, so you and an agent can converse in one review thread without opening Neovim. Install the bundled [skill](skills/review-nvim) with [`npx skills`](https://skills.sh):

```bash
npx skills@latest add https://github.com/tkolleh/review.nvim/tree/main/skills/review-nvim
```

## Keybindings and configuration (in diff view)

Review mappings apply to the two diff panes. Each key is an option under `opts.keymaps`; set it to `false` to disable it.

| Key | Option | Action |
|-----|--------|--------|
| `<localleader>c` | `add_comment` | Add comment (pick type from menu) |
| `<localleader>f` | `add_file_comment` | Add file-level comment |
| `<localleader>e` | `edit_comment` | Edit comment at cursor |
| `<localleader>d` | `delete_comment` | Delete comment at cursor |
| `]n` / `[n` | `next_comment` / `prev_comment` | Jump to next/previous comment |
| `c` | `list_comments` | List all comments |
| `X` | `export_clipboard` | Export to clipboard and show preview |
| `S` | `send_sidekick` | Send comments to sidekick.nvim |
| `<C-r>` | `clear_comments` | Clear all comments |
| `q` | `close` | Close and export comments to clipboard |
| `?` | `show_help` | Show review.nvim keymap help |

DiffBandit provides `]f` / `[f` for files, `C` for the commit panel, and `g?` for its keymap help.

**Comment popup** (when adding/editing):
| Key | Option | Action |
|-----|--------|--------|
| `Enter` | — | Insert newline (multi-line comments supported) |
| `Ctrl+s` | `popup_submit` | Submit comment |
| `Tab` | `popup_cycle_type` | Cycle comment type |
| `Esc` / `q` | `popup_cancel` | Cancel (normal mode) |


## Export Format

Comments are exported as Markdown optimized for AI consumption:

```markdown
I reviewed your code and have the following comments. Please address them.

Comment types: ISSUE (problems to fix), SUGGESTION (improvements), NOTE (observations), PRAISE (positive feedback)

1. **[ISSUE]** `src/components/Button.tsx:23` - Wrapping onClick creates a new function every render
2. **[SUGGESTION]** `src/utils/api.ts:~45` - The old implementation was cleaner
3. **[PRAISE]** `src/hooks/useAuth.ts:12-18` - Clean implementation of the auth flow
```

Lines prefixed with `~` (e.g. `:~45`) refer to the left pane. Unprefixed line numbers refer to the right pane. Range comments use `start-end` notation.

**Upgrading:** persisted line comments now use `left` or `right`. Existing databases retain their legacy side constraint: their line comments no longer render, and new line comments cannot be saved. Export or back up comments you want to keep, then run `:Review clear` in each affected review to reset its database. This deletes all comments in that scope; there is no automatic migration. Update the bundled agent skill alongside the plugin so both writers use the same values.

## Running Tests

```bash
just test
```

To check pane mappings and close/export against a real DiffBandit checkout:

```bash
DIFFBANDIT_DIR="$HOME/ws/diffbandit.nvim" nvim --headless -u NONE -i NONE -l tests/live_keymaps.lua
```


## 🌟 Credits

The PR review panel is heavily inspired by [tuicr](https://github.com/agavra/tuicr).
