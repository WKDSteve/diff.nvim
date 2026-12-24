---@module 'diff.core.session'
--- One `:Diff` per tab page: which windows and scratch buffers the diff of a tab page has, and
--- how the next one takes its place.
---
--- Neovim's diffmode compares every diffed window of a tab page with every other (up to eight), so
--- a second diff opened beside the first showed four files against each other.
---
--- The order matters. The first diff leaves diffmode before the second is opened (a split inherits
--- `'diff'`, `'scrollbind'` and the folds of the window it is made from), but its windows close
--- only when the second one is on screen: a second diff that cannot be opened changes nothing.

local api = vim.api

local validate = require("diff.util.validate")
local diffmode = require("diff.util.diffmode")
local scratch = require("diff.core.scratch")

local M = {}

---@class DiffNvim.Session
---@field started integer               Order of the run, @see M.start
---@field opened table<integer, integer>   Window diff.nvim opened -> the buffer it showed
---@field members table<integer, boolean>  Every window of the diff, the origin window included
---@field buffers table<integer, boolean>  Every buffer of the diff, the user's own included
---@field scratch table<integer, integer>  Scratch buffer -> its changedtick when it was shown
---@field from DiffNvim.Session.From    Where it was started

---@class DiffNvim.Session.From
---@field win integer    The window with the file
---@field buf integer    The file

---@class DiffNvim.Session.New
---@field windows integer[]     Windows diff.nvim opened
---@field buffers integer[]     Scratch buffers diff.nvim created
---@field origin_win? integer   The window the diff was started from

---@class DiffNvim.Session.Swap
---@field commit fun(new: DiffNvim.Session.New): nil  The new diff is on screen: close the old one
---@field rollback fun(): nil                         There is no new diff: the old one goes on

---@type table<integer, DiffNvim.Session>  By tab page
local sessions = {}

local runs = 0

---The number of a run, for `M.begin`: a slow side (a URL) can arrive after a later `:Diff`.
---@return integer
function M.start()
  runs = runs + 1
  return runs
end

---The file a diff started in `win` is about. A pane of an open diff stands for the file that diff
---was started from: the pane itself closes with the next one. Any other buffer is its own answer.
---@param win integer
---@param bufnr integer
---@return integer win  A window of the same tab page with the file, or `win` when there is none
---@return integer bufnr
function M.original(win, bufnr)
  for _, open in pairs(sessions) do
    if open.scratch[bufnr] then
      local from = open.from
      if validate.buf_valid(from.buf) and not api.nvim_buf_is_loaded(from.buf) then
        pcall(vim.fn.bufload, from.buf)
      end
      local wins = validate.win_valid(win)
          and api.nvim_tabpage_list_wins(api.nvim_win_get_tabpage(win))
        or {}
      wins = vim.tbl_filter(function(w)
        return api.nvim_win_get_buf(w) == from.buf and api.nvim_win_get_config(w).relative == ""
      end, wins)
      return vim.tbl_contains(wins, from.win) and from.win or wins[1] or win, from.buf
    end
  end
  return win, bufnr
end

---@internal
---The windows to close with `old`: those it opened and those that show one of its scratch
---buffers. A window in which the user has opened another file since is theirs.
---@param old DiffNvim.Session
---@param tab integer
---@param keep table<integer, boolean>
---@return integer[]
local function windows_to_close(old, tab, keep)
  return vim.tbl_filter(function(win)
    local buf = api.nvim_win_get_buf(win)
    return not keep[win] and (old.scratch[buf] ~= nil or old.opened[win] == buf)
  end, api.nvim_tabpage_list_wins(tab))
end

