# diff.nvim — Binding Cheatsheet

Every keymap, user command, and autocommand `diff.nvim` defines. Kept in sync with `lua/diff/bindings/`.

## Table of content

  - [Keymaps](#keymaps)
  - [User Commands](#user-commands)
  - [Autocommands](#autocommands)

---

## Keymaps

| mode | lhs | desc | default scope | configurable via |
| --- | --- | --- | --- | --- |
| n | `<Esc><Esc>` | Exit diff mode | buffer | `exit.key` / `exit.scope` |
| n | `q` / `<Esc>` | Close diff float | buffer (float windows only, `view=float`) | not configurable |
| n | `gh` | Git hunk peek (gitsigns.nvim) | global, only if `gh` is unmapped | `features.gitsigns_peek` |

`exit.key` takes a **list** as well as a single string, so a second key can
coexist with the default instead of replacing it — useful when `<Esc><Esc>`
collides with another plugin:

```lua
exit = { key = { "<Esc><Esc>", "<C-c>" } },
```

In a tree view (the own tree of filetree.nvim), `tree = { key = "<lhs>" }` (a key or a
list of keys) also puts the "Compare" action on that key in the tree buffer. No key is
bound by default.

### Optional shortcuts

**None are bound by default** — diff.nvim imposes no mappings. Set any of
these to an lhs and it registers a normal-mode keymap for that fixed
invocation:

| `keymaps.<name>` | Runs |
| --- | --- |
| `diff` | `:Diff` (pick source and target) |
| `diff_head` | `:Diff target=git:HEAD` |
| `diff_merge` | `:Diff base=git:HEAD target=git:MERGE_HEAD` |
| `diff_buffers` | `:DiffBuffers` |
| `diff_orig` | `:DiffOrig` |
| `diff_history` | `:DiffHistory` |
| `diff_clear` | `:DiffClear` |

```lua
require("diff").setup({
  keymaps = {
    diff_head  = "<leader>dh",
    diff_merge = "<leader>dm",
    diff_orig  = "<leader>do",
  },
})
```

The right-hand side follows your configured command names, so renaming
`commands.diff` renames what the shortcut runs. A shortcut whose command is
switched off via `features` is refused with a warning rather than bound to
something that would error on the first press. These are *fixed*
invocations — for anything else, map `:Diff …` yourself.

`keymaps = false` (or `keymaps = { enable = false }`) switches the shortcuts, the `gh`
hunk peek and the `<Esc><Esc>` exit key off (the float's `q`/`<Esc>` and a `tree.key`
you set stay). The commands, including `:DiffExit`, keep working.

---

## User Commands

| default name | args | desc | feature flag |
| --- | --- | --- | --- |
| `:Diff` | `:[range]Diff [target=…] [source=…] [base=…] [view=…] [output=…]` | Compare a source (left) with a target (right); a range restricts the `current` source to the selection; `base=` opens a three-window three-way diff; two raster-image paths show side by side via images.nvim instead (`diff.image_compare`) | `features.diff` |
| `:DiffClear` | — | Close every scratch buffer and disable diffmode | `features.diff` |
| `:DiffBuffers` | `[view=…] [output=…]` | Diff the current buffer against another open buffer (picker) | `features.diff` |
| `:DiffOrig` | — | Diff current buffer against its on-disk saved version | `features.diff_origin` |
| `:DiffHistory` | `[path] [view=…] [output=…]` | List commits touching a file (picker) and diff one against its parent | `features.diff_history` |
| `:DiffExit` | — | Leave diff mode (`diffoff!`) from anywhere | `features.diff_exit` |
| `:DiffProfile` | `{name}` | Replace `'diffopt'` with a named profile | `features.diffopt_profile` |

Note: the command name column shows the default; every command is renameable via `config.commands`. A new name has to be one Neovim accepts for a user command (a capital letter, then letters and digits); anything else is listed under `:checkhealth diff` and the default name stays.

---

## Autocommands

| event | group | desc |
| --- | --- | --- |
| `VimLeavePre` | `diff_cleanup` | Wipe tracked scratch buffers on exit without touching diffmode |
| `OptionSet diff` | `diff_native_diffthis` | Opt-in (`exit.native_diffthis = true`, `exit.scope = "buffer"`): mirror the buffer-local exit key onto any buffer entering/leaving diffmode, including native `:diffthis`/`:diffoff!` |
