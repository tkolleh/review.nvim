# Accept an editable working-tree "right" pane; drop review.nvim's diff-buffer lock

review.nvim historically locked both diff buffers read-only (`hooks.lua`'s `prior_editability`
bookkeeping) so a reviewer could not accidentally type into the code under review — a guarantee
that existed only because codediff.nvim rendered the modified side in the working-tree file's own
buffer, forcing review.nvim to own editability. Migrating to diffbandit.nvim, the diff engine owns
editability: commit/range reviews are already read-only on both panes, and a working-tree review's
right ("new") pane is a live, editable, writable buffer — diffbandit's core feature. We drop the
lock and accept that a reviewer can edit the working tree while reviewing, rather than re-asserting
read-only and re-fighting the diff engine's editability model.

**Considered and rejected:**
- Re-lock both buffers read-only even for working-tree reviews — preserves the no-accidental-edits
  guarantee but breaks diffbandit's editable-right, and reintroduces the fragile
  `modifiable`/`readonly` restore logic that bugged the codediff integration (georgeguimaraes/review.nvim#38).
- Lock only commit/range reviews — redundant; diffbandit already makes those read-only.
