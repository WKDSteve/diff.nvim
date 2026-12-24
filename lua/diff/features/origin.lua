---@module 'diff.features.origin'
--- :DiffOrig — diff the current buffer against its on-disk saved version.
---
--- Reimplemented on top of the core scratch/diff machinery (no raw :read heredoc)
--- so the snapshot buffer participates in `:DiffClear` and VimLeavePre cleanup.
--- Shows "what changed since the last save".

local api = vim.api
local fn = vim.fn

local notify = require("diff.util.notify")
local validate = require("diff.util.validate")
local scratch = require("diff.core.scratch")
local split = require("diff.util.split")
local diffmode = require("diff.util.diffmode")
local config = require("diff.config")

local M = {}

---Diff the current buffer against the file it is backed by on disk.
---@return nil
function M.run()
  local bufnr = api.nvim_get_current_buf()
  local origin_win = api.nvim_get_current_win()

  if not validate.buf_valid(bufnr) then
    notify.error("current buffer is not valid")
    return
  end

  local name = api.nvim_buf_get_name(bufnr)
  if name == "" then
    notify.error("current buffer is not backed by a file")
    return
  end

  -- fnamemodify, not fn.expand() (SEC-34): `name` is a buffer name, which
  -- can be an attacker-chosen filename (e.g. from a cloned repo) containing
  -- a backtick span -- fn.expand() would run that through &shell, where
  -- fnamemodify's ":p" only normalizes to an absolute path.
  local path = fn.fnamemodify(name, ":p")
  if fn.filereadable(path) ~= 1 then
    notify.error("file is not readable on disk: " .. path)
    return
  end

  local disk_lines = require("diff.core.resolve").read_file(path)

  -- Snapshot of the saved version as a tracked, read-only scratch buffer.
  local snap =
    scratch.create(disk_lines, string.format("[DiffOrig] %s (saved)", fn.fnamemodify(path, ":t")))

  -- Open the snapshot beside the working buffer and enable diffmode in both.
  if not validate.win_valid(origin_win) then
    notify.error("origin window is no longer valid")
    return
  end

  -- Split direction is user-configurable via diff.default_orig_view; falls
  -- back to "vsplit" for any value other than "split" so a typo in the user
  -- config never breaks :DiffOrig.
  local orig_view = config.get().diff.default_orig_view
  local split_cmd = (orig_view == "split") and "split" or "vsplit"

  api.nvim_set_current_win(origin_win)
  local snap_win = split.open(split_cmd, snap)
  if not snap_win then
    scratch.discard(snap)
    notify.error("could not open a window for the saved version")
    return
  end
  diffmode.set(snap_win, true)
  if validate.win_valid(origin_win) then
    api.nvim_set_current_win(origin_win)
    diffmode.set(origin_win, true)
  end

  require("diff.features.exit").attach_buffer(snap)
end

return M
