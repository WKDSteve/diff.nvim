---@module 'diff.core.resolve'
--- Resolve a target/source specifier to a flat list of lines.
---
--- Pure resolution layer: takes a specifier ("clipboard", a buffer number, or a
--- file path) and returns `(lines, err)`. Never notifies — callers decide how to
--- surface errors. Also parses the raw `key=value` argument string.

local fn = vim.fn
local expand_path = require("lib.nvim.cross.fs.expand_path")
local api = vim.api

local validate = require("diff.util.validate")

local M = {}

---Parse a raw argument string of the form `key=value key=value …`.
---Unknown keys are kept in the result so future options stay
---forward-compatible, but when `known` is given they are also listed in the
---second return value -- a misspelled key (`veiw=inline`) must not be
---indistinguishable from no key at all (ERR-10): the caller can warn instead
---of silently substituting a default for what looks like a typo.
---@param raw string
---@param known? string[]  Recognized keys for this call site; omit to skip the unknown-key check entirely
---@return table<string, string> kv
---@return string[] unknown  Keys present in `raw` but not in `known` (always empty when `known` is omitted)
function M.parse_args(raw, known)
  ---@type table<string, string>
  local out = {}
  ---@type string[]
  local unknown = {}
  if type(raw) ~= "string" then
    return out, unknown
  end
  ---@type table<string, boolean>|nil
  local known_set = nil
  if type(known) == "table" then
    known_set = {}
    for _, k in ipairs(known) do
      known_set[k] = true
    end
  end
  for key, value in raw:gmatch("(%a+)=([^%s]+)") do
    out[key] = value
    if known_set and not known_set[key] then
      unknown[#unknown + 1] = key
    end
  end
  return out, unknown
end

---The arguments of a run given as a table (`{ target = "a b.lua", view = "inline" }`) instead of
---the `key=value` string: the same keys, with the same unknown-key report, and a value is taken
---as it is. That is the point of the form: the string grammar ends a value at the first blank,
---so a path with one in it cannot be written there.
---
---A value is a non-empty string, or a number where a buffer number may stand (kept as its
---text, which is what the string form yields too). Anything else is no value: the first such
---key is named in `err` and the caller must not run on the rest.
---@param args table
---@param known? string[]  Recognized keys for this call site; omit to skip the unknown-key check entirely
---@return table<string, string> kv
---@return string[] unknown  Keys present in `args` but not in `known`, sorted (always empty when `known` is omitted)
---@return string|nil err
function M.args_from_table(args, known)
  ---@type table<string, string>
  local out = {}
  ---@type string[]
  local unknown = {}
  if type(args) ~= "table" then
    return out, unknown, nil
  end
  ---@type table<string, boolean>|nil
  local known_set = nil
  if type(known) == "table" then
    known_set = {}
    for _, k in ipairs(known) do
      known_set[k] = true
    end
  end
  ---@type string[]
  local bad = {}
  for key, value in pairs(args) do
    local name = tostring(key)
    if type(key) ~= "string" then
      bad[#bad + 1] = name
    elseif type(value) == "string" and value ~= "" then
      out[key] = value
    elseif
      type(value) == "number"
      and value == math.floor(value)
      and value ~= math.huge
      and value ~= -math.huge
    then
      out[key] = tostring(math.floor(value))
    else
      bad[#bad + 1] = name
    end
    if known_set and type(key) == "string" and not known_set[key] then
      unknown[#unknown + 1] = key
    end
  end
  table.sort(unknown)
  if #bad > 0 then
    table.sort(bad)
    return out,
      unknown,
      string.format(
        "arg %s must be a non-empty string (or a buffer number), given as a named key",
        bad[1]
      )
  end
  return out, unknown, nil
end

---@alias DiffNvim.Ending
---| "none"     # no line break after the last line
---| "unknown"  # the lines are no whole file (a clipboard, a range), so they end like the other side

---@type table<string[], DiffNvim.Ending>  Lists that end in another way than with a line break
local endings = setmetatable({}, { __mode = "k" })

---How `lines` ends; nil is the usual line break.
---@param lines string[]
---@return DiffNvim.Ending|nil
function M.ending(lines)
  return endings[lines]
end

---Record how `lines` ends and hand the list back.
---@param lines string[]
---@param ending DiffNvim.Ending|nil
---@return string[]
function M.set_ending(lines, ending)
  endings[lines] = ending
  return lines
end

---Whether the file at `path` stops without a line break. nil for one that has it, and for what
---cannot be read a second time (a pipe, a device).
---@param path string
---@param wide? boolean  UTF-16/32: the NUL bytes around the line break are not part of it
---@param mac? boolean   a CR ends a line too
---@return "none"|nil
local function file_ending(path, wide, mac)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" or stat.size == 0 then
    return nil
  end
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local tail = vim.uv.fs_read(fd, math.min(4, stat.size), math.max(0, stat.size - 4)) or ""
  vim.uv.fs_close(fd)
  if wide then
    tail = tail:gsub("%z", "")
  end
  local last = tail:sub(-1)
  if last == "\n" or (mac and last == "\r") or last == "" then
    return nil
  end
  return "none"
end

---How the file a buffer stands for ends.
---@param bufnr integer
---@return "none"|nil
local function buffer_ending(bufnr)
  local bo = vim.bo[bufnr]
  if bo.endofline then
    return nil
  end
  if bo.binary or not bo.fixendofline then
    return "none"
  end
  -- 'fixendofline' adds the break on :write and leaves 'endofline' off, so only the file says
  -- whether that has happened
  local name = api.nvim_buf_get_name(bufnr)
  if name == "" or bo.buftype ~= "" then
    return nil
  end
  local enc = bo.fileencoding
  local wide = enc:find("^utf%-?16") or enc:find("^utf%-?32") or enc:find("^ucs")
  return file_ending(name, wide ~= nil, bo.fileformat == "mac")
end

---A file's lines, in the shape a buffer's lines have.
---
---`readfile()` hands a NUL byte back as "\n" inside the line, and
---`nvim_buf_set_lines` refuses such a line with a Lua error, so a binary file
---(a PNG with `diff.image_compare = false`) failed `:Diff` with a stack trace
---instead of showing its bytes. `nvim_buf_get_lines` writes the same byte as
---"\0", and `vim.diff` joins lines with "\n", where the other spelling would
---also cut one line in two.
---@param path string
---@return string[]
function M.read_file(path)
  local lines = fn.readfile(path)
  for i, line in ipairs(lines) do
    if line:find("\n", 1, true) then
      lines[i] = (line:gsub("\n", "\0"))
    end
  end
  if #lines > 0 then
    M.set_ending(lines, file_ending(path))
  end
  return lines
end

---A buffer's lines from `first` to `last` (as `nvim_buf_get_lines` counts), as a file written from it has them.
---
---A buffer without a single line in it still answers `{ "" }`, like one that holds one blank line. `:write` tells
---them apart (0 bytes against a line break), and so does `wordcount()`.
---@param bufnr integer
---@param first integer
---@param last integer
---@return string[]
function M.buffer_lines(bufnr, first, last)
  local lines = api.nvim_buf_get_lines(bufnr, first, last, false)
  if #lines == 1 and lines[1] == "" and api.nvim_buf_line_count(bufnr) == 1 then
    local bytes = api.nvim_buf_call(bufnr, function()
      return fn.wordcount().bytes
    end)
    if bytes == 0 then
      return {}
    end
  end
  if last >= 0 and last < api.nvim_buf_line_count(bufnr) then
    return M.set_ending(lines, "unknown")
  end
  return M.set_ending(lines, buffer_ending(bufnr))
end

---Split raw text into diff lines, the way every other source in diff.nvim
---already produces them.
---
---A buffer's lines (`nvim_buf_get_lines`) and a file's (`readfile`) carry
---neither the line terminator nor a CR -- Neovim strips both and keeps the
---line ending in `'fileformat'` instead. Raw text does carry them: a
---clipboard register filled by a Windows application, a URL serving a
---CRLF file, `git show` in a repository with `core.autocrlf=true`. Left
---alone, a trailing "\r" makes two *identical* sides differ in every single
---line, and the empty element a trailing newline leaves behind shows up as
---one added blank line. Both render as a plausible diff rather than as a
---bug, which is the worst way for this to fail, so raw text is normalized
---to the same shape the other sources have.
---@param raw string
---@return string[]
function M.split_lines(raw)
  -- a buffer keeps a BOM in 'bomb', and readfile() drops it
  local text = raw:gsub("^\239\187\191", "")
  -- an empty file or response has no line at all
  if text == "" then
    return {}
  end
  local lines = vim.split(text, "\n", { plain = true })
  -- One scan to answer "is there anything to strip at all", rather than a
  -- per-line sub() on payloads that have none -- which is every source on
  -- Linux and macOS, and on Windows with core.autocrlf=input.
  if raw:find("\r", 1, true) then
    for i = 1, #lines do
      if lines[i]:sub(-1) == "\r" then
        lines[i] = lines[i]:sub(1, -2)
      end
    end
  end
  -- A trailing newline terminates the last line, it does not begin a new one.
  if #lines > 1 and lines[#lines] == "" then
    lines[#lines] = nil
  end
  if text:sub(-1) ~= "\n" then
    M.set_ending(lines, "none")
  end
  return lines
end

---Split a `git:<rev1>..<rev2>` range specifier into its two revisions.
---Not itself a git operation — pure string splitting, so it stays testable
---without a git executable and reusable anywhere a target= spec needs
---checking (currently just `core.init`'s `M.run`, which expands a matching
---target= into `source=git:<rev1> target=git:<rev2>`, bypassing whatever
---source= would otherwise resolve to). The first `..` is the split point,
---since a revision name could itself contain further dots (e.g. `v1.2.3`).
---@param spec any
---@return string|nil rev_a, string|nil rev_b  Both nil when `spec` isn't a git range
function M.split_git_range(spec)
  if type(spec) ~= "string" then
    return nil, nil
  end
  local rev_a, rev_b = spec:match("^git:(.-)%.%.(.+)$")
  -- after a ":" the dots belong to a path (`git:HEAD:a..b.txt`)
  if rev_a and rev_b and rev_a ~= "" and rev_b ~= "" and not rev_a:find(":", 1, true) then
    return rev_a, rev_b
  end
  return nil, nil
end

---Classify a specifier as a buffer number, the way every consumer of the
---specifier grammar must agree to classify it. Kept here, next to
---`resolve_lines` (its first consumer), so the rule lives in one place:
---`core.init`'s labelling and `stat_list_target` both have to reach the same
---verdict for the same string, or a side resolves as a buffer while labelling
---itself as a file path.
---@param spec any
---@return integer|nil bufnr  nil when `spec` is not a buffer number
function M.as_bufnr(spec)
  local as_num = tonumber(spec)
  if as_num == nil then
    return nil
  end
  return math.floor(as_num)
end

---The path a file specifier names. `~`, `$VAR`/`${VAR}` and `%VAR%` are expanded (expand_path,
---not fn.expand: SEC-34, a backtick span would run through &shell), unless `literal`: a value of
---the table form of run() is a path as it is, so a file whose name holds a dollar sign that is
---also a set variable is that file and not the one the variable names.
---@param spec string
---@param literal? boolean
---@return string
function M.spec_path(spec, literal)
  if literal then
    return spec
  end
  return expand_path(spec)
end

---Resolve a specifier to its content lines.
---@param spec string|integer  "clipboard", a file path, or a buffer number
---@param label string         "target"|"source" — used only in error text
---@param literal? boolean     a file path is taken as it is (@see spec_path)
---@return string[]|nil lines, string|nil err
function M.resolve_lines(spec, label, literal)
  -- clipboard ----------------------------------------------------------------
  if spec == "clipboard" then
    local raw = fn.getreg("+")
    if type(raw) ~= "string" or raw == "" then
      return nil, "clipboard is empty"
    end
    -- what was copied says nothing about how a file ends
    return M.set_ending(M.split_lines(raw), "unknown"), nil
  end

  -- buffer number ------------------------------------------------------------
  local bufnr = M.as_bufnr(spec)
  if bufnr ~= nil then
    if not validate.buf_valid(bufnr) then
      return nil, string.format("%s: buffer %d does not exist or is invalid", label, bufnr)
    end
    -- a buffer that was never shown (:badd, an argument list, a session) has no lines yet
    if not api.nvim_buf_is_loaded(bufnr) then
      pcall(fn.bufload, bufnr)
    end
    return M.buffer_lines(bufnr, 0, -1), nil
  end

  -- file path ----------------------------------------------------------------
  local path = M.spec_path(tostring(spec), literal)
  if fn.filereadable(path) ~= 1 then
    return nil, string.format("%s: file not readable: %s", label, path)
  end
  return M.read_file(path), nil
end

return M
