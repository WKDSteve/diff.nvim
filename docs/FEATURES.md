# Features

Everything `diff.nvim` does, in one file — a small, single-purpose plugin
(one core command plus a few companion commands), so a theme split
would only add navigation for its own sake. See
[`docs/FEATURES_FORMAT.md`](https://github.com/WKDSteve/docmap.nvim/blob/main/docs/FEATURES_FORMAT.md)
(in `docmap.nvim`) for the format this file follows.

Neovim's own `:diffthis` compares two windows. Everything else you actually
want to compare — what is on the clipboard, what is in the last commit, what
a URL serves, what is in the directory next door — first has to be turned
into a window, by hand, every time. `diff.nvim` removes that step: `target=`,
`source=` and `base=` each accept any of the following, in any combination.

| Source | Written as |
| --- | --- |
| The current buffer | the default `source=` |
| A file | `target=src/old.lua` |
| A buffer number | `target=42` |
| The system clipboard | `target=clipboard` |
| A git revision | `target=git:HEAD`, `target=git:MERGE_HEAD` |
| A URL | `target=https://example.com/f.lua` — fetched asynchronously |
| A directory tree | `source=./old_src target=./new_src` — a per-file summary |

## `:Diff` — flexible source/target comparison

Compares a **source** (left, default: the current buffer) against a
**target** (right) using `vim.diff` (libvim) — no shell commands, no
external diff binary. Both sides accept the same specifier grammar:
`clipboard`, `ask` (force the interactive picker), `git:{rev}` (the current
file at a git revision), `http(s)://{url}` (async fetch), a file path,
or an already-open buffer number. Omitting `target=`
shows an interactive picker. A visual-selection range restricts `source=
current` to just the selected lines; the target side is always taken in
full.

- **Module:** `lua/diff/core/resolve.lua` (`M.parse_args`,
  `M.resolve_lines`), `lua/diff/core/init.lua`
- **Usercmds:** `:[range]Diff [target=…] [source=…] [base=…] [view=…]
  [output=…]` ([BINDINGS.md](BINDINGS.md#user-commands))
- **Config:** `opts.features.diff` (default `true`), `opts.diff.*` for
  defaults (`default_view`, `default_output`, `default_source`,
  `algorithm`, `ctxlen`)

## Output delivery (`output=`)

Five ways to receive the computed diff: `buffer` (interactive split/tab,
the default, native diffmode), `prompt` (unified diff echoed to the
message area), `file` (unified diff written to a temp file), `clipboard`
(unified diff copied to `+`), or `stat` (just `+N -M, K hunks` as a
notification, no window opened unless `opts.diff.stat_list` is set).

`output=stat` can also push each hunk into the quickfix or location list
(`opts.diff.stat_list`, `"off"` by default) instead of only ever showing the
latest notification, so hunks from several `:Diff` invocations accumulate in
one navigable list (`opts.diff.stat_list_mode`, `"add"` by default —
`"replace"` resets the list each time). Entries carry a real
`filename`/`bufnr` when the diffed side resolved to one; otherwise they're
text-only.

- **Module:** `lua/diff/core/render.lua` (`M.compute_hunks`, `M.push_stat_list`)
- **Config:** `opts.diff.default_output` (default `"buffer"`),
  `opts.diff.stat_list` (default `"off"`), `opts.diff.stat_list_mode`
  (default `"add"`)

## View layout (`view=`, `output=buffer` only)

`vsplit` (side-by-side, default), `split` (stacked horizontal), `tab`
(side-by-side in a new tab) all use native diffmode. `inline` renders the
unified diff into a single scratch buffer (`ft=diff`); `float` is the same
in a floating window (`q`/`<Esc>` to close). `vsplit`/`split`/`tab` follow
Neovim's own `'splitright'`/`'splitbelow'` for left-right/top-bottom order.

In the native-diffmode views the left-hand pane is the origin window's own
live (editable) buffer only for `source=current` without a range — the case
where that really is the source, and where `:diffget`/`:diffput` writing
into the file you will save is the point. Every other `source=` and every
range get a read-only scratch buffer and a window of their own, leaving the
origin window's buffer untouched and out of the diff.

- **Module:** `lua/diff/core/render.lua`
- **Config:** `opts.diff.default_view` (default `"vsplit"`), `opts.diff.border`
  (the border of `view=float`; unset: rounded, until `'winborder'` is set)

## Word-level diff highlighting

In `view=inline`/`view=float`, changed spans within a paired removed/added
line get intra-line `DiffText` highlighting — the same highlight group
native diffmode uses — instead of only whole-line coloring. Only applies
where the removed and added line counts match within a hunk (an
unambiguous 1:1 pairing); mismatched counts fall back to whole-line only.
Computed at UTF-8 codepoint granularity, so a highlighted span always
starts and ends on a codepoint boundary — a multi-byte character on a
non-ASCII line is highlighted as one unit, never split across a
highlighted/unhighlighted boundary. Falls back to byte granularity only
when a line fails UTF-8 positioning (malformed byte sequences).

- **Module:** `lua/diff/core/render.lua` (`word_diff_ranges`)
- **Config:** `opts.diff.word_diff` (default `true`)

## `git:{rev}` sources

Resolves the **current file** (not an arbitrary path) at a git revision —
`git:HEAD`, `git:HEAD~1`, a SHA, or a branch name — via `git show
<rev>:<relpath>` run off the main loop (async), no shell string involved.
Requires Neovim 0.10+ (`vim.system`), `git` on `PATH`, and a file-backed
buffer inside a git repository.

`target=git:{rev1}..{rev2}` diffs the file directly between two revisions
instead of one revision against the working buffer: sugar for
`source=git:{rev1} target=git:{rev2}`, overriding any `source=` given
alongside it. Only recognized in `target=`.

- **Module:** `lua/diff/core/git.lua`, `lua/diff/core/resolve.lua`
  (`M.split_git_range`)
- **Config:** none — checked by `:checkhealth diff`

## `:DiffHistory` — file history (2026-09-19)

Lists the commits that touched a file (`git log --follow --name-status`,
newest first) in a picker, and diffs whichever one is picked against its
parent. `git:{rev}` above answers "show me this file at one specific
revision"; `:DiffHistory` answers "show me the file's whole revision list,
and let me pick one" — the two together are diffview.nvim's side-by-side
diff and file-history views, without diffview.nvim.

`--follow` means a rename is tracked backward through it, not just the
commit that touched the file's *current* name. Diffing across a rename
needs the file's two different names — the one it had at the picked commit
and the one it had at the parent — which `--name-status` (rather than
`--name-only`) hands back per commit: a rename/copy status line
(`R100 old<TAB>new`) names both, everything else names one path used on
both sides. Each side is then resolved via `git:{rev}:{path}` — the
explicit-path form of `git:{rev}` above, which asks for a given path
regardless of what the current buffer holds. The diff itself opens through
the exact same `view=`/`output=` handling as `:Diff` — no separate
rendering path.

A merge commit's `--name-status` line is normally omitted by `git log`
itself; that entry falls back to the path that matched the file in the
first place, since there is nothing else to read one from. The very first
commit of a file's history has no parent to diff against and reports an
error rather than diffing it against an empty tree.

- **Module:** `lua/diff/core/history.lua`, `lua/diff/core/git.lua`
  (`git:{rev}:{path}`)
- **Config:** `opts.diff.history_max_entries` (default `200`) — caps commits
  walked (`git log --max-count`); `opts.features.diff_history` (default
  `true`) — registers the command

## Directory diff (`source=`/`target=` both directories)

When both sides resolve to real, existing directories, `:Diff` compares the
two trees file-by-file and produces a per-file summary (`M`/`A`/`D` +
`+added -removed` + path) instead of a single, meaningless unified diff over
two trees' concatenated bytes. Hidden path segments (`.git`, `.hg`, …) are
always excluded. `view=` is ignored, except `view=tab` (the summary opens in a
tab page of its own instead of a split of the current window); `output=` gets
its own handling:
`buffer` (default, one scratch buffer with the summary), `prompt`, `file`,
`clipboard` (the same summary delivered differently), or `stat` (just the
rolled-up file-count + `+N -M` total — and, with `opts.diff.stat_list` set,
one real jump-able quickfix/location-list entry per changed file).

- **Module:** `lua/diff/core/directory.lua`
- **Config:** `opts.diff.directory_max_files` (default `2000`) — caps files
  walked per side

## `http(s)://` URL sources

Fetches a URL's content via `curl` through `vim.system` (direct argv exec,
never a shell string) and diffs it like any other source/target. Runs
asynchronously — the editor stays responsive while the fetch is in
flight — bounded by a libuv timer independent of `curl`'s own timeout.
Non-2xx responses (read from the status line) are reported as errors rather
than diffed as error-page content.

- **Module:** `lua/diff/core/url.lua`
- **Config:** `opts.diff.url_timeout_ms` (default `10000`) and
  `opts.diff.url_max_bytes` (default 10 MiB, enforced via `curl
  --max-filesize`) — checked by `:checkhealth diff` (requires Neovim 0.10+
  and `curl` on `PATH`)

## Image comparison via images.nvim

When both `source=` and `target=` are readable raster-image paths
(`.png`/`.jpg`/`.jpeg`/`.gif`/`.webp`/`.bmp` — `.svg` is excluded, it's
text and diffs fine as text), `:Diff` shows them side by side via
[images.nvim](https://github.com/WKDSteve/images.nvim) instead of
text-diffing raw bytes. Every `view=`/`output=` value is ignored in this
case, since none of them mean anything for a pair of binary images.
Without images.nvim installed, a clear warning is shown instead of
silently falling through to a meaningless text diff. No relative scaling
between the two images, unlike images.nvim's own `:Image compare` (which
needs `ui.kit.compare`'s directory-scan-and-pick flow to get both
images known at once) — `:Diff` already has both exact paths from its own
arguments, so `images.gallery({a, b}, 2)` is the right primitive, no new
API needed in either dependency.

- **Module:** `lua/diff/features/image_compare.lua` (`M.maybe_compare`),
  `lua/diff/core/init.lua` (call site)
- **Config:** `opts.diff.image_compare` (default `true`)

## Three-way diff (`base=`)

Adds a third side to `:Diff`, opening a native three-window diffmode
instead of two — the merge-conflict layout: **local** (the current buffer,
always live and editable, so `:diffget`/`:diffput` write straight into the
file you'll save), **base** (the common ancestor, read-only scratch), and
**target** (the incoming/remote version, read-only scratch). `base=`
accepts the same specifier grammar as `target=`/`source=`. Neovim's native
diffmode does the actual 3-window diffing — nothing custom computed.
Requires `output=buffer` (the default), `view=vsplit`/`split`/`tab`, and
`source=current` (the default); `inline`/`float`/non-`buffer` output are
single-diff concepts with no three-way equivalent, and local is always the
origin window's live buffer, so there is nowhere to put an explicit
`source=`. All three are rejected up front with an error.

- **Tab:** true
- **Module:** `lua/diff/core/init.lua`, `lua/diff/core/render.lua`
- **Usercmds:** `:Diff target=… base=…` ([Commands](commands.md),
  [Three-way diff](three-way-diff.md))
- **Config:** none beyond the shared `opts.diff.*` view/output validation

### Classic merge-conflict resolution

```vim
:Diff target=git:MERGE_HEAD base=git:HEAD
```

Your working copy on the left, the common ancestor in the middle, the
incoming branch on the right — resolve with `:diffget`/`:diffput` between
the panes, exactly like native `:Gdiffsplit!` or a git mergetool.

### Mixing specifier types

`base=` and `target=` don't have to be the same kind of specifier — a
`git:` ancestor against an `http(s)://` reference implementation, or two
plain file paths, both work, since all three sides go through the same
resolution grammar as `target=`/`source=` on a two-way `:Diff`.

## `:DiffBuffers` — diff against another open buffer

A convenience wrapper over `:Diff target={number}`: the source is always
the current buffer, the target is chosen from a picker listing every
other listed, loaded buffer. Only `view=`/`output=` apply.

- **Module:** `lua/diff/init.lua` (`M.diff_buffers`)
- **Usercmds:** `:DiffBuffers [view=…] [output=…]`
  ([BINDINGS.md](BINDINGS.md#user-commands))
- **Config:** `opts.features.diff` (default `true`, shares the flag with
  `:Diff`/`:DiffClear`)

## `:DiffOrig` — diff against the on-disk saved version

"What changed since the last save" — diffs the current buffer against a
read-only snapshot taken from disk. Always opens a native diffmode split
(`vsplit`/`split`, never `inline`/`float` — a separate default from
`:Diff`'s own `default_view`, since `:DiffOrig` never supports inline).
The snapshot buffer is tracked and cleaned up by `:DiffClear`.

- **Module:** `lua/diff/init.lua` (`M.diff_origin`)
- **Usercmds:** `:DiffOrig` ([BINDINGS.md](BINDINGS.md#user-commands))
- **Config:** `opts.features.diff_origin` (default `true`),
  `opts.diff.default_orig_view` (default `"vsplit"`)

## `:DiffClear` — close every diff.nvim window

Closes every scratch buffer `diff.nvim` created and disables diffmode in
every window, without closing windows or buffers it didn't open.

- **Module:** `lua/diff/init.lua` (`M.clear`)
- **Usercmds:** `:DiffClear` ([BINDINGS.md](BINDINGS.md#user-commands))
- **Config:** `opts.features.diff` (default `true`)

## `:DiffExit` + buffer-local exit key

Leaves diff mode (`diffoff!`) from anywhere. The default exit keymap
(`<Esc><Esc>`) is bound **buffer-locally** by default (`exit.scope =
"buffer"`) — only on the scratch buffers `diff.nvim` creates — so a
plain `<Esc>` elsewhere in the editor isn't delayed waiting for a possible
second key, unlike the legacy global-mapping behavior (`exit.scope =
"global"`). `exit.scope = false` disables the keymap entirely; `:DiffExit`
always works regardless of scope.

- **Module:** `lua/diff/features/exit.lua`
- **Keymaps:** `<Esc><Esc>` (`exit.key`/`exit.scope`,
  [BINDINGS.md](BINDINGS.md#keymaps))
- **Usercmds:** `:DiffExit` ([BINDINGS.md](BINDINGS.md#user-commands))
- **Config:** `opts.features.diff_exit` (default `true`), `opts.exit.key`
  (default `<Esc><Esc>`; a list binds several, so `<C-c>` can be added
  alongside rather than replacing the default), `opts.exit.scope` (default
  `"buffer"`)

## Optional keymap shortcuts

Fixed-invocation shortcuts for the invocations long enough to be worth a key:
bare `:Diff`, `:Diff target=git:HEAD` and the merge-conflict form
(`base=git:HEAD target=git:MERGE_HEAD`), plus four companion commands
(`:DiffBuffers`, `:DiffOrig`, `:DiffHistory`, `:DiffClear`).

**Nothing is bound by default.** diff.nvim deliberately imposes no leader
mappings, and that has not changed — the shortcuts exist so you don't have to
write the `vim.keymap.set` yourself *if you want one*, not because the plugin
thinks you should.

The right-hand side is built from the configured command names, and a
shortcut whose command is switched off via `features` is refused with a
warning rather than bound to something that errors on first press.

- **Module:** `lua/diff/bindings/keymaps.lua` (`register_shortcuts`,
  `SHORTCUTS`)
- **Keymaps:** `keymaps.{diff,diff_head,diff_merge,diff_buffers,diff_orig,diff_history,diff_clear}`
  ([BINDINGS.md](BINDINGS.md#optional-shortcuts))
- **Config:** `opts.keymaps` (default `{ enable = true }`, no shortcut set)
- **Tests:** `TESTS/keymaps_spec.lua`

Added 2026-08-24, closing the flag/option audit's entries about missing
keymaps for the HEAD/merge-conflict invocations and for
`:DiffBuffers`/`:DiffOrig`/`:DiffClear`, and about there being no way to add
a second exit key.

## Native `:diffthis` exit-key mirroring

`exit.native_diffthis = true` (requires `scope = "buffer"`) mirrors the
buffer-local exit key onto *any* buffer entering or leaving diffmode,
including a plain native `:diffthis`/`:diffoff!` outside diff.nvim's own
workflow, via an `OptionSet` watcher on the window-local `'diff'` option.
Off by default — it changes buffer-local keymaps outside diff.nvim's own
workflow, which could surprise a config that already binds its own key on
native `:diffthis` buffers. A buffer that already maps the exit key itself
keeps its own mapping, also when diff mode is left.

- **Module:** `lua/diff/features/native_diffthis.lua` (`OptionSet diff` /
  `diff_native_diffthis`)
- **Autocmds:** `OptionSet diff` ([BINDINGS.md](BINDINGS.md#autocommands))
- **Config:** `opts.exit.native_diffthis` (default `false`)

## Picker resolution (pickers.nvim auto-detect)

The target/source/base picker (shown when `target=` is omitted or a side is
set to `ask`) resolves in order: an explicit `select_fn` override, then
[pickers.nvim](https://github.com/WKDSteve/pickers.nvim) if set up
and `use_pickers_nvim` isn't `false` (its fuzzy engine — telescope.nvim,
fzf-lua, or snacks.nvim, whichever pickers.nvim resolved — used
automatically, no config needed), then `ui.kit` of ui.nvim (a choice dialog
for `:Diff`; a list that defers to a real `vim.ui.select` override for
`:DiffBuffers`/`:DiffHistory`). The pickers.nvim step goes through
`lib.nvim.pick`: whichever provider is registered there answers, and a
cancel is reported like `vim.ui.select` does, so "Diff cancelled" shows on
every engine. Detection is soft: nothing errors if pickers.nvim isn't
installed or has no engine available.

- **Module:** `lua/diff/core/pickers_bridge.lua`
- **Config:** `opts.select_fn` (default `nil`), `opts.use_pickers_nvim`
  (default `true`)

## "Compare" in a tree view (filetree.nvim)

The own tree of [filetree.nvim](https://github.com/WKDSteve/filetree.nvim)
offers "Compare" on its nodes: two marked files against each other (in
`diff.default_view`), two marked folders (the directory diff), or the file
under the cursor against the file of the editor window, whose live buffer
stays the left-hand side. Anything else says what is missing. diff.nvim only
announces the action (`"diff.compare"`) at lib.nvim's registry; without a tree
that reads it nothing changes. Details: [Lua API](api.md#in-a-tree-view).

- **Module:** `lua/diff/integrations/tree.lua`
- **Config:** `opts.tree` (default `true`; `{ key = "<lhs>" }` also binds a
  key in the tree buffer, `false` does not offer it)

## Renameable commands

Every user command diff.nvim registers can be renamed via
`opts.commands.*` — the command names shown throughout the docs are
defaults, not fixed identifiers.

- **Module:** `lua/diff/bindings/usrcmds.lua`
- **Config:** `opts.commands.diff`, `opts.commands.diff_clear`,
  `opts.commands.diff_buffers`, `opts.commands.diff_orig`,
  `opts.commands.diff_history`, `opts.commands.diff_exit`,
  `opts.commands.diff_profile`

## Statusline component

`require("diff").status()` returns a short indicator string while a
diff.nvim diff is active (default `diff:N`, `N` = active scratch buffer
count), or `""` when none is — drop straight into a native statusline
string or a lualine component.

- **Module:** `lua/diff/init.lua` (`M.status`)
- **Config:** `opts.prefix` (passed to `status()` directly, not part of
  `setup()`'s config; overrides the `diff:` prefix)

## `:checkhealth diff`

Reports Neovim version, `git`/`curl` availability (needed for `git:` and
`http(s)://` specifiers respectively), and `lib.nvim`/pickers.nvim/
images.nvim detection — the "is this set up right" check to run once per
machine, not per edit.

- **Module:** `lua/diff/health.lua`
- **Docs:** [testing.md](testing.md)

## `:DiffProfile {name}` — diffopt profiles (2026-09-18)

Moved from my.nvim's `my.set_diff_profile` (ui.nvim/my.nvim cross-feature
report, finding F1). `'diffopt'` is a *global* option that only takes effect
once a window enters diffmode — and diff.nvim is the plugin putting windows
into diffmode (`view=vsplit`/`split`/`tab` all call `diffmode.set()`), not
my.nvim, which had no stake in which diff algorithm ran inside a window it
only painted. Four named profiles (`minimal`/`context`/`review`/`strict`)
each replace `'diffopt'` wholesale — never `diffopt+=`/`diffopt-=` — so
switching is deterministic. `diff.diffopt_profile` optionally applies one at
`setup()`; unset (the default) preserves diff.nvim's original behaviour of
never touching `'diffopt'`.

my.nvim's `<leader>od` cycle keymap and `:My diff {profile}` now delegate
here (soft-required) rather than owning a second copy of the same table.

- **Module:** `lua/diff/features/diffopt_profile/` (`profiles.lua`,
  `init.lua`: `names()`, `get()`, `set()`, `current()`, `cycle()`)
- **Command:** `:DiffProfile {name}`, gated by `features.diffopt_profile`
- **Config:** `opts.diff.diffopt_profile`, `opts.commands.diff_profile`
- **Tests:** `TESTS/diffopt_profile_spec.lua`

## `gh` — gitsigns hunk peek (2026-09-18)

Moved from my.nvim's `hl_config.features.diff_peek` (cross-feature report,
finding F2) — "a git operation wearing a highlight-feature's clothes" there,
sitting in my.nvim's highlight-toggle system next to cursorline and
mode-tinting despite having no highlight content of its own. Binds `gh` in
normal mode to [gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim)'s
`preview_hunk_inline`/`preview_hunk`, required lazily on first press.
Setup-time only, like `diff_origin`/`diff_exit` — no runtime toggle command.

- **Module:** `lua/diff/features/gitsigns_peek.lua`
- **Config:** `opts.features.gitsigns_peek` (default `true`)
- **Tests:** `TESTS/gitsigns_peek_spec.lua`
