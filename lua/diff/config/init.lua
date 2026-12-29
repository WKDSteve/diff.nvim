---@module 'diff.config'
--- Runtime configuration store for diff.nvim.
---
--- Merges user options over the immutable DEFAULTS and exposes the active
--- config via `get()`. Keeps no global state — the active table is module-local.

local levenshtein = require("lib.lua.strings.distance").levenshtein

local DEFAULTS = require("diff.config.DEFAULTS")

local M = {}

---@internal
---@param v any
---@return boolean
local function is_boolean(v)
  return type(v) == "boolean"
end

---@internal
---@param v any
---@return boolean
local function is_table(v)
  return type(v) == "table"
end

---@internal
---@param v any
---@return boolean
local function is_nonneg_int(v)
  return type(v) == "number" and v >= 0 and v == math.floor(v)
end

---@internal
---@param v any
---@return boolean
local function is_pos_int(v)
  return type(v) == "number" and v > 0 and v == math.floor(v)
end

---@internal
---A border of the shape `nvim_open_win` takes: a style name this Neovim knows
---(it completes them for 'winborder', "bold" is newer than the others), or a
---list of 1, 2, 4 or 8 pieces, each a character or `{ char, hl_group }`. A
---character is empty or one cell wide, and a corner is only empty next to an
---empty edge: `nvim_open_win` raises on anything else, after `setup()`.
---@param v any
---@return boolean
local function is_border(v)
  if type(v) == "string" then
    return v == ""
      or vim.list_contains({ "none", "single", "double", "rounded", "solid", "shadow" }, v)
      or vim.list_contains(vim.fn.getcompletion("set winborder=", "cmdline"), v)
  end
  if type(v) ~= "table" or not vim.islist(v) or not vim.list_contains({ 1, 2, 4, 8 }, #v) then
    return false
  end
  local chars = {}
  for i, piece in ipairs(v) do
    local char, hl = piece, nil
    if type(piece) == "table" then
      if not vim.islist(piece) or #piece > 2 then
        return false
      end
      char, hl = piece[1], piece[2]
    end
    if type(char) ~= "string" or vim.api.nvim_strwidth(char) > 1 then
      return false
    end
    if hl ~= nil and type(hl) ~= "string" and not (type(hl) == "number" and hl % 1 == 0) then
      return false
    end
    chars[i] = char
  end
  -- The pieces repeat round the frame from the top-left corner: 1, 3, 5 and 7 are the corners.
  local function at(i)
    return chars[(i - 1) % #chars + 1]
  end
  for corner = 1, 7, 2 do
    if at(corner) == "" and at(corner + 7) ~= "" and at(corner + 1) ~= "" then
      return false
    end
  end
  return true
end

---@internal
---A user-command name nvim accepts: an ASCII capital, then ASCII letters and
---digits (no underscore, no dash, no space). Anything else makes
---`nvim_create_user_command` raise (E182), and the name is read during
---`bindings.register()`, long after `diff.setup()` latched its once-only
---guard -- so a bad one would leave the plugin without commands for the rest
---of the session.
---@param v any
---@return boolean
local function is_command_name(v)
  return type(v) == "string" and v:match("^[A-Z][A-Za-z0-9]*$") ~= nil
end

---A validated leaf: `value` merges only when `ok(value)` holds, else the
---issue names `expect` and the key is dropped so the default underneath
---applies (ERR-22).
---
---A `@class`, not an `@alias ... { ok: fun(v): boolean, expect: string }`
---(LLS-11): `fun(v: any): boolean` has an explicit return type, so an inline
---table type reads everything up to the closing `}` as that `fun`'s return
---list. LuaLS was resolving this as `fun(v: any): (boolean, expect: string)`
----- a two-return function with no `expect` field at all -- which surfaced as
---a real param-type-mismatch at every `KNOWN` leaf below.
---@class DiffNvim.Config.Check
---@field ok fun(v: any): boolean
---@field expect string

---Schema for `setup()`'s top-level and one-level-nested keys.
---  - `true`                        accept any value at that leaf, unchecked
---  - `DiffNvim.Config.Check`       accept only a value `ok()` approves
---  - `table<string, ...>`          nested table, validated recursively
---`keymaps` is a dynamic name->value map checked by its own consumer
---(`bindings/keymaps.lua`'s "Unknown keymaps.*" warning), so it accepts any
---sub-key here. It must be a table: `setup()` turns a boolean into one before
---validating, and a scalar left over (a number, a function, a string) would
---replace the whole default group in the deep merge and break every reader.
---`commands` is the opposite: a fixed set of seven names, each of which must
---be a name nvim accepts for a user command (see `is_command_name`), so a
---typo in a key is reported like any other unknown option and a scalar given
---for the whole group is dropped for the same reason as above.
---@alias DiffNvim.Config.Schema true|DiffNvim.Config.Check|table<string, DiffNvim.Config.Schema>

---@type DiffNvim.Config.Check
local COMMAND_NAME = {
  ok = is_command_name,
  expect = "a command name (a capital letter, then letters and digits)",
}

---@type table<string, DiffNvim.Config.Schema>
local KNOWN = {
  features = {
    diff = { ok = is_boolean, expect = "a boolean" },
    diff_origin = { ok = is_boolean, expect = "a boolean" },
    diff_exit = { ok = is_boolean, expect = "a boolean" },
    diff_history = { ok = is_boolean, expect = "a boolean" },
    diffopt_profile = { ok = is_boolean, expect = "a boolean" },
    gitsigns_peek = { ok = is_boolean, expect = "a boolean" },
  },
  diff = {
    -- Kept in sync by hand with VALID_VIEWS/VALID_OUTPUTS in core/init.lua
    -- (and usrcmds.lua's own VALUE_LISTS) -- core/init.lua requires
    -- diff.config already, so requiring core back here to share the list
    -- would be circular.
    default_view = {
      ok = function(v)
        return v == "vsplit" or v == "split" or v == "inline" or v == "tab" or v == "float"
      end,
      expect = "one of vsplit, split, inline, tab, float",
    },
    default_output = {
      ok = function(v)
        return v == "buffer" or v == "prompt" or v == "file" or v == "clipboard" or v == "stat"
      end,
      expect = "one of buffer, prompt, file, clipboard, stat",
    },
    -- default_source is deliberately unchecked: it accepts "current",
    -- "clipboard", "ask", "git:<rev>", "http(s)://…", a path, or a bufnr --
    -- not a closed enum (see core/init.lua's run(), which only validates a
    -- typed source= the same way, never this default).
    default_source = true,
    default_orig_view = {
      ok = function(v)
        return v == "vsplit" or v == "split"
      end,
      expect = 'one of "vsplit", "split"',
    },
    -- Applied through a guarded pcall at setup() (bindings/init.lua) and
    -- checked against the live profile registry there, with its own name in
    -- the error -- re-validating the name here would just duplicate that.
    diffopt_profile = true,
    algorithm = {
      ok = function(v)
        return v == "myers" or v == "minimal" or v == "patience" or v == "histogram"
      end,
      expect = "one of myers, minimal, patience, histogram",
    },
    ctxlen = { ok = is_nonneg_int, expect = "a non-negative integer" },
    word_diff = { ok = is_boolean, expect = "a boolean" },
    border = {
      ok = is_border,
      expect = "a border style name or a list of 1, 2, 4 or 8 border pieces",
    },
    url_timeout_ms = { ok = is_pos_int, expect = "a positive integer" },
    url_max_bytes = { ok = is_pos_int, expect = "a positive integer" },
    image_compare = { ok = is_boolean, expect = "a boolean" },
    stat_list = {
      ok = function(v)
        return v == "off" or v == "qf" or v == "loc"
      end,
      expect = 'one of "off", "qf", "loc"',
    },
    stat_list_mode = {
      ok = function(v)
        return v == "add" or v == "replace"
      end,
      expect = 'one of "add", "replace"',
    },
    directory_max_files = { ok = is_pos_int, expect = "a positive integer" },
    history_max_entries = { ok = is_pos_int, expect = "a positive integer" },
  },
  keymaps = { ok = is_table, expect = "a table or boolean" },
  exit = {
    key = true,
    scope = {
      ok = function(v)
        return v == "buffer" or v == "global" or v == false
      end,
      expect = '"buffer", "global", or false',
    },
    native_diffthis = { ok = is_boolean, expect = "a boolean" },
  },
  commands = {
    diff = COMMAND_NAME,
    diff_clear = COMMAND_NAME,
    diff_buffers = COMMAND_NAME,
    diff_orig = COMMAND_NAME,
    diff_history = COMMAND_NAME,
    diff_exit = COMMAND_NAME,
    diff_profile = COMMAND_NAME,
  },
  select_fn = true,
  use_pickers_nvim = { ok = is_boolean, expect = "a boolean" },
  tree = {
    ok = function(v)
      if type(v) == "boolean" then
        return true
      end
      if type(v) ~= "table" then
        return false
      end
      for name in pairs(v) do
        if name ~= "key" then
          return false
        end
      end
      local key = v.key
      if key == nil or key == false then
        return true
      elseif type(key) == "string" then
        return key ~= ""
      elseif type(key) == "table" and vim.islist(key) and #key > 0 then
        for _, lhs in ipairs(key) do
          if type(lhs) ~= "string" or lhs == "" then
            return false
          end
        end
        return true
      end
      return false
    end,
    expect = "a boolean or { key = <lhs> | { <lhs>, ... } | false }",
  },
}

---@internal
---`key` with the nearest sibling in `known` as a hint, when there is a
---plausible one (edit distance <= 3) — catches the everyday typo
---(`diff_orgin` for `diff_origin`) without claiming a match for a key that
---is not actually related.
---@param key any
---@param known table<string, any>
---@param prefix string dotted path so far, e.g. "diff."
---@return string
local function describe_unknown(key, known, prefix)
  local name = tostring(key)
  local best, best_distance = nil, nil
  for candidate in pairs(known) do
    local d = levenshtein(name, candidate)
    if d <= 3 and (best_distance == nil or d < best_distance) then
      best, best_distance = candidate, d
    end
  end
  if best then
    return ("unknown option '%s%s' (did you mean '%s%s'?)"):format(prefix, name, prefix, best)
  end
  return ("unknown option '%s%s'"):format(prefix, name)
end

---Validate `opts` against `KNOWN` before the merge.
---
---ERR-50: an unrecognized key — almost always a typo in a nested option —
---would otherwise vanish silently into the default, with the plugin behaving
---as if it had never been set at all. ERR-22: a recognized key whose value
---fails its check (e.g. a typo'd `diff.algorithm`) is dropped the same way,
---so the default underneath takes over instead of the bad value reaching
---every consumer unchecked. Recurses into a nested table; a value given
---where a nested table is expected is dropped too, so a wrong shape falls
---back to the default rather than reaching `vim.tbl_deep_extend` as-is.
---
---Does not mutate `opts` — a rejected entry is left out of the returned copy
---rather than stripped from the caller's own table.
---@internal
---@param opts table
---@param schema table<string, DiffNvim.Config.Schema>
---@param prefix string
---@return table clean
---@return string[] found_issues
local function sanitize(opts, schema, prefix)
  local clean, found_issues = {}, {}
  for key, value in pairs(opts) do
    local expected = schema[key]
    if expected == nil then
      found_issues[#found_issues + 1] = describe_unknown(key, schema, prefix)
    elseif expected == true then
      clean[key] = value
    elseif type(expected) == "table" and expected.ok ~= nil then
      if expected.ok(value) then
        clean[key] = value
      else
        found_issues[#found_issues + 1] = ("option '%s%s' must be %s, got %s -- using the default"):format(
          prefix,
          tostring(key),
          expected.expect,
          vim.inspect(value)
        )
      end
    elseif type(value) ~= "table" then
      found_issues[#found_issues + 1] = ("option '%s%s' must be a table, got %s -- using the default"):format(
        prefix,
        tostring(key),
        type(value)
      )
    else
      local sub_clean, sub_issues = sanitize(value, expected, prefix .. tostring(key) .. ".")
      clean[key] = sub_clean
      vim.list_extend(found_issues, sub_issues)
    end
  end
  return clean, found_issues
end

--- To the schema that `lib.lua.config` infers from `DEFAULTS`, the sections and
--- values `KNOWN` checks with its own predicates are open: it does not second-guess
--- a value `KNOWN` has already accepted (`select_fn` is nil by default, `keymaps`
--- takes a table or a boolean). Unknown top-level keys are still caught there.
local ANY = "boolean|number|string|table|function"
---@type table<string, string|table>
local SCHEMA = {}
for key, spec in pairs(KNOWN) do
  if type(spec) == "table" and spec.ok == nil then
    SCHEMA[key] = { "table" }
  else
    SCHEMA[key] = ANY
  end
end

local cfg = require("lib.lua.config").new(DEFAULTS, {
  name = "diff",
  schema = SCHEMA,
  normalize = function(opts, issues)
    -- REL-20: `keymaps = false` is the agreed spelling of `{ enable = false }`
    -- (`true` -> `{}`); the shared helper owns the shape.
    if type(opts.keymaps) == "boolean" then
      opts.keymaps = require("lib.nvim.normalize").normalize_switch_group(opts.keymaps)
    end
    -- The checks of KNOWN, before the merge: a wrong value is dropped so the built-in
    -- default underneath applies. `opts` is a private copy, so it is rewritten in place.
    local clean, found_issues = sanitize(opts, KNOWN, "")
    for key in pairs(opts) do
      opts[key] = nil
    end
    for key, value in pairs(clean) do
      opts[key] = value
    end
    vim.list_extend(issues, found_issues)
  end,
  resolve = function(current)
    -- Keymaps off means off: the exit key is a keymap too, so it is not bound
    -- either (`:DiffExit` keeps working).
    if type(current.keymaps) == "table" and current.keymaps.enable == false then
      current.exit.scope = false
    end
  end,
})

---Whatever the last `setup()` call rejected (unknown option, wrong type,
---invalid value) — one message per issue, empty when everything validated.
---For `:checkhealth diff`.
---@return string[]
function M.issues()
  return cfg.issues()
end

---Set the options over the defaults and store the result. Every call starts
---from `DEFAULTS`. `opts` is validated first (ERR-50, ERR-22): an unknown key or
---an invalid-for-its-kind value is dropped so the built-in default is what
---actually takes effect, and every issue is kept for `:checkhealth` (see
---`M.issues()`).
---@param user_opts? DiffNvim.Opts
---@return DiffNvim.Config
function M.setup(user_opts)
  cfg.setup(type(user_opts) == "table" and user_opts or nil)
  return cfg.get()
end

---Return the active configuration, falling back to defaults if `setup` was
---never called.
---@return DiffNvim.Config
function M.get()
  return cfg.get()
end

return M
