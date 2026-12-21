---@module 'diff.core.pickers_bridge'
--- Optional select_fn bridge to whatever picker engine answers `lib.nvim.pick`.
---
--- `lib.nvim.pick` is the one way to pick something: a picker plugin
--- (pickers.nvim, with telescope.nvim, fzf-lua or snacks.nvim behind it)
--- registers itself as its provider, and without one the call is answered by
--- `lib.nvim.ui.kit`. This module adapts `pick.select` into a
--- vim.ui.select-compatible function so diff.nvim's target/source pickers get
--- fuzzy search for free, with no configuration.
---
--- Without a provider `resolve()` is nil, so the caller drops back to
--- `ui.kit`'s own chooser (which still defers to a real vim.ui.select
--- override, if one is installed). Nothing is resolved eagerly: the check
--- happens when a picker is about to be shown.
---
--- Through a provider a dismissal is reported: `on_choice(nil, nil)` fires
--- exactly once, like vim.ui.select, so the caller's "Diff cancelled" notice
--- shows on every engine.

local M = {}

---Resolve a vim.ui.select-compatible function backed by a `lib.nvim.pick`
---provider, or nil when no picker engine is available.
---@return (fun(items: any[], opts: table, on_choice: fun(item: any, idx: integer|nil)): nil)|nil
function M.resolve()
  local ok, pick = pcall(require, "lib.nvim.pick")
  if not ok or type(pick) ~= "table" or type(pick.select) ~= "function" then
    return nil
  end
  local avail_ok, engine = pcall(pick.available)
  if not avail_ok or engine == "kit" or type(engine) ~= "string" then
    return nil
  end

  return function(items, opts, on_choice)
    local o = type(opts) == "table" and vim.deepcopy(opts) or {}
    if type(o.prompt) ~= "string" then
      o.prompt = "Select:"
    end
    pick.select(items, o, on_choice)
  end
end

return M
