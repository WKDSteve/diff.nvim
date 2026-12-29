---@module 'diff.config.DEFAULTS'
--- Immutable default configuration for diff.nvim.
---
--- Single source of truth for every configurable value. `config/init.lua`
--- deep-merges user options over a copy of this table, so this table is never
--- mutated at runtime.

---@type DiffNvim.Config
local DEFAULTS = {
  features = {
    diff = true,
    diff_origin = true,
    diff_exit = true,
    diff_history = true,
    diffopt_profile = true,
    gitsigns_peek = true,
  },
  diff = {
    default_view = "vsplit",
    default_output = "buffer",
    default_source = "current",
    -- Split direction used by :DiffOrig ("vsplit" for side-by-side, "split"
    -- for stacked). Kept separate from `default_view` because :DiffOrig is
    -- always a native diffmode split, never "inline".
    default_orig_view = "vsplit",
    -- A named profile to apply to 'diffopt' once, at setup() — see
    -- features/diffopt_profile/. Unset by default: this field did not exist
    -- before the cross-feature report's F1 finding moved diff-profile
    -- ownership here, and an unset 'diffopt' is diff.nvim's original,
    -- unsurprising behaviour. Set e.g. "review" to opt in, or call
    -- require("diff.features.diffopt_profile").set(name) / :DiffProfile at
    -- any time regardless of this default.
    diffopt_profile = nil,
    algorithm = "histogram",
    ctxlen = 3,
    -- Word/char-level highlighting of changed spans in view=inline/float
    -- (DiffText extmarks over paired -/+ line runs). Set false to disable.
    word_diff = true,
    -- Border of the view=float window: any border `nvim_open_win` takes, a
    -- style name or a list of pieces. "none" draws no border (and no title).
    -- Unset, the border is rounded until 'winborder' is set, then that one.
    border = nil,
    -- Timeout (ms) for http(s):// sources/targets — see docs/url-sources.md.
    url_timeout_ms = 10000,
    -- Byte cap for http(s):// sources/targets, enforced by curl itself
    -- (`--max-filesize`) so a huge or unexpected response can't be read
    -- entirely into memory before diffing -- same reasoning as
    -- directory_max_files below, applied to network content instead of a
    -- file tree. 10 MiB comfortably covers real source files/JSON schemas.
    url_max_bytes = 10 * 1024 * 1024,
    -- When both source and target are raster-image file paths (png/jpg/jpeg/
    -- gif/webp/bmp — not svg, which is text and diffs fine as-is), show them
    -- side by side via images.nvim instead of text-diffing raw bytes, which
    -- produces meaningless output at best. Set false to restore the old
    -- behavior (or install images.nvim to actually see something with it on).
    image_compare = true,
    -- output=stat can also push its hunks into the quickfix ("qf") or
    -- location ("loc") list, so hunks from several :Diff invocations can be
    -- navigated in one list instead of only ever seeing the latest
    -- notification. "off" (default) keeps output=stat notification-only.
    stat_list = "off",
    -- "add" (default) accumulates entries across invocations — the point of
    -- stat_list existing at all; "replace" resets the list to just the
    -- latest diff's hunks each time, for a single-diff "browse the hunks"
    -- use instead of a running log.
    stat_list_mode = "add",
    -- source=/target= both resolving to real directories compares the two
    -- trees file-by-file instead of a single unified diff — see
    -- core/directory.lua. Caps the file count so pointing this at a huge
    -- tree by mistake errors instead of hanging.
    directory_max_files = 2000,
    -- :DiffHistory walks `git log --follow --max-count=<this>` for the
    -- current file. Caps how many commits are listed the same way
    -- directory_max_files caps a directory diff -- a deep history on a
    -- long-lived file is still bounded, rather than filling the picker (and
    -- the terminal git spawned to produce it) with thousands of entries.
    history_max_entries = 200,
  },
  -- Optional shortcuts for common invocations. All unset by default —
  -- diff.nvim imposes no mappings. Set any of these to an lhs:
  --   diff          → :Diff (pick source and target)
  --   diff_head     → :Diff target=git:HEAD
  --   diff_merge    → :Diff base=git:HEAD target=git:MERGE_HEAD
  --   diff_buffers  → :DiffBuffers
  --   diff_orig     → :DiffOrig
  --   diff_history  → :DiffHistory
  --   diff_clear    → :DiffClear
  -- `keymaps = false` (or `{ enable = false }`) binds no keymap at all: no
  -- shortcut, no `gh` hunk peek, no exit key (`:DiffExit` still works).
  -- A shortcut whose command is switched off via `features` is refused
  -- rather than bound to something that would error when pressed.
  keymaps = { enable = true },

  exit = {
    -- A string, or a list of strings to bind several. <Esc><Esc> is a
    -- reasonable default but collides with other plugins often enough that
    -- being able to add a second key (e.g. { "<Esc><Esc>", "<C-c>" }) beats
    -- having to replace it.
    key = "<Esc><Esc>",
    scope = "buffer",
    -- Also mirror the exit key onto buffers a *native* :diffthis puts into
    -- diffmode (scope="buffer" only), not just diff.nvim's own diffs. Off
    -- by default: it changes buffer-local keymaps outside diff.nvim's own
    -- workflow, which could surprise users invoking :diffthis directly.
    native_diffthis = false,
  },
  commands = {
    diff = "Diff",
    diff_clear = "DiffClear",
    diff_buffers = "DiffBuffers",
    diff_orig = "DiffOrig",
    diff_history = "DiffHistory",
    diff_exit = "DiffExit",
    diff_profile = "DiffProfile",
  },
  select_fn = nil,
  -- Auto-detect pickers.nvim (WKDSteve/pickers.nvim) and use its fuzzy
  -- engine for the target/source picker when select_fn is unset. Set false
  -- to always use the ui.kit chooser instead (which still honors a
  -- real vim.ui.select override), even if pickers.nvim is installed.
  use_pickers_nvim = true,
  -- "Compare" on nodes of a tree view (the own tree of filetree.nvim reads it
  -- from lib.nvim's registry): two marked files or folders against each
  -- other, or the file under the cursor against the file of the editor
  -- window. true: in the tree's menu and action list; { key = "<lhs>" }: on
  -- that key in the tree buffer as well; false: not offered.
  tree = true,
}

return DEFAULTS