---@internal
---The buffer whose unsaved changes would go out of sight with `closing`, or nil. A scratch buffer
---is never 'modified' (`buftype=nofile`), so an edit of it shows in its changedtick.
---@param old DiffNvim.Session
---@param closing integer[]
---@return integer|nil bufnr
local function unsaved_buffer(old, closing)
  for _, win in ipairs(closing) do
    local buf = api.nvim_win_get_buf(win)
    local tick = old.scratch[buf]
    local edited = vim.bo[buf].modified
    if tick then
      edited = api.nvim_buf_get_changedtick(buf) ~= tick
    end
    if edited then
      local elsewhere = vim.tbl_filter(function(w)
        return not vim.tbl_contains(closing, w)
      end, vim.fn.win_findbuf(buf))
      if #elsewhere == 0 then
        return buf
      end
    end
  end
  return nil
end

---@internal
---@param old DiffNvim.Session
---@param tab integer
---@param keep table<integer, boolean>
---@return nil
local function close(old, tab, keep)
  for _, win in ipairs(windows_to_close(old, tab, keep)) do
    pcall(api.nvim_win_close, win, true)
  end
  -- `bufhidden=wipe` has taken the buffers along, unless the user changed that.
  for buf in pairs(old.scratch) do
    if not validate.buf_valid(buf) or #vim.fn.win_findbuf(buf) == 0 then
      scratch.discard(buf)
    end
  end
end

---Get ready to open a diff in `tab`, in the place of the one that is there. Exactly one of the two
---functions of the answer has to be called afterwards.
---@param tab integer|nil  nil: the new diff gets a tab page of its own and replaces nothing
---@param opts { started: integer, from: DiffNvim.Session.From, stays?: integer }  `stays`: a window that is part of the new diff, too
---@return DiffNvim.Session.Swap|nil swap  nil: the open diff has to stay
---@return string|nil err
function M.begin(tab, opts)
  local old = tab and sessions[tab]
  local suspended = {}
  local current = api.nvim_get_current_win()

  if tab and old then
    if old.started > opts.started then
      return nil, "a later :Diff is already open in this tab page"
    end
    local keep = opts.stays and { [opts.stays] = true } or {}
    local buf = unsaved_buffer(old, windows_to_close(old, tab, keep))
    if buf then
      local name = api.nvim_buf_get_name(buf)
      name = old.scratch[buf] and name:sub(#scratch.SCHEME + 1) or vim.fn.fnamemodify(name, ":~:.")
      return nil,
        "the open diff has unsaved changes; save them, or drop it with :DiffClear: " .. name
    end
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      local member = old.members[win] or old.buffers[api.nvim_win_get_buf(win)]
      if member and vim.wo[win].diff then
        suspended[#suspended + 1] = win
        diffmode.set(win, false)
      end
    end
  end

  return {
    commit = function(new)
      ---@type DiffNvim.Session
      local session = {
        started = opts.started,
        from = opts.from,
        opened = {},
        members = {},
        buffers = {},
        scratch = {},
      }
      for _, win in ipairs(new.windows) do
        session.opened[win] = api.nvim_win_get_buf(win)
        session.members[win] = true
      end
      -- Only a live left side has put the origin window into diffmode again.
      local origin = new.origin_win
      if origin and validate.win_valid(origin) and vim.wo[origin].diff then
        session.members[origin] = true
      end
      for win in pairs(session.members) do
        session.buffers[api.nvim_win_get_buf(win)] = true
      end
      for _, buf in ipairs(new.buffers) do
        session.scratch[buf] = api.nvim_buf_get_changedtick(buf)
      end

      if tab and old then
        close(old, tab, session.members)
      end
      for known in pairs(sessions) do
        if not api.nvim_tabpage_is_valid(known) then
          sessions[known] = nil
        end
      end
      if new.windows[1] then
        sessions[api.nvim_win_get_tabpage(new.windows[1])] = session
      end
    end,
    rollback = function()
      for _, win in ipairs(suspended) do
        diffmode.set(win, true)
      end
      if validate.win_valid(current) then
        api.nvim_set_current_win(current)
      end
    end,
  }
end

---Forget every diff: `:DiffClear` has taken them down.
---@return nil
function M.reset()
  sessions = {}
end

return M
