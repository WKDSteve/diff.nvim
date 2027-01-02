---@module 'diff.core.history'
--- File history: list the commits that touched a file, and diff any one of
--- them against its parent.
---
--- The "missing half" diffview offered and diff.nvim did not: side-by-side
--- diffing against a single revision (`core.git`, `core.init`) already covers
--- "show me this file at git:HEAD", but not "show me every revision this file
--- went through, and let me pick one". `M.log` walks that history with
--- `git log --follow --name-status`, which also hands back the path a rename
--- gave the file at each point -- so `M.diff_entry` can diff the right two
--- paths across a rename, not just the current one. The actual diffing is not
--- new code: it reuses `core.execute` with two `git:<rev>:<path>` targets
--- (`core.git`'s explicit-path spec), the same renderer every other :Diff
--- view/output combination already goes through.

local api = vim.api

local lib_git = require("lib.nvim.git")
local git = require("diff.core.git")
local notify = require("diff.util.notify")

local M = {}

-- Field/record separators for `git log`'s custom --pretty=format:. Neither
-- byte occurs in a commit hash, a short date, an author name, or a subject
-- line in practice, and unlike a printable delimiter (","," "|") there is no
-- real value to escape against.
local RS = "\1"
local FS = "\31"

local ESCAPES = { t = "\t", n = "\n", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v" }

---git puts a path with a quote, a backslash or a control character between quotes, `core.quotePath`
---or not: `"q\"t.md"`.
---@param path string|nil
---@return string|nil
local function unquote(path)
  local inner = path and path:match('^"(.*)"$')
  if not inner then
    return path
  end
  return (
    inner:gsub("\\(.)([0-7]?[0-7]?)", function(c, rest)
      if c:match("[0-7]") and #rest == 2 then
        return string.char(tonumber(c .. rest, 8))
      end
      return (ESCAPES[c] or c) .. rest
    end)
  )
end

---Parse `git log --name-status --pretty=format:"<RS><H><FS><h><FS><ad><FS><an><FS><s>"`
---output into entries. Pure string work, kept separate from `M.log` so it is
---testable without a git executable.
---
---Each block's body lists the changed paths under the log's own pathspec
---restriction -- normally exactly one line. A plain change ("M path", "A
---path", ...) has one field after the status letter; a rename/copy ("R100
---old<TAB>new") has two, and `path` is the new one (the name the file had
---*at this commit*) while `parent_path` is the old one (the name it had *at
---the parent*, i.e. what the diff's source side must ask for). A merge
---commit's diff is omitted by git log's own defaults (no body line at all),
---so both come back nil here -- `M.log` fills them in with the pathspec that
---found the commit in the first place, the only path guaranteed correct for
---an entry with no body line to read one from.
---@param raw string
---@return DiffNvim.HistoryEntry[]
function M.parse(raw)
  local entries = {}
  if type(raw) ~= "string" or raw == "" then
    return entries
  end

  for block in (raw .. RS):gmatch("(.-)" .. RS) do
    if block ~= "" then
      local nl = block:find("\n", 1, true)
      local header = nl and block:sub(1, nl - 1) or block
      local body = nl and block:sub(nl + 1) or ""

      local sha, short, date, author, subject =
        header:match("^([^\31]*)\31([^\31]*)\31([^\31]*)\31([^\31]*)\31(.*)$")

      if sha and sha ~= "" then
        local path, parent_path = nil, nil
        for line in body:gmatch("[^\n]+") do
          local trimmed = vim.trim(line)
          if trimmed ~= "" then
            local status, rest = trimmed:match("^(%u%d*)%s+(.*)$")
            if status then
              if status:sub(1, 1) == "R" or status:sub(1, 1) == "C" then
                local old, new = rest:match("^(.-)\t(.+)$")
                parent_path = unquote(old)
                path = unquote(new)
              else
                path = unquote(rest)
              end
            end
          end
        end
        entries[#entries + 1] = {
          sha = sha,
          short = short,
          date = date,
          author = author,
          subject = subject,
          path = path,
          parent_path = parent_path or path,
        }
      end
    end
  end
  return entries
end

---List the commits that touched `bufname`'s file, newest first (git log's
---own order) -- asynchronous, since `git log` is a subprocess (same reasoning
---as `core.git.resolve`).
---@param bufname string  A path -- need not be an open buffer's name
---@param max_entries integer  `--max-count`, caps how many commits are walked
---@param cb fun(entries: DiffNvim.HistoryEntry[]|nil, err: string|nil): nil
---@return nil
function M.log(bufname, max_entries, cb)
  if type(vim.system) ~= "function" then
    return cb(nil, "file history requires Neovim 0.10+ (vim.system)")
  end
  if not require("lib.nvim.cross.executable").installed("git") then
    return cb(nil, "git executable not found on PATH")
  end
  if type(bufname) ~= "string" or bufname == "" then
    return cb(nil, "file history needs a file path")
  end

  local abspath, root = git.locate(bufname)
  if not root then
    return cb(nil, "not inside a git repository")
  end
  local rel = git.relative(abspath, root)
  if not rel then
    return cb(nil, "file is outside the git repo root")
  end

  local fmt = RS .. "%H" .. FS .. "%h" .. FS .. "%ad" .. FS .. "%an" .. FS .. "%s"
  local args = {
    -- Without this, git quotes any path containing a non-ASCII byte as a
    -- double-quoted, backslash-octal-escaped string ("m\303\274ller.lua"
    -- for "müller.lua") in --name-status output. M.parse doesn't undo that
    -- quoting, so the escaped literal -- quote marks, backslashes and all --
    -- would end up as entry.path/parent_path and get embedded verbatim in
    -- the git:<sha>:<path> spec M.diff_entry builds, which then can't
    -- resolve: "git show" wants the real path, not its quoted display form.
    "-c",
    "core.quotePath=false",
    -- `[1].txt` is a name, not a pattern that means `1.txt`
    "--literal-pathspecs",
    "log",
    "--follow",
    "--name-status",
    "--date=short",
    "--max-count=" .. tostring(max_entries),
    "--pretty=format:" .. fmt,
    "--",
    rel,
  }

  -- through lib.nvim.git: the repository's own configuration then starts no program (`log.showSignature`
  -- with a `gpg.program`)
  local ok = pcall(lib_git.run_async, args, { dir = root }, function(res)
    if not res.ok then
      local why = vim.trim(res.stderr or "")
      return cb(nil, why ~= "" and why or "git log failed")
    end

    local entries = M.parse(res.stdout or "")
    -- A merge commit's entry has no body line to parse a path from (see
    -- M.parse) -- fall back to the pathspec that found it in the first
    -- place, the only path guaranteed to be correct for that one entry.
    for _, entry in ipairs(entries) do
      entry.path = entry.path or rel
      entry.parent_path = entry.parent_path or rel
    end

    if #entries == 0 then
      return cb(nil, "no history found for this file")
    end
    cb(entries, nil)
  end)
  if not ok then
    cb(nil, "git invocation failed")
  end
end

---Diff one history entry against its parent, through the exact same pipeline
---(`core.execute`) every other :Diff view/output combination uses -- the only
---new part is naming the two sides as `git:<sha>:<path>` (see
---`core.git.resolve`'s explicit-path spec).
---
---A root commit (no parent) fails here the same way `:Diff target=git:<rev
---with-no-parent>` always has: `git show <sha>^:...` reports an invalid
---revision, surfaced through the ordinary error path. Diffing a root commit
---against an empty tree is not built -- a rare enough case (the *first*
---commit of a file's whole history) that the plain error was judged not
---worth a second, empty-source code path.
---@param entry DiffNvim.HistoryEntry
---@param ctx DiffNvim.Context
---@param opts { view: DiffNvim.View, output: DiffNvim.Output }
---@param on_done? DiffNvim.RunOpts.OnDone
---@return nil
function M.diff_entry(entry, ctx, opts, on_done)
  require("diff.core").execute({
    target = "git:" .. entry.sha .. ":" .. entry.path,
    source = "git:" .. entry.sha .. "^:" .. entry.parent_path,
    view = opts.view,
    output = opts.output,
  }, ctx, on_done)
end

---One picker-list line per entry: short hash, date, author, subject.
---
---The author column is padded to a fixed width by hand rather than through
---`string.format`'s own `%-15s`, which pads to a *byte* count -- correct for
---an ASCII name, but too short for one with any multi-byte UTF-8 character
---(every byte past the first counts against the 15 even though it takes up
---no extra column), so a merely non-ASCII author name throws off every
---column after it, one row at a time.
---@internal
---@param entry DiffNvim.HistoryEntry
---@return string
local function format_entry(entry)
  local author = entry.author or ""
  local pad = math.max(0, 15 - vim.fn.strdisplaywidth(author))
  return string.format(
    "%s  %s  %s%s  %s",
    entry.short,
    entry.date,
    author,
    string.rep(" ", pad),
    entry.subject
  )
end

---Parse `raw_args` (`[path] [view=…] [output=…]`) and run the interactive
---file-history workflow: list commits touching the file, let the user pick
---one, then diff it against its parent.
---@param raw_args string
---@param run_opts? DiffNvim.RunOpts
---@return nil
function M.run(raw_args, run_opts)
  local core = require("diff.core")
  local config = require("diff.config")
  local resolve = require("diff.core.resolve")

  -- One guard for every on_done call site in this whole function --
  -- including the one four levels of callback deep, past the picker -- not
  -- a separate one per branch. `core/init.lua`'s `reporters()` exists for
  -- exactly this reason (see its own doc comment): a picker backend that
  -- invokes its choice callback twice must still only ever produce one
  -- on_done call, and that only holds if every branch shares the same
  -- "fired" flag. The last call below hands this same `once` on into
  -- `M.diff_entry` -> `core.execute` (which wraps it in *another* guard of
  -- its own) rather than the raw `run_opts.on_done` -- two independently-
  -- guarded call sites would each let the other's single call through.
  local run_on_done = type(run_opts) == "table" and run_opts.on_done or nil
  local done_fired = false
  local function once(result, err)
    if done_fired then
      return
    end
    done_fired = true
    if type(run_on_done) == "function" then
      local ok, caller_err = pcall(run_on_done, result, err)
      if not ok then
        notify.error("on_done failed: " .. tostring(caller_err))
      end
    end
  end
  local function fail(err)
    once(nil, err)
  end

  local cfg = config.get().diff
  local kv, unknown_kv = resolve.parse_args(type(raw_args) == "string" and raw_args or "", {
    "view",
    "output",
  })
  if #unknown_kv > 0 then
    notify.warn(
      string.format(
        "Unknown arg key(s): %s -- ignoring (accepted: view, output)",
        table.concat(unknown_kv, ", ")
      )
    )
  end

  local validate = require("diff.util.validate")
  local valid_views, valid_outputs = core.valid_lists()

  local view = kv.view or cfg.default_view
  if not validate.is_one_of(view, valid_views) then
    local err = string.format("Unknown view=%q  (valid: %s)", view, table.concat(valid_views, ", "))
    notify.error(err)
    fail(err)
    return
  end

  local output = kv.output or cfg.default_output
  if not validate.is_one_of(output, valid_outputs) then
    local err =
      string.format("Unknown output=%q  (valid: %s)", output, table.concat(valid_outputs, ", "))
    notify.error(err)
    fail(err)
    return
  end

  -- in a pane of an open diff: the file that diff was started from
  local origin_win, source_bufnr =
    require("diff.core.session").original(api.nvim_get_current_win(), api.nvim_get_current_buf())

  -- Whatever is left after stripping every recognized key=value TOKEN is the
  -- optional path positional. Unlike a blanket "%a+=[^%s]+" gsub (which
  -- matches that shape anywhere in the string, not just a whole token -- a
  -- path like "src/a=b.lua" loses everything from its embedded "a=b.lua"
  -- onward, silently turning into the directory "src/"), this only drops
  -- whole tokens that spell exactly "view=…" or "output=…" -- the two keys
  -- this command actually accepts -- so a path survives unless a whole
  -- argument literally IS one of those two tokens. A bare filename that
  -- merely *looks* like a key=value pair (e.g. "config=prod.lua") survives
  -- too, since "config" isn't a key this command recognizes.
  local path_words = {}
  for _, word in ipairs(vim.split(vim.trim(raw_args or ""), "%s+", { trimempty = true })) do
    if not (word:match("^view=[^%s]+$") or word:match("^output=[^%s]+$")) then
      path_words[#path_words + 1] = word
    end
  end
  local path = table.concat(path_words, " ")
  -- A word of the command line, not yet the name: <Tab> writes a blank as `\ `, and `~` and
  -- `$VAR` stand for folders. A file that is there as typed is taken as it is.
  if path ~= "" and vim.fn.filereadable(path) ~= 1 then
    path = resolve.spec_path((path:gsub("\\([ \t])", "%1")))
  end
  local bufname = (path ~= "") and path or api.nvim_buf_get_name(source_bufnr)

  -- ctx.anchor carries this same `bufname` into every later git:<rev>:<path>
  -- resolution (via M.diff_entry -> core.execute -> git.resolve), so the
  -- repo-root lookup for a picked commit's diff always uses the same anchor
  -- M.log already used to list its commits -- not source_bufnr's name. Those
  -- two can disagree: source_bufnr is whatever buffer was current when
  -- :DiffHistory ran, which may be unnamed (an empty scratch buffer has no
  -- name for git.resolve to anchor on at all) or may simply belong to a
  -- different git repository than the file `bufname` names (two repos open
  -- in one session). Without this, M.log's listing step would succeed --
  -- it never touches source_bufnr -- while every picker selection afterward
  -- failed or silently ran `-C` against the wrong repository.
  local ctx = {
    source_bufnr = source_bufnr,
    origin_win = origin_win,
    range = nil,
    anchor = bufname,
  }

  M.log(bufname, cfg.history_max_entries, function(entries, err)
    if not entries then
      err = err or "could not list file history"
      notify.error(err)
      fail(err)
      return
    end

    -- Looked up by label text rather than relied on via the picker's `idx`
    -- return: pickers_bridge documents that its adapter can hand back a
    -- matched item with a nil index (an item it could not find its own
    -- position for), and run_buffers (core/init.lua) already established
    -- this by-label pattern for exactly that reason.
    local items, by_label = {}, {}
    for i, entry in ipairs(entries) do
      local label = format_entry(entry)
      items[i] = label
      by_label[label] = entry
    end

    core.select_fn()(items, { prompt = "File history:" }, function(choice)
      local entry = choice and by_label[choice]
      if not entry then
        notify.info("Diff cancelled")
        fail("Diff cancelled")
        return
      end
      M.diff_entry(entry, ctx, {
        view = view --[[@as DiffNvim.View]],
        output = output --[[@as DiffNvim.Output]],
      }, once)
    end)
  end)
end

return M
