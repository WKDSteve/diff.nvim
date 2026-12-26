# Architecture

```
plugin/diff.lua         Load guard
lua/diff/
  init.lua                   Public API, setup()/enable()
  @types.lua                 LuaLS type definitions
  config/
    DEFAULTS.lua             Immutable default configuration
    init.lua                 Merge + access to active config
  util/
    notify.lua               "[diff] " prefixed vim.notify wrapper
    validate.lua              Pure validation helpers (is_one_of, *_valid)
    split.lua                 Opens a split that really shows the buffer, or nothing
    diffmode.lua              Switches 'diff' on a window (lib.nvim.diffmode)
  core/
    init.lua                 Orchestration: run(), run_buffers(), execute(), picker
    resolve.lua               Specifier → lines, argument parsing
    git.lua                    git:<rev> resolution via vim.system git-show
    url.lua                    http(s):// async fetch via curl + timeout timer
    pickers_bridge.lua         Optional select_fn adapter over lib.nvim.pick
    scratch.lua                Scratch-buffer lifecycle + cleanup_all() + active_count()
    session.lua                One diff per tab page: the next :Diff takes the place of the open one
    render.lua                 Output renderers (buffer/prompt/file/clipboard/stat) + tab/float/three-way layouts + stat_list (qf/loc)
    directory.lua              Directory/recursive diff: source=/target= both real dirs -> per-file summary
    history.lua                :DiffHistory: git log of a file, one revision against its parent
  features/
    origin.lua                :DiffOrig logic
    exit.lua                    :DiffExit logic + exit-behaviour config
    native_diffthis.lua           Opt-in exit-key mirroring onto native :diffthis buffers
    image_compare.lua             Side-by-side image files via images.nvim, instead of text-diffing raw bytes
    gitsigns_peek.lua             The `gh` hunk preview
    diffopt_profile/              The :DiffProfile bundles
  integrations/
    tree.lua                     "Compare" on nodes of a tree view: an action at lib.nvim.tree.registry
  bindings/
    usrcmds.lua                 User-command registration + completion
    keymaps.lua                  Exit-keymap wiring (global + buffer-local)
    autocmds.lua                  VimLeavePre cleanup
    init.lua                       Orchestrates the three above
  health.lua                  :checkhealth diff
```

Load order: util → config → core → features → bindings → init

Every keymap, user command, and autocmd is also cataloged in
[BINDINGS.md](BINDINGS.md).
