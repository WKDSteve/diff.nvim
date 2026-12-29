# Configuration

Full defaults:

```lua
require("diff").setup({
  features = {
    diff            = true,   -- register :Diff / :DiffClear / :DiffBuffers
    diff_origin     = true,   -- register :DiffOrig
    diff_exit       = true,   -- register :DiffExit + exit keymap
    diff_history    = true,   -- register :DiffHistory
    diffopt_profile = true,   -- register :DiffProfile
    gitsigns_peek   = true,   -- bind `gh` to gitsigns.nvim's hunk preview
  },
  diff = {
    default_view      = "vsplit",    -- "vsplit"|"split"|"tab"|"inline"|"float"
    default_output    = "buffer",    -- "buffer"|"prompt"|"file"|"clipboard"|"stat"
    default_source    = "current",   -- "current"|"clipboard"|"ask"|"git:<rev>"|"http(s)://…"|path|bufnr
    default_orig_view = "vsplit",    -- "vsplit"|"split" — split direction for :DiffOrig
    diffopt_profile   = nil,         -- "minimal"|"context"|"review"|"strict"|nil — apply once at setup()
    algorithm         = "histogram", -- vim.diff algorithm
    ctxlen            = 3,           -- context lines per hunk
    word_diff         = true,        -- word/char-level DiffText highlighting in view=inline/float
    border            = nil,         -- border of the view=float window; unset: rounded, until 'winborder' is set
    url_timeout_ms    = 10000,       -- fetch timeout for http(s):// sources/targets
    url_max_bytes     = 10485760,    -- byte cap for http(s):// sources/targets (curl --max-filesize)
    image_compare     = true,        -- show two raster-image paths side by side via images.nvim
    stat_list         = "off",       -- "off"|"qf"|"loc" — also push output=stat's hunks to a list
    stat_list_mode    = "add",       -- "add"|"replace" — accumulate across :Diff calls, or reset each time
    directory_max_files = 2000,      -- cap on files walked per side of a directory diff
    history_max_entries = 200,       -- cap on commits :DiffHistory walks (git log --max-count)
  },
  exit = {
    key             = "<Esc><Esc>", -- exit mapping; a list binds several, e.g. { "<Esc><Esc>", "<C-c>" }
    scope           = "buffer",     -- "buffer"|"global"|false
    native_diffthis = false,        -- also mirror the key onto native :diffthis buffers
  },
  keymaps = {                       -- optional shortcuts, none bound by default; `keymaps = false` binds nothing at all (also no `gh`, no exit key)
    enable = true,                  -- false: the same as `keymaps = false`; `:DiffExit` and the commands stay
    -- diff         = "<leader>dd", -- :Diff (pick source and target)
    -- diff_head    = "<leader>dh", -- :Diff target=git:HEAD
    -- diff_merge   = "<leader>dm", -- :Diff base=git:HEAD target=git:MERGE_HEAD
    -- diff_buffers = "<leader>db", -- :DiffBuffers
    -- diff_orig    = "<leader>do", -- :DiffOrig
    -- diff_history = "<leader>dH", -- :DiffHistory
    -- diff_clear   = "<leader>dc", -- :DiffClear
  },
  commands = {
    diff         = "Diff",
    diff_clear   = "DiffClear",
    diff_buffers = "DiffBuffers",
    diff_orig    = "DiffOrig",
    diff_history = "DiffHistory",
    diff_exit    = "DiffExit",
    diff_profile = "DiffProfile",
  },
  select_fn        = nil,          -- optional vim.ui.select replacement (DI)
  use_pickers_nvim = true,         -- auto-detect pickers.nvim as the picker engine
  -- "Compare" on nodes of a tree view (filetree.nvim's own tree): two marked
  -- files or folders, or the file under the cursor against the editor's. true:
  -- in the tree's menu and action list; { key = "<leader>dc" } (a key or a
  -- list of keys): on that key in the tree buffer as well; false: not offered.
  -- See api.md, "In a tree view".
  tree = true,
})
```

## Validation

