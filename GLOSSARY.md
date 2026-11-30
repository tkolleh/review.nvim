# review.nvim

DiffBandit displays the diff; review.nvim annotates it and stores comments per branch or revision range.

## Language

**Review session**:
The interactive review context a reviewer works in: the set of comments scoped to one **diff session** in a Neovim tabpage.
_Avoid_: session (unqualified)

**Diff session**:
The **diff engine**'s live diff view in a single Neovim tabpage, which a **review session** observes and renders its comments into.
_Avoid_: review tab (the tab contains the session)

**Diff engine**:
The external diff viewer review.nvim integrates with (diffbandit.nvim). Rendering, editability, and session-lifecycle notifications belong to it, not to review.nvim.

**Side**:
Which pane of a diff a line **Comment** anchors to: `left` (source/original) or `right` (destination/modified).
_Avoid_: old/new, base/head, before/after
