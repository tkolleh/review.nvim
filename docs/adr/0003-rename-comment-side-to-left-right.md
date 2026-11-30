# Rename the comment `side` vocabulary from old/new to left/right

The `Comment.side` field was historically named `old`/`new` to describe which pane of a codediff
view a line comment anchored to. diffbandit.nvim names its two panes `left` (source/original) and
`right` (destination/modified), so we rename the domain term to `left`/`right` end-to-end — spec,
storage schema, and the persisted values in existing per-branch DuckDB files — rather than keeping
two vocabularies that map by convention.

**Consequences:**
- Breaking: existing sessions' rows persisted with `side = 'old'`/`'new'` will no longer match the
  new `'left'`/`'right'` values and are effectively orphaned. This is accepted because review.nvim
  has no schema-migration code by design. Existing databases persist until the user explicitly
  confirms `:Review clear`; export or back up wanted comments before resetting.
