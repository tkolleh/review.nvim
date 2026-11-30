# review.nvim

Code review annotations rendered into an external diff viewer, persisted per branch.

## Language

**Review session**:
The interactive review context a reviewer works in: the set of comments scoped to one **diff session** in a Neovim tabpage.
_Avoid_: session (unqualified)

**Diff session**:
The **diff engine**'s live diff view in a single Neovim tabpage, which a **review session** observes and renders its comments into.
_Avoid_: codediff session, review tab

**Diff engine**:
The external diff viewer review.nvim integrates with (diffbandit.nvim). Rendering, editability, and session-lifecycle notifications belong to it, not to review.nvim.
_Avoid_: codediff

**Side**:
Which pane of a diff a line **Comment** anchors to: `left` (source/original) or `right` (destination/modified).
_Avoid_: old/new, base/head, before/after