`setup()` validates `opts` before merging it over the defaults above. An
unknown key (`features.diff_orgin` instead of `diff_origin`) or a value that
doesn't fit its option (a misspelled `diff.algorithm`, a negative `ctxlen`, a
number for `keymaps`, which takes a table or a boolean, or a `commands` name
Neovim would refuse for a user command: it must be a capital letter followed by
letters and digits, so `"my_diff"` is dropped and `"MyDiff"` is not)
is dropped rather than silently reaching the merge — the built-in default
applies to that field instead, the rest of `opts` still merges normally, and
every dropped entry is listed under `:checkhealth diff`
(`require("diff.config").issues()`). `setup()` itself never aborts or errors
over a validation issue.

`diff.default_orig_view` is split off from `default_view` because `:DiffOrig`
always opens a native diffmode split — it never supports `"inline"`.

`diff.word_diff` highlights the exact changed byte span within each paired
removed/added line in `view=inline`/`view=float`, using the same `DiffText`
group Neovim's native diffmode uses for intra-line changes. Only applies to
runs where the removed and added line counts match (an unambiguous 1:1
pairing); set to `false` to disable.

`diff.border` (unset by default) is the border of the `view=float` window:
a style name (`"none"`, `"single"`, `"double"`, `"rounded"`, `"solid"`,
`"shadow"`, and `"bold"` where Neovim knows it) or a list of 1, 2, 4 or 8
border pieces, see `:help nvim_open_win()`. `"none"` also drops the title.
Unset, the border is rounded until `'winborder'` is set, see
[Window borders](#window-borders).

`diff.url_timeout_ms` bounds how long an `http(s)://` source/target is given
to fetch before it's cancelled and reported as an error. `diff.url_max_bytes`
(default 10 MiB) bounds how large the fetched response may be, enforced by
`curl --max-filesize` so an unexpectedly huge response is aborted rather than
read entirely into memory. See [URL sources](url-sources.md) for the full
picture (requirements, how the async fetch works, and usage examples).

`diff.image_compare` (default `true`): when both `source` and `target` are
readable raster-image file paths (`.png`/`.jpg`/`.jpeg`/`.gif`/`.webp`/
`.bmp` — not `.svg`, which is text and diffs fine as text), `:Diff` shows
them side by side via [images.nvim](https://github.com/WKDSteve/images.nvim)
(`images.gallery`) instead of text-diffing raw bytes, which produces
meaningless output. Without images.nvim installed, a clear warning is shown
instead of silently falling through to that meaningless text diff. Set to
`false` to restore the old behavior unconditionally.

`diff.stat_list` (default `"off"`): `output=stat` can push each hunk into
the quickfix (`"qf"`) or location (`"loc"`) list, which is then opened,
instead of only ever reporting the latest diff as a notification. `diff.stat_list_mode`
(default `"add"`) accumulates entries across separate `:Diff` invocations,
so hunks from several diffs end up navigable in one list; `"replace"` resets
the list to just the latest diff each time. Entries carry a real
`filename`/`bufnr` when the diffed side resolved to one (a file path or an
open buffer) and are text-only otherwise (`clipboard`, `git:<rev>`, a URL —
still listed, just not jump-able). A directory diff's own `output=stat`
(see [Commands](commands.md)) feeds the same list with one entry per changed
file, each carrying that file's real path.

`diff.directory_max_files` (default `2000`): when `source=`/`target=` both
resolve to real directories, `:Diff` walks both trees recursively to build
the per-file summary (see [Commands](commands.md)) — this caps how many
files it will walk per side before erroring instead of silently continuing
on an unexpectedly huge tree. Hidden path segments (`.git`, `.hg`, …) are
always excluded from the walk and don't count against the cap.

`diff.history_max_entries` (default `200`): `:DiffHistory` (see
[Commands](commands.md)) caps `git log --follow`'s own `--max-count` at this
many commits — a file with more history than that only lists the most
recent entries, the same reasoning as `directory_max_files` applied to a
commit walk instead of a file tree.

## Diffopt profiles

`'diffopt'` is a *global* Neovim option, and it is the one that actually
governs every native-diffmode view this plugin opens (`view=vsplit`/`split`/
`tab` all put their windows in real `'diff'` mode) — as well as `:diffthis`,
Fugitive and Diffview, anything that uses native diffmode at all.
`features.diffopt_profile` (default `true`) registers `:DiffProfile {name}`,
which replaces `'diffopt'` wholesale with one of four named bundles rather
than accumulating `diffopt+=`/`diffopt-=` calls, so switching is
deterministic:

- `minimal` — histogram algorithm, whitespace ignored, Neovim's default
  context, for everyday review.
- `context` — reduced context, `patience` algorithm, focused reviews.
- `review` — moderate context, the default a host might reach for.
- `strict` — full detail, `myers` algorithm, nothing ignored.

`diff.diffopt_profile` (default `nil`) applies one of these once, at
`setup()`, and only while `features.diffopt_profile` is on — leave it unset
to keep diff.nvim's original behaviour of never
touching `'diffopt'` at all. The Lua API is
`require("diff.features.diffopt_profile")`: `names()`, `get(name)`,
`set(name)`, `current()` (which profile `'diffopt'` currently matches, or
`nil`), and `cycle()` (advance to the next one).

## Gitsigns hunk peek

`features.gitsigns_peek` (default `true`) binds `gh` in normal mode to
[gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim)'s hunk preview
(`preview_hunk_inline` if available, `preview_hunk` otherwise) — the same
gitsigns surface this plugin's other diff-related bindings live under.
`gitsigns` itself is required lazily, on the first `gh` press, not at setup;
without it installed the keymap still exists and notifies instead of
erroring. Setup-time only, like `diff_origin`/`diff_exit` — there is no
runtime toggle command.

If `gh` is already mapped in normal mode — your own config, or another
plugin — `setup()` leaves it alone and warns instead of overwriting it;
set `features.gitsigns_peek = false` to silence the warning.

## Picker resolution

The target/source picker (shown when `target=` is omitted, or a side is set to
`ask`) resolves in this order:

1. `select_fn`, if set — an explicit override always wins.
2. [pickers.nvim](https://github.com/WKDSteve/pickers.nvim), if set up
   (it registers itself with `lib.nvim.pick`)
   and `use_pickers_nvim` isn't `false` — its fuzzy engine (telescope.nvim,
   fzf-lua, or snacks.nvim, whichever pickers.nvim already resolved) is used
   automatically. No configuration needed on diff.nvim's side.
3. `ui.kit` of ui.nvim. The source/target/base pickers of `:Diff` are a choice
   dialog (`ui.kit.confirm`), which does not consult a `vim.ui.select`
   override. The lists of `:DiffBuffers` and `:DiffHistory` (`ui.kit.select`)
   do defer to a real override (telescope-ui-select, dressing.nvim, …) when
   one is installed.

Detection is soft: if pickers.nvim isn't installed, or has no picker engine
available, diff.nvim silently falls back to the kit choosers. Without ui.nvim it
asks with `vim.ui.select` and `vim.ui.input`, the file path and buffer number
prompts included.
Step 2 goes through `lib.nvim.pick`, which reports a cancel (e.g. `<Esc>`) like
`vim.ui.select`, so the usual "Diff cancelled" message shows.

## Exit scope

The original global `<Esc><Esc>` mapping noticeably delayed a plain `<Esc>`
because Neovim had to wait for a possible second key everywhere. diff.nvim
fixes this:

- `scope = "buffer"` (default) — the exit key is bound **buffer-locally**,
  only on the scratch buffers `diff.nvim` creates (not on your own buffer on
  the left side). No global delay.
- `scope = "global"` — legacy behaviour (global normal-mode mapping).
- `scope = false` — no keymap at all; `:DiffExit` only.

`:DiffExit` always works, regardless of scope. All keymaps carry a `desc`, so
[which-key.nvim](https://github.com/folke/which-key.nvim) (if installed) shows
them out of the box — no extra wiring needed.

### Native `:diffthis`

By default the buffer-local exit key is only attached to the scratch buffers
`diff.nvim` creates — a plain `:diffthis` on some other buffer (outside
diff.nvim's workflow) won't have it. Set `exit.native_diffthis = true`
(requires `scope = "buffer"`) to mirror the key onto *any* buffer that enters
or leaves diffmode, native `:diffthis`/`:diffoff!` included, via an `OptionSet`
watcher on the window-local `'diff'` option.
A buffer that already has a mapping of its own on the key keeps it.

This is **off by default**: it changes buffer-local keymaps outside
diff.nvim's own workflow, which could surprise a config that already binds
its own key on native `:diffthis` buffers (e.g. a merge-conflict tool), or
that uses `:diffthis` for something unrelated to diff.nvim entirely.

## Window borders

The float of `view=float` has a rounded border. It is a default: set `'winborder'` (Neovim 0.11) and the float gets
that one.
`diff.border` names a border for this window and wins over `'winborder'`.
