# review.nvim

DiffBandit displays local Git diffs in Neovim. Review.nvim adds comments to those panes and
persists them in a DuckDB database for the branch or revision range. See the [glossary](GLOSSARY.md)
for the distinction between a DiffBandit session and a review session.

## Storage terminology

**Comment Clear** (`clear_comments`, default `<C-r>`): After confirmation, hide every author’s
comments in the current review by setting `deleted_at`. The database file is kept.

**Soft-deleted comment**: A row with `deleted_at` set. It is omitted from review lists, exports,
and edit targets, but remains in the database. Neither rows nor inactive databases expire.

**Storage Reset** (`:Review clear`): After explicit user confirmation, delete the current branch
or revision range’s database, including hidden rows. Export or back up comments before using
this command to reset an incompatible schema. Opening and closing DiffBandit never triggers a reset.
