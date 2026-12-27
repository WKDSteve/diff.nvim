---@module 'diff.util.split'
--- Show a buffer in a window of its own, or say that there is none.
---
--- `silent! split | buffer N` goes on after a `:split` that failed (E36, not enough room): the
--- buffer then replaced the one in the current window, which is the user's own.

local api = vim.api

local M = {}

---@param cmd string    A command that opens a window: "split", "vsplit", "tab split"
---@param bufnr integer
---@return integer|nil win  nil: no window could be opened, and none has changed
function M.open(cmd, bufnr)
  local before = api.nvim_get_current_win()
  if not api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local opened = pcall(function()
    vim.cmd("silent " .. cmd)
  end)
  if not opened then
    return nil
  end
  local win = api.nvim_get_current_win()
  if win == before then
    return nil
  end
  pcall(function()
    vim.cmd(("silent! buffer %d"):format(bufnr))
  end)
  if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == bufnr then
    return win
  end
  pcall(api.nvim_win_close, win, true)
  return nil
end

return M
