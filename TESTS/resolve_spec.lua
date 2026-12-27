-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/resolve_spec.lua — core.resolve: parse_args + resolve_lines.

return function(H)
  local eq, ok = H.eq, H.ok
  local resolve = require("diff.core.resolve")

  -- target=clipboard writes "+": that is testing.nvim's in-memory provider, never the system clipboard
  eq(
    vim.g.clipboard and vim.g.clipboard.name,
    "testing-fake-clipboard",
    "+ is testing.nvim's fake clipboard"
  )

  -- parse_args -----------------------------------------------------------
  local kv = resolve.parse_args("target=clipboard view=inline output=prompt")
  eq(kv.target, "clipboard", "parse target")
  eq(kv.view, "inline", "parse view")
  eq(kv.output, "prompt", "parse output")

  -- Parenthesized to truncate to the first return value only -- parse_args
  -- now returns two, and next()'s second positional arg must be a key
  -- already in the table, not the second return value passed straight through.
  eq(next((resolve.parse_args(""))), nil, "empty args parse to empty table")
  ---@diagnostic disable-next-line: param-type-mismatch
  eq(next((resolve.parse_args(nil))), nil, "non-string args parse to empty table")

  -- parse_args: unknown-key reporting (ERR-10) ------------------------------
  -- A misspelled key must not read the same as no key at all: it still lands
  -- in the returned table (forward-compatible), but is also named in the
  -- second return value so a caller can warn instead of staying silent.
  do
    local kv2, unknown = resolve.parse_args("veiw=inline target=x", { "target", "view", "output" })
    eq(kv2.veiw, "inline", "an unrecognized key is still kept in the table")
    eq(#unknown, 1, "exactly one key was not recognized")
    eq(unknown[1], "veiw", "the unrecognized key is named")

    local _, none_unknown =
      resolve.parse_args("target=x view=inline", { "target", "view", "output" })
    eq(#none_unknown, 0, "no unknown keys when every key is recognized")

    local _, skipped = resolve.parse_args("target=x", nil)
    eq(#skipped, 0, "omitting `known` skips the check entirely")
  end

  -- resolve_lines: clipboard ----------------------------------------------
  local saved = vim.fn.getreg("+")
  vim.fn.setreg("+", "a\nb\nc")
  local lines, err = resolve.resolve_lines("clipboard", "target")
  ok(err == nil, "clipboard resolve has no error")
  eq(#lines, 3, "clipboard splits into 3 lines")
  eq(lines[2], "b", "clipboard line content")

  vim.fn.setreg("+", "")
  local empty_lines, empty_err = resolve.resolve_lines("clipboard", "target")
  eq(empty_lines, nil, "empty clipboard resolves to nil")
  ok(empty_err ~= nil, "empty clipboard reports an error")
  vim.fn.setreg("+", saved)

  -- resolve_lines: buffer number -------------------------------------------
  local buf = H.scratch()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "x", "y" })
  local buf_lines = resolve.resolve_lines(tostring(buf), "source")
  eq(#buf_lines, 2, "buffer resolve line count")
  eq(buf_lines[1], "x", "buffer resolve line content")

  local bad_lines, bad_err = resolve.resolve_lines("999999", "source")
  eq(bad_lines, nil, "invalid buffer resolves to nil")
  ok(bad_err ~= nil, "invalid buffer reports an error")

  -- resolve_lines: unreadable file ------------------------------------------
  local file_lines, file_err = resolve.resolve_lines("/does/not/exist.lua", "target")
  eq(file_lines, nil, "unreadable file resolves to nil")
  ok(file_err ~= nil, "unreadable file reports an error")

  -- split_git_range --------------------------------------------------------
  local rev_a, rev_b = resolve.split_git_range("git:HEAD~3..HEAD")
  eq(rev_a, "HEAD~3", "split_git_range: first revision")
  eq(rev_b, "HEAD", "split_git_range: second revision")

  local sha_a, sha_b = resolve.split_git_range("git:abc123..def456")
  eq(sha_a, "abc123", "split_git_range: sha revisions (a)")
  eq(sha_b, "def456", "split_git_range: sha revisions (b)")

  -- a tag containing a literal dot: split point is the FIRST "..", so the
  -- dot inside "v1.2.3" never gets mistaken for it.
  local tag_a, tag_b = resolve.split_git_range("git:v1.2.3..HEAD")
  eq(tag_a, "v1.2.3", "split_git_range: dotted revision name preserved")
  eq(tag_b, "HEAD", "split_git_range: second revision after a dotted name")

  local no_a, no_b = resolve.split_git_range("git:HEAD")
  eq(no_a, nil, "split_git_range: plain git:<rev> is not a range (a)")
  eq(no_b, nil, "split_git_range: plain git:<rev> is not a range (b)")

  local nonstr_a = resolve.split_git_range(nil)
  eq(nonstr_a, nil, "split_git_range: non-string input is not a range")

  local empty_a = resolve.split_git_range("git:..HEAD")
  eq(empty_a, nil, "split_git_range: empty first revision is not a range")

  -- split_lines ------------------------------------------------------------
  -- Raw text (a clipboard register, a fetched URL, `git show`) is the only
  -- kind of source that carries line terminators and CRs; buffers and
  -- readfile() strip both. Left alone, a CRLF side makes two identical sides
  -- differ in every line and a trailing newline adds a phantom blank line --
  -- each of which renders as a believable diff rather than as a bug.
  eq(
    table.concat(resolve.split_lines("one\r\ntwo\r\n"), "|"),
    "one|two",
    "split_lines: CRLF text matches what a buffer/readfile would give"
  )
  eq(
    table.concat(resolve.split_lines("one\ntwo\n"), "|"),
    "one|two",
    "split_lines: a trailing newline terminates the last line"
  )
  eq(
    table.concat(resolve.split_lines("one\ntwo"), "|"),
    "one|two",
    "split_lines: content without a trailing newline is unchanged"
  )
  eq(#resolve.split_lines("a\n\n"), 2, "split_lines: a genuinely blank final line is kept")
  eq(#resolve.split_lines(""), 0, "split_lines: empty input has no line")
  eq(#resolve.split_lines("\n"), 1, "split_lines: a line break alone is one blank line")
  eq(
    table.concat(resolve.split_lines("mid\rdle\nx"), "|"),
    "mid\rdle|x",
    "split_lines: a CR inside a line is left alone, only a trailing one goes"
  )

  -- clipboard goes through it, which is where this actually bit ------------
  vim.fn.setreg("+", "alpha\r\nbeta\r\n")
  local clip = resolve.resolve_lines("clipboard", "target")
  eq(
    clip and table.concat(clip, "|"),
    "alpha|beta",
    "resolve_lines: a CRLF clipboard yields the same lines as a buffer would"
  )

  -- End-to-end: a misspelled :Diff key is warned about, not silently applied
  -- as though it had never been typed (ERR-10).
  do
    local core = require("diff.core")
    local target_buf = H.scratch()
    vim.api.nvim_buf_set_lines(target_buf, 0, -1, false, { "line" })

    local msgs = {}
    local saved_notify = vim.notify
    -- Test double over a typed surface; restored right after the case.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(m)
      msgs[#msgs + 1] = tostring(m)
    end
    local calls = 0
    core.run(string.format("veiw=inline target=%d output=prompt", target_buf), nil, {
      on_done = function()
        calls = calls + 1
      end,
    })
    vim.notify = saved_notify

    eq(calls, 1, "the diff still runs -- an unknown key is a warning, not an abort")
    ok(
      table.concat(msgs, "\n"):find("Unknown arg key", 1, true) ~= nil,
      "and a misspelled key is named, not silently substituted (got: "
        .. table.concat(msgs, " | ")
        .. ")"
    )
  end
end
