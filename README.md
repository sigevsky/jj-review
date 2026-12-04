# jj-review

Review a Jujutsu workspace in Neovim without an LSP, project import, or checkout. A Snacks sidebar lists only the changed files; Enter updates the diff without moving focus. Single-child folders are compacted, and conventional JVM paths are grouped by module and source set.

## Install with lazy.nvim

Tested with Neovim 0.12.2, jj 0.41.0, and [snacks.nvim](https://github.com/folke/snacks.nvim). Requires `jj` on PATH. LazyVim itself is not required. Example lazy.nvim spec:

```lua
return {
  'sigevsky/jj-review',
  lazy = false,
  dependencies = { { 'folke/snacks.nvim', opts = { picker = { enabled = true } } } },
  main = 'jjreview',
  opts = { keymaps = true }, -- optional: global review shortcuts below
}
```

## Review

From a jj workspace, `nvim '+JJStackReview master'` opens the first non-empty changeset in `master..@`. The range is oldest first; each diff and raw view uses immutable commit IDs from the start of the review. Merge changesets are compared to the first parent. Rerun the command to pick up rewritten changes.

`:JJReview master` pins **one base commit** when the tree opens. The file list comes from jj at that point; opening a listed file compares the pinned base to its current working contents, including unsaved Neovim edits. Closing the sidebar and reopening it with `<leader>jr` keeps that base and file list. Rerun `:JJReview` to refresh both. With no argument it reuses the last successful combined base expression for that workspace, otherwise `@-`. `:JJStackReview` without a base uses that remembered expression or `trunk()`.

Both layouts label line-ending, final-newline, and executable-bit changes above the code pane. Historical file reads do not snapshot unrelated workspace edits.

| Shortcut | Action |
| --- | --- |
| `<leader>jr` | Open/focus the changed-files tree |
| `Enter`, `h`, `E`, `/` in the tree | Open/toggle item, collapse, expand all, search |
| `]j`, `[j`, `<leader>jc` | Next, previous, choose changeset |
| `<leader>jd` | Toggle unified (default) / side-by-side |
| `]c`, `[c` in the diff | Next / previous hunk |
| `<leader>jo` or `Ctrl-Down` | Raw file at the corresponding line: editable in combined mode; read-only revision in stack mode |

This is a text reviewer, not a merge or binary diff tool. Unified view loads the complete file in memory. For paths/revsets containing shell metacharacters, quote the entire `+JJReview …` argument when launching Neovim.

## Development

`lua/jjreview/repo.lua` is the jj boundary; `init.lua` coordinates review tabs and revisions. `tree.lua` drives Snacks. `view.lua` owns the code panes, `patch.lua` builds the unified line map, and `unified.lua` renders it. `plugin/jjreview.lua` registers the Ex commands.

Run the smoke and regression suites from this checkout. Each creates and removes its own temporary jj workspace:

```sh
SNACKS_PATH=/path/to/snacks.nvim sh tests/run.sh
```
