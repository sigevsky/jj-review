# jj-review

Review Jujutsu changesets in Neovim. Press `Enter` on a file in the sidebar to update the diff, then `j` or `k` to browse the next file.

![Stack review of a Kotlin fare calculator in Ghostty: changed files on the left, unified diff on the right.](docs/stack-review.png)

## Install with lazy.nvim

Tested with Neovim 0.12.2 and jj 0.41.0. Put `jj` on your `PATH`.

```lua
return {
  'sigevsky/jj-review',
  lazy = false,
  dependencies = { { 'folke/snacks.nvim', opts = { picker = { enabled = true } } } },
  main = 'jjreview',
  opts = { keymaps = true },
}
```

## Start a review

From a jj workspace, run `nvim '+JJStackReview main'`, or use either command inside Neovim:

| Command | What opens |
| --- | --- |
| `:JJStackReview main` | One changeset at a time from `main..@`, oldest first. |
| `:JJReview main` | A single diff from `main` to your working files, including unsaved edits. |

Replace `main` with your base bookmark or revision. Reopening the sidebar keeps your place; rerunning the command refreshes the review.

## Keys

| Key | Action |
| --- | --- |
| `<leader>jr` | Open or focus the changed-files tree |
| `Enter` / `/` in the tree | Open a file or toggle a folder / search |
| `]j` / `[j` | Next / previous changeset |
| `<leader>jc` | Pick a changeset |
| `]c` / `[c` | Next / previous diff hunk |
| `<leader>jd` | Switch between unified and side-by-side diffs |
| `<leader>jo` or `Ctrl-Down` | Open the raw file at the selected line |

## Run tests

```sh
SNACKS_PATH=/path/to/snacks.nvim sh tests/run.sh
```
