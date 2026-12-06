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
| `:JJReview main` | A single diff from `main` to your working files, including unsaved edits to tracked files. |

Unified diffs underline changed characters on similar lines. Stack review shows `+added −removed` totals in the header and changeset chooser. Each change, including a merge, is compared against its first parent.

Replace `main` with your base bookmark or revision. Reopening the sidebar keeps your place; rerunning the command refreshes the review.

## Keys

The install example enables global shortcuts with `keymaps = true`. Omit that option to keep only the commands and review-local keys.

| Global shortcut | Action |
| --- | --- |
| `<leader>jr` | Hide or show the changed-files tree without losing your place |
| `]j` / `[j` | Next / previous changeset |
| `<leader>jc` | Pick a changeset |
| `<leader>jd` | Switch between unified and side-by-side diffs |
| `<leader>jo` or `Ctrl-Down` | Open the raw reviewed file at the selected line (a snapshot in stack mode) |

| Where | Key | Action |
| --- | --- | --- |
| Tree | `Enter` or `l` | Show a file without leaving the tree, or toggle a folder |
| Tree | `i` or `/` | Search changed files |
| Tree | `h` / `E` | Collapse the current folder or its parent / expand all folders |
| Unified diff | `]c` / `[c` | Next / previous hunk |
| Unified diff | `gd` / `grr` | Find declarations / list usages of the identifier under the cursor |
| Unified diff | `Ctrl-o` | Go back one `gd` or `grr` jump, restoring the changeset and cursor |
| Tree, unified diff, or lookup results | `gf` | Open the editable working file in a new tab, following the selected line when possible |
| Tree or unified diff | `gE` | Same as `gf`, and reveal the file in Snacks Explorer |
| Working-file tab | `gT` | Switch back to the review tab |

If the original path is missing, `gf` and `gE` follow jj renames and look for newly added files with the same name. They open a single close content match or ask you to choose if the move is uncertain.

## Finding declarations and usages

`gd` and `grr` search the reviewed files by name, not by type. No LSP or project index is required. In stack review:

- `gd` tries the current change, then earlier changes on its first-parent history, using the files as they existed at the call site.
- `grr` searches surviving changed files at the stack tip, so you can find callers added later.

Use `j`/`k` to preview matches, then `Enter` to open the reviewed diff or `gf` to open the working file. Test paths such as `BridgeTest.kt` and `src/test/` appear last in green. Within each group, the nearest changesets come first. The changeset shown is the last one that touched the file. If nothing matches, you can search the live workspace instead.

Install a Tree-sitter parser and matching `locals.scm` or `tags.scm` queries for your language. Lua and C have starter queries included. Without a parser or queries, Kotlin and Java support `gd` via text matching, but not `grr`.

## Run tests

```sh
SNACKS_PATH=/path/to/snacks.nvim sh tests/run.sh
```
