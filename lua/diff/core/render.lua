---@module 'diff.core.render'
--- Output renderers for diff.nvim (buffer / prompt / file / clipboard).
---
--- Each renderer takes already-resolved line arrays and produces a specific kind
--- of output. The unified-diff computation is shared via `compute_unified`.
--- Renderers may notify the user because this is the UI-facing layer.

local api = vim.api
local fn = vim.fn

local notify = require("diff.util.notify")
local validate = require("diff.util.validate")
local resolve = require("diff.core.resolve")
local scratch = require("diff.core.scratch")
local diffmode = require("diff.util.diffmode")
local split = require("diff.util.split")
local window = require("lib.nvim.window")
local list = require("lib.nvim.ui.list")

local M = {}

---@internal
--- The diff primitive, resolved once.
---
--- `vim.text.diff` is the current name; `vim.diff` is deprecated but is the
--- only one that exists on Neovim 0.9/0.10, older than the supported 0.11. The
--- suppression below is for the fallback arm, not for the call sites.
---@diagnostic disable-next-line: deprecated
local diff_fn = (vim.text and vim.text.diff) or vim.diff

---@internal
---The text a file of these lines holds. No lines is an empty file, not one blank line (`{ "" }`).
---A side whose ending is unknown takes that of the `other` one, so it adds no difference of its own.
---@param lines string[]
---@param other string[]
---@return string
local function file_text(lines, other)
  if #lines == 0 then
    return ""
  end
  local text = table.concat(lines, "\n")
  local ending = resolve.ending(lines)
  if ending == "none" then
    return text
  end
  -- a blank last line is one only with its line break
  if ending == "unknown" and lines[#lines] ~= "" and resolve.ending(other) == "none" then
    return text
  end
  return text .. "\n"
end

---Compute a unified diff between two line arrays.
---@param a_lines string[]
---@param b_lines string[]
---@param algorithm string
---@param ctxlen integer
---@return string|nil unified, string|nil err
function M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  local ok, result = pcall(
    diff_fn,
    file_text(a_lines, b_lines),
    file_text(b_lines, a_lines),
    { result_type = "unified", algorithm = algorithm, ctxlen = ctxlen }
  )
  if not ok or type(result) ~= "string" then
    return nil, "diff failed: " .. tostring(result)
  end
  return result, nil
end

---@class DiffNvim.Stats
---@field added   integer  Number of added lines (`^+`, excluding the `+++` header)
---@field removed integer  Number of removed lines (`^-`, excluding the `---` header)
---@field hunks   integer  Number of hunks (`^@@` markers)

---Derive `+N -M, K hunks` statistics from two line arrays.
---Pure: computes the unified diff internally and counts, never notifies.
---@param a_lines string[]
---@param b_lines string[]
---@param algorithm string
---@param ctxlen integer
---@return DiffNvim.Stats|nil stats, string|nil err
function M.compute_stats(a_lines, b_lines, algorithm, ctxlen)
  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    return nil, err
  end

  -- Raw vim.diff "unified" output has no "---"/"+++" file-header lines (those
  -- are only synthesized by with_header() below) — it starts directly at the
  -- first "@@" hunk. So classify purely by the first byte; a removed/added
  -- line whose own content happens to start with "--"/"++" (e.g. a Lua
  -- comment "-- foo") must still count, not be mistaken for a header.
  local added, removed, hunks = 0, 0, 0
  for _, line in ipairs(vim.split(unified, "\n", { plain = true })) do
    local first = line:sub(1, 1)
    if first == "@" and line:sub(1, 2) == "@@" then
      hunks = hunks + 1
    elseif first == "+" then
      added = added + 1
    elseif first == "-" then
      removed = removed + 1
    end
  end

  return { added = added, removed = removed, hunks = hunks }, nil
end

---Format a stats table as a compact human-readable summary.
---@param stats DiffNvim.Stats
---@return string
function M.format_stats(stats)
  return string.format(
    "+%d -%d, %d hunk%s",
    stats.added,
    stats.removed,
    stats.hunks,
    (stats.hunks == 1) and "" or "s"
  )
end

---@class DiffNvim.Hunk
---@field old_start integer  1-based start line in `a` (the "-" side)
---@field old_count integer
---@field new_start integer  1-based start line in `b` (the "+" side)
---@field new_count integer
---@field header    string   The raw `@@ -old,count +new,count @@` line

---Parse a unified diff's hunk headers into structured `{old_*, new_*}`
---entries. Pure — like `compute_stats`, computes the unified diff internally
---and never notifies. A `@@ -N +N @@` header (count omitted when it's 1) is
---handled the same as `@@ -N,1 +N,1 @@`.
---@param a_lines string[]
---@param b_lines string[]
---@param algorithm string
---@param ctxlen integer
---@return DiffNvim.Hunk[]|nil hunks, string|nil err
function M.compute_hunks(a_lines, b_lines, algorithm, ctxlen)
  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    return nil, err
  end

  local hunks = {}
  for _, line in ipairs(vim.split(unified, "\n", { plain = true })) do
    if line:sub(1, 2) == "@@" then
      local old_start, old_count, new_start, new_count =
        line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
      if old_start then
        hunks[#hunks + 1] = {
          old_start = tonumber(old_start),
          old_count = (old_count ~= "" and tonumber(old_count)) or 1,
          new_start = tonumber(new_start),
          new_count = (new_count ~= "" and tonumber(new_count)) or 1,
          header = line,
        }
      end
    end
  end
  return hunks, nil
end

---Push each hunk of an `output=stat` diff into the quickfix or location
---list, so hunks from several `:Diff` invocations can be navigated in one
---list (`list_opts.mode == "add"`, the default — entries accumulate across
---calls) or the list can be reset to just this diff (`mode == "replace"`).
---Entries carry a real `filename`/`bufnr` when `list_opts.target` resolved
---to one (see `core/init.lua`'s `stat_list_target`); otherwise they're
---text-only — still listed, just not jump-able (e.g. a `clipboard` or
---`git:<rev>` side has no on-disk location of its own).
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@param list_opts DiffNvim.StatList.Wanted
---@return nil
function M.push_stat_list(a_lines, b_lines, a_label, b_label, algorithm, ctxlen, list_opts)
  local hunks = M.compute_hunks(a_lines, b_lines, algorithm, ctxlen)
  if not hunks or #hunks == 0 then
    return
  end

  local target = list_opts.target or {}
  local items = {}
  for _, h in ipairs(hunks) do
    ---@type table
    local item = {
      lnum = h.new_start,
      text = string.format("%s -> %s  %s", a_label, b_label, h.header),
    }
    if target.filename then
      item.filename = target.filename
    elseif target.bufnr then
      item.bufnr = target.bufnr
    end
    items[#items + 1] = item
  end

  list.set({
    items = items,
    title = string.format("diff.nvim: %s -> %s", a_label, b_label),
    loclist = list_opts.list == "loc",
    -- "replace" pushes a fresh list; anything else appends to the one that is
    -- already there, so successive diffs accumulate.
    action = (list_opts.mode == "replace") and " " or "a",
  })
end

---Report `+N -M, K hunks` for the diff as a notification, and optionally
---push its hunks to the quickfix/location list via `M.push_stat_list` (see
---`opts.diff.stat_list`/`stat_list_mode` — off by default).
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@param list_opts? DiffNvim.StatList.Opts
---@return string|nil err  @see M.prompt
function M.stat(a_lines, b_lines, a_label, b_label, algorithm, ctxlen, list_opts)
  local stats, err = M.compute_stats(a_lines, b_lines, algorithm, ctxlen)
  if not stats then
    err = err or "could not compute diff"
    notify.error(err)
    return err
  end
  if stats.added == 0 and stats.removed == 0 then
    notify.info("No differences found")
    return nil
  end
  notify.info(string.format("%s -> %s  %s", a_label, b_label, M.format_stats(stats)))

  if list_opts and (list_opts.list == "qf" or list_opts.list == "loc") then
    ---@cast list_opts DiffNvim.StatList.Wanted
    M.push_stat_list(a_lines, b_lines, a_label, b_label, algorithm, ctxlen, list_opts)
  end
  return nil
end

---@class DiffNvim.StatList.Target
---@field filename? string
---@field bufnr? integer

--- What `M.stat` was asked to do with the stat line. `list = "off"` (and a
--- missing `list_opts` entirely) means "do not list".
---@class DiffNvim.StatList.Opts
---@field list? "off"|"qf"|"loc"
---@field mode? "add"|"replace"
---@field target? DiffNvim.StatList.Target

--- The same, once the caller has established that a list was actually asked
--- for -- which is the only shape `push_stat_list` accepts.
---@class DiffNvim.StatList.Wanted : DiffNvim.StatList.Opts
---@field list "qf"|"loc"

---@internal
---Build the unified-diff header lines + body as a flat list.
---@param unified string
---@param a_label string
---@param b_label string
---@return string[]
local function with_header(unified, a_label, b_label)
  local header = string.format("--- %s\n+++ %s\n", a_label, b_label) .. unified
  return vim.split(header, "\n", { plain = true })
end

---@internal
---The lines as Vim's functions want them: a NUL byte is "\n" inside a line there. A
---string with a real one becomes a Blob, which writefile() and setreg() refuse.
---@param lines string[]
---@return string[]
local function nul_as_newline(lines)
  return vim.tbl_map(function(line)
    return (line:gsub("%z", "\n"))
  end, lines)
end

---Open a split (or a new tab), load the scratch buffer, enable native
---diffmode in both windows. Returns the windows it opened, or nil (after
---notifying) when the layout could not be produced, so the caller can dispose
---of the scratch buffers it created instead of leaving them tracked but never
---displayed.
---
---Only windows *this function opened* are returned. When the origin window is
---the left-hand side it is part of the diff but not part of the result: it is
---the user's window, and a caller closing everything it was handed must not
---close the window they were working in.
---
---The left-hand side is the origin window's own live buffer by default --
---that is what keeps `:diffget`/`:diffput` writing straight into the file the
---user will save, the same convention `M.three_way` follows. `source_buf`
---overrides it for the cases where the origin window is *not* showing the
---source: an explicit `source=` specifier, or a range that covers only part
---of the buffer, or a window that has moved on to another buffer in the
---meantime (see `core.execute`). That buffer then gets a window of its
---own instead of taking over the origin window -- the buffer the user was
---editing is not part of this diff, and evicting it (only for `:DiffClear` to
---wipe our scratch out from under that window again) would cost them their
---working view for nothing. The origin window simply stays out of the diff.
---@param origin_win integer
---@param scratch_buf integer
---@param view DiffNvim.View  "vsplit"|"split"|"tab"
---@param source_buf? integer  Materialized left-hand side; nil = origin window's buffer
---@return integer[]|nil windows  Windows opened here; nil when nothing rendered
function M.side_by_side(origin_win, scratch_buf, view, source_buf)
  -- A materialized source in a new tab needs nothing from the origin window:
  -- both sides are our own buffers and the tab is opened from scratch. Only
  -- the other paths read or split it, so only they have to insist on it --
  -- an async source whose origin window was closed while it was in flight
  -- still has a perfectly renderable diff to show.
  local needs_origin_win = not (view == "tab" and source_buf)
  if needs_origin_win and not validate.win_valid(origin_win) then
    notify.error("origin window is no longer valid")
    return nil
  end

  local split_cmd = (view == "split") and "split" or "vsplit"

  -- "tab" opens a fresh tab showing the left-hand side beside the scratch, so
  -- the diff never disturbs the existing window layout.
  if view == "tab" then
    local left_buf = source_buf or api.nvim_win_get_buf(origin_win)
    vim.cmd("tabnew")
    local new_tab = api.nvim_get_current_tabpage()
    local empty = api.nvim_get_current_buf()

    ---`:tabnew` comes with an empty buffer, and `:buffer` does not take it away again: it
    ---would stay in the buffer list, one more for every diff.
    ---@return nil
    local function drop_empty()
      if
        api.nvim_buf_is_valid(empty)
        and api.nvim_buf_get_name(empty) == ""
        and not vim.bo[empty].modified
        and #fn.win_findbuf(empty) == 0
      then
        pcall(api.nvim_buf_delete, empty, {})
      end
    end

    ---Give up on the tab this branch opened. Without it a failed render left
    ---the fresh tab behind, and since the caller then disposes of the scratch
    ---buffers it was showing, the user is left on an empty tab with no diff
    ---in it and no message tying the two together.
    ---@return nil
    local function abandon_tab()
      if api.nvim_tabpage_is_valid(new_tab) then
        pcall(api.nvim_set_current_tabpage, new_tab)
        pcall(function()
          vim.cmd("silent! tabclose")
        end)
      end
      drop_empty()
    end

    local shown = pcall(function()
      vim.cmd(string.format("silent! buffer %d", left_buf))
    end)
    if not shown then
      notify.error("could not open the left-hand side of the diff")
      abandon_tab()
      return nil
    end
    local left = api.nvim_get_current_win()
    if not validate.win_valid(left) or api.nvim_win_get_buf(left) ~= left_buf then
      notify.error("could not open the left-hand side of the diff")
      abandon_tab()
      return nil
    end
    local right = split.open("vsplit", scratch_buf)
    if not right then
      notify.error("could not open the right-hand side of the diff")
      abandon_tab()
      return nil
    end
    diffmode.set(left, true)
    diffmode.set(right, true)
    drop_empty()
    -- Both of these are ours: `tabnew` created the window `left` lives in.
    return { left, right }
  end

  api.nvim_set_current_win(origin_win)

  -- With a materialized source the diff lives entirely in windows we opened;
  -- `left_win` is whichever of the two ends up holding the "-" side.
  local left_win = origin_win
  local opened = {}
  if source_buf then
    local source_win = split.open(split_cmd, source_buf)
    if not source_win then
      notify.error("could not open the left-hand side of the diff")
      return nil
    end
    left_win = source_win
    opened[#opened + 1] = left_win
  end

  local new_win = split.open(split_cmd, scratch_buf)
  if not new_win then
    notify.error("could not open the right-hand side of the diff")
    -- The source window, if we opened one, is ours to take back down.
    for _, w in ipairs(opened) do
      pcall(api.nvim_win_close, w, true)
    end
    return nil
  end
  opened[#opened + 1] = new_win

  diffmode.set(new_win, true)
  api.nvim_set_current_win(left_win)
  diffmode.set(left_win, true)
  api.nvim_set_current_win(new_win)
  return opened
end

---Open a three-way native diffmode: the origin window's live buffer (left,
---still editable — this is the point of a merge workflow: :diffget/:diffput
---write straight into the file you'll save) alongside `base_buf` (middle)
---and `target_buf` (right), or stacked/tabbed per `view`. Neovim's diffmode
---automatically diffs 3+ windows against each other; no extra logic is
---needed beyond opening the windows and setting 'diff' on each.
---The user-facing behaviour is described in docs/three-way-diff.md.
---@param origin_win integer
---@param base_buf integer
---@param target_buf integer
---@param view "vsplit"|"split"|"tab"
---@param local_buf? integer  The left side when the origin window does not show it any more; it gets a window of its own
---@return integer[]|nil windows  Windows opened here; nil when nothing rendered
function M.three_way(origin_win, base_buf, target_buf, view, local_buf)
  if not validate.win_valid(origin_win) then
    notify.error("origin window is no longer valid")
    return nil
  end

  -- A tab is laid out by `lib.nvim.diffmode`. Beside or below the origin window the splits are made here: its
  -- `silent! split | buffer` goes on after a split that failed (no room) and puts the buffer into the window at
  -- hand, which is the user's own (@see diff.util.split).
  if view == "tab" then
    local res, err = require("lib.nvim.diffmode").open_n_way(
      { local_buf or api.nvim_win_get_buf(origin_win), base_buf, target_buf },
      view
    )
    if not res then
      notify.error(err or "could not open the three-way diff")
      return nil
    end
    return res.opened
  end

  api.nvim_set_current_win(origin_win) -- the one to split
  -- `rightbelow`: the order of the windows must not depend on 'splitright'/'splitbelow'
  local split_cmd = (view == "split") and "rightbelow split" or "rightbelow vsplit"
  local opened = {}
  for _, buf in
    ipairs(local_buf and { local_buf, base_buf, target_buf } or { base_buf, target_buf })
  do
    local win = split.open(split_cmd, buf)
    if not win then
      for _, w in ipairs(opened) do
        pcall(api.nvim_win_close, w, true)
      end
      local why = validate.buf_valid(buf) and "no room for its window"
        or ("buffer %d is not valid"):format(buf)
      notify.error("could not open the three-way diff: " .. why)
      return nil
    end
    opened[#opened + 1] = win
  end

  if not local_buf then
    diffmode.set(origin_win, true)
  end
  for _, win in ipairs(opened) do
    diffmode.set(win, true)
  end
  api.nvim_set_current_win(local_buf and opened[#opened] or origin_win)
  return opened
end

---@internal
---Open the given scratch buffer in a centered floating window and map `q`
---(plus <Esc>) to close it.
---@param buf integer
---@param line_count integer  Number of lines in the buffer (for sizing)
---@param border string|table|nil  Any border `nvim_open_win` takes; nil: rounded, until 'winborder' is set
---@return nil
local function open_float(buf, line_count, border)
  local width = math.min(math.max(vim.o.columns - 8, 20), 120)
  local height = math.min(math.max(line_count, 1), math.max(vim.o.lines - 6, 3))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max((vim.o.lines - height) / 2 - 1, 0),
    col = math.max((vim.o.columns - width) / 2, 0),
    style = "minimal",
    border = border or window.border("rounded"),
    title = " Diff ",
  })
  -- Floats want an obvious close key; the split/inline views rely on :q or
  -- :DiffClear instead, which is why this is float-local.
  if validate.win_valid(win) then
    window.nice_quit(win, { keys = { "q", "<Esc>" } })
  end
end

---@type integer  Extmark namespace for inline-view word-level diff highlights
local WORD_DIFF_NS = api.nvim_create_namespace("diff_word_diff")

---@internal
---Byte-offset table for each UTF-8 codepoint in `s`: `pos[i]` is the 1-based
---Lua-string byte index where codepoint `i` starts. `nil` when
---`vim.str_utf_pos` errors — malformed byte sequences — so callers can fall
---back to byte granularity instead of propagating the error.
---@param s string
---@return integer[]|nil
local function utf8_positions(s)
  local ok, pos = pcall(vim.str_utf_pos, s)
  if not ok or type(pos) ~= "table" then
    return nil
  end
  return pos
end

---@internal
---The parts as lines, the last one with its line end, too: without it, it differs from the
---same character in the middle of the other side ("world" against "world!" marked the "d").
---@param parts string[]
---@return string
local function end_lines(parts)
  return #parts == 0 and "" or table.concat(parts, "\n") .. "\n"
end

---@internal
---Explode `s` into one `vim.diff` "line" per UTF-8 codepoint (using `pos`
---from `utf8_positions`), so a multi-byte codepoint moves as one unit
---instead of straddling a highlight boundary the way one-line-per-byte does.
---@param s string
---@param pos integer[]
---@return string
local function explode_codepoints(s, pos)
  local n = #pos
  local chars = {}
  for i = 1, n do
    local from = pos[i]
    local to = (i < n) and (pos[i + 1] - 1) or #s
    chars[i] = s:sub(from, to)
  end
  return end_lines(chars)
end

---@internal
---Byte-granularity `word_diff_ranges` — the original behavior, kept as the
---fallback for lines that fail UTF-8 positioning (malformed byte sequences).
---@param a string
---@param b string
---@param algorithm string
---@return { a: [integer, integer][], b: [integer, integer][] }|nil
local function word_diff_ranges_bytes(a, b, algorithm)
  local function explode(s)
    local bytes = {}
    for i = 1, #s do
      bytes[i] = s:sub(i, i)
    end
    return end_lines(bytes)
  end

  local ok, hunks = pcall(diff_fn, explode(a), explode(b), {
    result_type = "indices",
    algorithm = algorithm,
  })
  if not ok or type(hunks) ~= "table" then
    return nil
  end

  local ranges = { a = {}, b = {} }
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_a > 0 then
      ranges.a[#ranges.a + 1] = { start_a - 1, start_a - 1 + count_a }
    end
    if count_b > 0 then
      ranges.b[#ranges.b + 1] = { start_b - 1, start_b - 1 + count_b }
    end
  end
  return ranges
end

---Compute byte-range spans that changed between two single lines, using
---vim.diff at UTF-8 codepoint granularity: each codepoint becomes one "line"
---of a synthetic multi-line document (fed through result_type="indices"),
---and the resulting codepoint-index hunks are mapped back to byte offsets via
---`utf8_positions` — so a highlighted span always starts and ends on a
---codepoint boundary, never mid-codepoint the way byte granularity could on
---a non-ASCII line. Falls back to `word_diff_ranges_bytes` (the original,
---byte-granularity behavior) when either line fails UTF-8 positioning.
---@internal
---@param a string  Old line content (without the unified-diff "-" prefix)
---@param b string  New line content (without the unified-diff "+" prefix)
---@param algorithm string
---@return { a: [integer, integer][], b: [integer, integer][] }|nil  0-based [start,end) byte ranges per side
local function word_diff_ranges(a, b, algorithm)
  if a == b then
    return { a = {}, b = {} }
  end

  local pos_a, pos_b = utf8_positions(a), utf8_positions(b)
  if not pos_a or not pos_b then
    return word_diff_ranges_bytes(a, b, algorithm)
  end

  local ok, hunks = pcall(diff_fn, explode_codepoints(a, pos_a), explode_codepoints(b, pos_b), {
    result_type = "indices",
    algorithm = algorithm,
  })
  if not ok or type(hunks) ~= "table" then
    return word_diff_ranges_bytes(a, b, algorithm)
  end

  ---@internal Map a 1-based [start, start+count) codepoint run to a 0-based
  ---[byte_start, byte_end) range using `pos`.
  ---@param pos integer[]
  ---@param s string
  ---@param start integer
  ---@param count integer
  ---@return [integer, integer]
  local function to_byte_range(pos, s, start, count)
    local byte_start = pos[start] - 1
    local last = start + count -- one past the run, still 1-based codepoint index
    local byte_end = (last <= #pos) and (pos[last] - 1) or #s
    return { byte_start, byte_end }
  end

  local ranges = { a = {}, b = {} }
  for _, h in ipairs(hunks) do
    local start_a, count_a, start_b, count_b = h[1], h[2], h[3], h[4]
    if count_a > 0 then
      ranges.a[#ranges.a + 1] = to_byte_range(pos_a, a, start_a, count_a)
    end
    if count_b > 0 then
      ranges.b[#ranges.b + 1] = to_byte_range(pos_b, b, start_b, count_b)
    end
  end
  return ranges
end

---Find runs of consecutive "-" lines immediately followed by an equal-length
---run of consecutive "+" lines in the unified-diff body, and highlight the
---changed byte spans within each paired (old, new) line using `DiffText` —
---the same group Neovim's native diffmode uses for intra-line changes.
---Skips the fixed two-line "---"/"+++" file header (by position, not content
---— a removed/added line's own text may start with "--"/"++") and any run
---where the removed/added counts differ (ambiguous pairing; still shown,
---just without word highlighting).
---@internal
---@param buf integer
---@param lines string[]  The exact lines written into `buf` (from with_header)
---@param algorithm string
---@return nil
local function apply_word_diff(buf, lines, algorithm)
  local i = 3 -- lines[1]/[2] are always the "---"/"+++" file header
  local n = #lines
  while i <= n do
    if lines[i]:sub(1, 1) == "-" then
      local del_start = i
      local j = i
      while j <= n and lines[j]:sub(1, 1) == "-" do
        j = j + 1
      end
      local del_count = j - del_start

      -- "\\ No newline at end of file" can stand between the two runs
      if j <= n and lines[j]:sub(1, 1) == "\\" then
        j = j + 1
      end
      local add_start = j
      local k = j
      while k <= n and lines[k]:sub(1, 1) == "+" do
        k = k + 1
      end
      local add_count = k - add_start

      if del_count == add_count and del_count > 0 then
        for off = 0, del_count - 1 do
          local a_line = lines[del_start + off]:sub(2)
          local b_line = lines[add_start + off]:sub(2)
          local ranges = word_diff_ranges(a_line, b_line, algorithm)
          if ranges then
            -- +1 to every column: `ranges` was computed over a_line/b_line
            -- with the "-"/"+" prefix already stripped, but the extmark is
            -- placed on the actual buffer line, which still has that one
            -- prefix byte at column 0. Without the shift, every highlight
            -- lands one byte before the text it's meant to mark (e.g.
            -- "world" -> "there" highlighted " w"/" th" instead of
            -- "world"/"there") — caught by render_spec.lua asserting the
            -- extmark's own highlighted substring, not just that one exists.
            for _, r in ipairs(ranges.a) do
              pcall(
                api.nvim_buf_set_extmark,
                buf,
                WORD_DIFF_NS,
                del_start + off - 1,
                r[1] + 1,
                { end_col = r[2] + 1, hl_group = "DiffText" }
              )
            end
            for _, r in ipairs(ranges.b) do
              pcall(
                api.nvim_buf_set_extmark,
                buf,
                WORD_DIFF_NS,
                add_start + off - 1,
                r[1] + 1,
                { end_col = r[2] + 1, hl_group = "DiffText" }
              )
            end
          end
        end
      end
      i = k
    else
      i = i + 1
    end
  end
end

---Show the unified diff inside a single scratch buffer (ft=diff), either in a
---split (`layout="split"`, default) or a floating window (`layout="float"`).
---@param origin_win integer
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@param opts? { layout?: "split"|"float", word_diff?: boolean, border?: string|table }
---@return integer|nil bufnr  The inline scratch buffer, or nil when nothing rendered
---@return integer|nil winid  The window it was opened in
---@return string|nil err  Set when there was a diff but no room for its window
function M.inline(origin_win, a_lines, b_lines, a_label, b_label, algorithm, ctxlen, opts)
  opts = opts or {}

  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    notify.error(err or "could not compute diff")
    return nil
  end
  if unified == "" then
    notify.info("No differences found")
    return nil
  end

  local lines = with_header(unified, a_label, b_label)
  local buf = scratch.create(lines, string.format("[Diff] %s -> %s", a_label, b_label), "diff")

  if opts.word_diff ~= false then
    apply_word_diff(buf, lines, algorithm)
  end

  if opts.layout == "float" then
    open_float(buf, #lines, opts.border)
    return buf, api.nvim_get_current_win()
  end

  if validate.win_valid(origin_win) then
    api.nvim_set_current_win(origin_win)
  end
  local win = split.open("split", buf)
  if not win then
    scratch.discard(buf)
    err = "could not open a window for the diff"
    notify.error(err)
    return nil, nil, err
  end
  return buf, win
end

---Echo the unified diff to the message area.
---
---Returns the reason when the diff could not be produced, and nil when it
---could. "No differences found" is nil: nothing was delivered, but nothing
---went wrong either, and a caller has to be able to tell those apart -- they
---need opposite handling. The three sibling text renderers below answer the
---same way, so `core.execute` can report all four identically.
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@return string|nil err
function M.prompt(a_lines, b_lines, a_label, b_label, algorithm, ctxlen)
  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    err = err or "could not compute diff"
    notify.error(err)
    return err
  end
  if unified == "" then
    notify.info("No differences found")
    return nil
  end
  api.nvim_echo(
    { { string.format("--- %s\n+++ %s\n", a_label, b_label) .. unified, "Normal" } },
    true,
    {}
  )
end

---Write the unified diff to a temp file and report its path.
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@return string|nil path  The file written; nil when nothing was
---@return string|nil err   Set only when it failed -- @see M.prompt
function M.file(a_lines, b_lines, a_label, b_label, algorithm, ctxlen)
  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    err = err or "could not compute diff"
    notify.error(err)
    return nil, err
  end
  if unified == "" then
    notify.info("No differences found")
    return nil, nil
  end
  local tmp = fn.tempname() .. ".diff"
  local ok = pcall(fn.writefile, nul_as_newline(with_header(unified, a_label, b_label)), tmp)
  if not ok then
    local msg = "could not write diff to: " .. tmp
    notify.error(msg)
    return nil, msg
  end
  notify.info(string.format("Diff written to: %s", tmp))
  return tmp, nil
end

---Copy the unified diff to the system clipboard register (+).
---@param a_lines string[]
---@param b_lines string[]
---@param a_label string
---@param b_label string
---@param algorithm string
---@param ctxlen integer
---@return string|nil err  @see M.prompt
function M.clipboard(a_lines, b_lines, a_label, b_label, algorithm, ctxlen)
  local unified, err = M.compute_unified(a_lines, b_lines, algorithm, ctxlen)
  if not unified then
    err = err or "could not compute diff"
    notify.error(err)
    return err
  end
  if unified == "" then
    notify.info("No differences found")
    return nil
  end
  local text = string.format("--- %s\n+++ %s\n", a_label, b_label) .. unified
  if text:find("\0", 1, true) then
    local lines = vim.split((text:gsub("\n$", "")), "\n", { plain = true })
    fn.setreg("+", nul_as_newline(lines), "V")
  else
    fn.setreg("+", text)
  end
  notify.info("Unified diff copied to clipboard")
  return nil
end

return M
