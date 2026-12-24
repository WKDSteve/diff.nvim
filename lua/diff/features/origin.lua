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

---@internal
---The lines of the file as the buffer `bufnr` would get them now: with its encoding, its
---line ends and its BOM. The plain bytes of a latin1 file, or of one in which only some
---lines end in CRLF, differ from the buffer without a single edit.
---@param path string
---@param bufnr integer
---@return string[]
local function saved_lines(path, bufnr)
  local bo = vim.bo[bufnr]
  local plain = require("diff.core.resolve").read_file(path)
  -- a binary file is shown as its bytes; in the wide encodings a NUL is part of the text
  if not bo.fileencoding:find("^u[tc][fs]%-?[1-4]") and table.concat(plain):find("\0", 1, true) then
    return plain
  end
  local cmd = { "silent noautocmd keepalt read", "++ff=" .. bo.fileformat }
  if bo.fileencoding ~= "" then
    cmd[#cmd + 1] = "++enc=" .. bo.fileencoding
  end
  if bo.binary then
    cmd[#cmd + 1] = "++bin"
  end
  -- On Windows nothing keeps a `$HOME` inside a name from being replaced on the command line, and `:read` with `++enc`
  -- cannot go through nvim_cmd(): the file is read under a name without one.
  local copy
  if fn.has("win32") == 1 and path:find("$", 1, true) then
    copy = fn.tempname()
    if not vim.uv.fs_copyfile(path, copy) then
      return plain
    end
  end
  cmd[#cmd + 1] = fn.fnameescape(copy or path)

  local tmp = api.nvim_create_buf(false, true)
  local ok = pcall(api.nvim_buf_call, tmp, function()
    vim.cmd(table.concat(cmd, " "))
  end)
  if copy then
    vim.uv.fs_unlink(copy)
  end
  -- `:read` puts the file below the one empty line of the new buffer
  local lines = ok and api.nvim_buf_get_lines(tmp, 1, -1, false) or nil
  pcall(api.nvim_buf_delete, tmp, { force = true })
  return lines or plain
end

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

  local disk_lines = saved_lines(path, bufnr)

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
