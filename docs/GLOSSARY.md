# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in diff.nvim and where to read
more. How to use the commands is in [commands.md](commands.md).

- [Terms of this plugin](#terms-of-this-plugin)
- [Concepts and architecture](#concepts-and-architecture)
- [Neovim](#neovim)
- [Tools and libraries](#tools-and-libraries)

## Terms of this plugin

| Term | Meaning here | More |
| --- | --- | --- |
| **Source** | The left side of a diff; `source=`, default `current` (the buffer `:Diff` was called in). | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Target** | The right side, the "other" material; `target=`. Left out, a picker asks. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Base** | A third side, the common ancestor; `base=` turns the diff into a three-way diff. | [three-way-diff.md](three-way-diff.md) |
| **Specifier** | What may stand after `source=`, `target=` or `base=`: a file path, a buffer number, `clipboard`, `ask`, `git:{rev}` or a URL. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **`git:{rev}`** | The current file as it is at that git revision; `git:{rev}:{path}` names another path, and `target=git:{a}..{b}` compares two revisions. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **`ask`** | A specifier that opens the picker. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **View** | The window layout of `output=buffer`: `vsplit`, `split`, `tab`, `inline` or `float`. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Inline view** | The unified diff in one scratch buffer (`view=inline`, or `float` in a floating window), with changed spans highlighted inside a line. | [FEATURES.md](FEATURES.md#word-level-diff-highlighting) |
| **Output** | Where the result goes: `buffer` (default), `prompt` (message area), `file` (temp file), `clipboard` or `stat`. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Stat** | `output=stat`: only the `+N -M, K hunks` summary; it can also fill the quickfix or location list (`diff.stat_list`). | [configuration.md](configuration.md) |
| **Three-way diff** | Three windows: *local* (your live buffer), *base* and *target* (both read-only). | [three-way-diff.md](three-way-diff.md#how-it-works) |
| **Origin window** | The window you started the diff from. For the current buffer without a range it stays live and editable as the left side. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Directory diff** | Both sides are directories: a per-file summary (`M` changed, `A` added, `D` deleted) instead of one diff. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Image compare** | Two raster-image files are shown side by side through images.nvim instead of being compared as bytes. | [FEATURES.md](FEATURES.md#image-comparison-via-imagesnvim) |
| **Diff history** | `:DiffHistory` lists the commits that touched a file and diffs the picked one against its parent. | [commands.md](commands.md#diffhistory-path-view-output) |
| **DiffOrig** | `:DiffOrig` compares the buffer with the file as last saved. | [commands.md](commands.md#difforig) |
| **Clear / exit** | `:DiffClear` closes the scratch buffers and switches diff mode off; `:DiffExit` (and `<Esc><Esc>` in the plugin's diff buffers) only leaves diff mode. | [commands.md](commands.md#diffclear) |
| **Exit scope** | `exit.scope`: where the exit key is bound (`buffer`, `global` or `false`). | [configuration.md](configuration.md#exit-scope) |
| **Diffopt profile** | A named complete value for `'diffopt'` (`minimal`, `context`, `review`, `strict`), set with `:DiffProfile`. | [configuration.md](configuration.md#diffopt-profiles) |
| **Hunk peek** | `gh` shows the git change under the cursor through gitsigns.nvim. | [configuration.md](configuration.md#gitsigns-hunk-peek) |
| **Status component** | `require("diff").status()` returns `diff:N` while `N` scratch buffers of the plugin exist, else an empty string. | [FEATURES.md](FEATURES.md#statusline-component) |

## Concepts and architecture

| Term | Meaning here | More |
| --- | --- | --- |
| **One diff per tab page** | A new diff takes the place of the one already open in the tab page. It is refused if a pane holds unsaved changes. | [commands.md](commands.md#one-diff-per-tab-page) |
| **Unified diff** | The `---` / `+++` / `@@` text form that `inline`, `prompt`, `file` and `clipboard` deliver. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Hunk** | One block of changed lines; what `stat` counts and the quickfix entries point to. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Picker resolution** | Which chooser is used: `select_fn`, then pickers.nvim, then the chooser of ui.nvim. | [configuration.md](configuration.md#picker-resolution) |
| **Asynchronous** | `git:{rev}` and URL sources are fetched in the background; the editor stays usable and the diff appears when the data is there. | [url-sources.md](url-sources.md#how-it-works) |

## Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **Diff mode** | Neovim's own window comparison (`'diff'`); the `vsplit`, `split` and `tab` views use it, so `:diffget` and `:diffput` work. | [`:help diff-mode`](https://neovim.io/doc/user/diff/#diff-mode) |
| **Scratch buffer** | A buffer without a file. The plugin's ones are read-only and named `diff://...`. | [commands.md](commands.md#rangediff-target-source-base-view-output) |
| **Quickfix / location list** | Neovim's lists of positions in files; `output=stat` can add hunks to one. | [`:help quickfix`](https://neovim.io/doc/user/quickfix/#quickfix) |
| **Health check** | `:checkhealth diff`: Neovim version, `git`, `curl`, companion plugins and ignored options. | [testing.md](testing.md) |

## Tools and libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **git** | Needed only for `git:{rev}` sources and `:DiffHistory`. | [installation.md](installation.md#requirements) |
| **curl** | Fetches URL sources, with a timeout and a size cap. | [url-sources.md](url-sources.md) |
| **lib.nvim** | Shared base of the plugins of this family; required, the commands are built on it. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Chooser and input prompts when pickers.nvim is not there. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **pickers.nvim** | Optional fuzzy picker for choosing sources. | [pickers.nvim](https://github.com/WKDSteve/pickers.nvim) |
| **images.nvim** | Optional; shows two images side by side. | [images.nvim](https://github.com/WKDSteve/images.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
