# Installation

## Requirements

- Neovim 0.11+
- [lib.nvim](https://github.com/WKDSteve/lib.nvim) — the `:Diff`/`:DiffClear`/`:DiffBuffers`/`:DiffOrig`/`:DiffHistory`/`:DiffExit`/`:DiffProfile` command layer (`lib.nvim.bindings.usercmd.composer`), plus notifications
- Optional: a `git` executable on `PATH` for `git:<rev>` sources/targets
- Optional: a `curl` executable on `PATH` for `http(s)://` sources/targets — see [URL sources](url-sources.md)
- Optional: [pickers.nvim](https://github.com/WKDSteve/pickers.nvim) — a fuzzy target/source picker instead of the `ui.kit` chooser (see [Around it](around-it.md))
- Optional: [ui.nvim](https://github.com/WKDSteve/ui.nvim) — `ui.kit` backs the target/source picker (when pickers.nvim is absent) and the file-path/buffer-number prompts; the rest of the plugin loads without it, but those specific actions need it to work
- Optional: [images.nvim](https://github.com/WKDSteve/images.nvim) — when both `source`/`target` are raster-image files, `:Diff` shows them side by side through it instead of text-diffing raw bytes (`diff.image_compare`, default on; see [Configuration](configuration.md))

`:Lib deps show diff.nvim` reports whether `curl` is there (the one tool
[install.json](install.json) declares; `git` and the optional plugins are
listed by `:checkhealth diff` or above only);
`:Lib deps install diff.nvim` offers to install it, asking first — see
[install.json](install.json) and
[lib.nvim.deps](https://github.com/WKDSteve/lib.nvim/blob/main/lua/lib/nvim/deps/README.md).
A popup shows this once, the first time `setup()` runs after installing; turn
it off with `vim.g.lib_nvim_deps_disable_first_run = true` (every plugin) or
`vim.g.lib_nvim_deps_disabled_plugins = { "diff.nvim" }` (just this one).

## Package managers

Every command and keymap the plugin registers under its *default* config
needs its own trigger in a lazy spec — `cmd` alone only covers the commands,
not `gh` (bound by the default-on `features.gitsigns_peek`). Drop
`"DiffHistory"` from `cmd` if you set `features.diff_history = false`,
`"DiffProfile"` if you set `features.diffopt_profile = false`, and
`keys = { "gh" }` if you set `features.gitsigns_peek = false`.

<details open>
<summary><b>lazy.nvim</b></summary>

```lua
{
  "WKDSteve/diff.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  cmd = { "Diff", "DiffClear", "DiffBuffers", "DiffOrig", "DiffHistory", "DiffExit", "DiffProfile" },
  keys = { "gh" }, -- features.gitsigns_peek's default-on hunk-peek keymap
  opts = {},
}
```

Or via `config`:

```lua
{
  "WKDSteve/diff.nvim",
  cmd = { "Diff", "DiffClear", "DiffBuffers", "DiffOrig", "DiffHistory", "DiffExit", "DiffProfile" },
  keys = { "gh" }, -- features.gitsigns_peek's default-on hunk-peek keymap
  config = function()
    require("diff").setup({})
  end,
}
```
</details>

<details>
<summary><b>packer.nvim</b></summary>

```lua
use {
  "WKDSteve/diff.nvim",
  requires = { "WKDSteve/lib.nvim" },
  cmd = { "Diff", "DiffClear", "DiffBuffers", "DiffOrig", "DiffHistory", "DiffExit", "DiffProfile" },
  keys = { "gh" }, -- features.gitsigns_peek's default-on hunk-peek keymap
  config = function()
    require("diff").setup({})
  end,
}
```
</details>

<details>
<summary><b>vim-plug</b></summary>

```vim
Plug 'WKDSteve/diff.nvim'
```

Then, in an `init.lua` sourced later:

```lua
require("diff").setup({})
```
</details>
