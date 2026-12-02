---@module 'diff.core.scratch'
--- Scratch-buffer lifecycle for diff.nvim.
---
--- Owns every scratch buffer the plugin creates and provides a single
--- `cleanup_all()` entry point. State is module-local (not a global) and the
--- buffer list acts as a small registry so `:DiffClear` and VimLeavePre can tear
--- everything down deterministically.

local api = vim.api

local validate = require("diff.util.validate")
local diffmode = require("diff.util.diffmode")

local M = {}

---@type integer[]  Tracked scratch buffer handles
local _bufs = {}

---The scheme every scratch buffer name starts with. Neovim takes any other
---buffer name for a file path: it puts the cwd in front ("[Diff:target]
---git:HEAD" becomes "/home/me/project/[Diff:target] git:HEAD") and on Windows
---turns every "/" of a label into "\". A name that starts like a URL
---("scheme://") is kept exactly as given, `buftype=nofile` or not.
M.SCHEME = "diff://"

---Create a non-modifiable scratch buffer, populate it, track it, and return it.
---@param lines string[]
---@param name string  Shown as `diff://<name>`, e.g. `diff://[Diff:target] git:HEAD`
---@param filetype? string  Optional filetype (e.g. "diff" for inline view)
---@return integer bufnr
function M.create(lines, name, filetype)
  local bufnr = api.nvim_create_buf(false, true)

  -- nvim_buf_set_name can throw on duplicate names; keep it non-fatal.
  pcall(api.nvim_buf_set_name, bufnr, M.SCHEME .. name)
  api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].swapfile = false
  if type(filetype) == "string" and filetype ~= "" then
    vim.bo[bufnr].filetype = filetype
  end
  vim.bo[bufnr].modifiable = false

  _bufs[#_bufs + 1] = bufnr
  return bufnr
end

---Mark this buffer as one diff.nvim should clean up (for buffers it did not
---itself create, e.g. the origin snapshot). A no-op if `bufnr` is already
---tracked -- otherwise a double-track would inflate `active_count` beyond
---the number of distinct live buffers.
---@param bufnr integer
---@return nil
function M.track(bufnr)
  if not validate.buf_valid(bufnr) then
    return
  end
  for _, tracked in ipairs(_bufs) do
    if tracked == bufnr then
      return
    end
  end
  _bufs[#_bufs + 1] = bufnr
end

---Wipe a scratch buffer and stop tracking it.
---
---For the buffers a render path created but never got to display: with
---`bufhidden = "wipe"` a buffer that was never in a window is never wiped, so
---it would sit in `_bufs` until `:DiffClear` -- counted by `active_count`,
---which is what the statusline component reports as "a diff is active".
---@param bufnr integer
---@return nil
function M.discard(bufnr)
  for i = #_bufs, 1, -1 do
    if _bufs[i] == bufnr then
      table.remove(_bufs, i)
    end
  end
  if validate.buf_valid(bufnr) then
    pcall(api.nvim_buf_delete, bufnr, { force = true })
  end
end

---Count the scratch buffers diff.nvim is currently tracking (valid handles
---only). Used by the statusline component to show whether a diff is active.
---@return integer count
function M.active_count()
  local n = 0
  for _, bufnr in ipairs(_bufs) do
    if validate.buf_valid(bufnr) then
      n = n + 1
    end
  end
  return n
end

---Turn off diffmode in every window currently showing one of our buffers,
---wipe those buffers, then disable any remaining stray diffmode windows.
---@return integer cleared  Number of buffers wiped
function M.cleanup_all()
  local cleared = 0

  for _, bufnr in ipairs(_bufs) do
    if validate.buf_valid(bufnr) then
      for _, win in ipairs(api.nvim_list_wins()) do
        if validate.win_valid(win) and api.nvim_win_get_buf(win) == bufnr then
          diffmode.set(win, false)
        end
      end
      if pcall(api.nvim_buf_delete, bufnr, { force = true }) then
        cleared = cleared + 1
      end
    end
  end

  -- Disable diffmode left over in any other window (e.g. the origin buffer).
  for _, win in ipairs(api.nvim_list_wins()) do
    if validate.win_valid(win) and vim.wo[win].diff then
      diffmode.set(win, false)
    end
  end

  _bufs = {}
  return cleared
end

---Wipe tracked buffers without touching diffmode (used on VimLeavePre).
---@return nil
function M.wipe_on_exit()
  for _, bufnr in ipairs(_bufs) do
    if validate.buf_valid(bufnr) then
      pcall(api.nvim_buf_delete, bufnr, { force = true })
    end
  end
  _bufs = {}
end

return M
