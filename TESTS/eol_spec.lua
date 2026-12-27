-- TESTS/eol_spec.lua -- a last line without a line break: the patch must say so, or `git apply` writes
-- other bytes than the file has.

return function(H)
  local eq, ok = H.eq, H.ok
  local render = require("diff.core.render")
  local resolve = require("diff.core.resolve")

  local MARK = "\\ No newline at end of file"
  local dir = H.tmpdir()
  local function file(name, content)
    local f = assert(io.open(dir .. name, "wb"))
    f:write(content)
    f:close()
    return dir .. name
  end
  local function hunk(a, b)
    local unified = assert(render.compute_unified(a, b, "myers", 0))
    return (unified:gsub("\n$", ""))
  end
  local function read(name, content)
    return resolve.read_file(file(name, content))
  end

  -- files
  local full = read("full", "one\ntwo\n")
  local cut = read("cut", "one\ntwo")
  local empty = read("empty", "")
  eq(hunk(cut, full), "@@ -2 +2 @@\n-two\n" .. MARK .. "\n+two", "no line break on the left")
  eq(hunk(full, cut), "@@ -2 +2 @@\n-two\n+two\n" .. MARK, "no line break on the right")
  eq(
    hunk(cut, read("other", "one\n2")),
    "@@ -2 +2 @@\n-two\n" .. MARK .. "\n+2\n" .. MARK,
    "none on both sides"
  )
  eq(hunk(cut, read("same", "one\ntwo")), "", "the same bytes")
  eq(hunk(empty, read("a", "a")), "@@ -0,0 +1 @@\n+a\n" .. MARK, "empty to a cut line")
  eq(hunk(read("a2", "a"), empty), "@@ -1 +0,0 @@\n-a\n" .. MARK, "a cut line to empty")

  -- text of git:<rev> and url://
  eq(hunk(resolve.split_lines("one\r\ntwo"), cut), "", "raw text without a line break")
  eq(hunk(resolve.split_lines("one\r\ntwo\r\n"), full), "", "raw text with one")

  -- the clipboard says nothing about a file's end
  local saved = vim.fn.getreg("+")
  vim.fn.setreg("+", "one\ntwo")
  local clip = assert(resolve.resolve_lines("clipboard", "target"))
  eq(hunk(cut, clip), "", "clipboard against a cut file")
  eq(hunk(clip, full), "", "clipboard against a full file")
  vim.fn.setreg("+", "one\n\n")
  local blank_last = assert(resolve.resolve_lines("clipboard", "target"))
  eq(
    hunk(read("one", "one"), blank_last),
    "@@ -1 +1,2 @@\n-one\n" .. MARK .. "\n+one\n+",
    "a blank last line keeps its line break"
  )
  vim.fn.setreg("+", saved)

  -- buffers
  local function open(name)
    vim.cmd.edit({ args = { vim.fn.fnameescape(dir .. name) }, bang = true })
    return vim.api.nvim_get_current_buf()
  end
  local function buf_lines(buf, first, last)
    return resolve.buffer_lines(buf, first or 0, last or -1)
  end
  local buf = open("cut")
  eq(hunk(buf_lines(buf), cut), "", "the buffer of a cut file")
  eq(hunk(buf_lines(buf, 0, 1), full), "@@ -1,0 +2 @@\n+two", "a range before the end")
  eq(hunk(buf_lines(buf, 1, 2), read("tail", "two")), "", "a range up to the end")
  vim.bo[buf].fixendofline = false
  eq(resolve.ending(buf_lines(buf)), "none", "nofixendofline")

  -- :write with 'fixendofline' adds the line break and leaves 'endofline' off
  file("written", "one\ntwo")
  buf = open("written")
  vim.cmd("silent write")
  eq(vim.bo[buf].endofline, false, "the option the file on disk no longer agrees with")
  eq(hunk(buf_lines(buf), full), "", "a written buffer ends like its file")

  -- a range that stops before the end follows the other side
  buf = open("full")
  eq(hunk(buf_lines(buf, 0, 1), read("head", "one")), "", "a range against a cut file")

  -- the statistics count it, and the word diff still pairs the lines around the mark
  local stats = assert(render.compute_stats(cut, full, "myers", 3))
  eq(stats.added, 1, "one line added")
  eq(stats.removed, 1, "one line removed")
  local inline = render.inline(
    vim.api.nvim_get_current_win(),
    read("w1", "hello world"),
    read("w2", "hello there"),
    "a",
    "b",
    "myers",
    3
  )
  ok(inline, "an inline buffer")
  local ns = vim.api.nvim_get_namespaces()
  local marks = 0
  for _, id in pairs(ns) do
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(inline, id, 0, -1, { details = true })) do
      if m[4].hl_group == "DiffText" then
        marks = marks + 1
      end
    end
  end
  ok(marks >= 2, "word highlighting on both lines: " .. marks)

  -- through :Diff, source and target as files
  require("diff").setup({})
  local patch
  require("diff").run({ source = dir .. "cut", target = dir .. "full", output = "file" }, {
    on_done = function(result)
      patch = result and result.path
    end,
  })
  local written = table.concat(vim.fn.readfile(assert(patch, "a patch was written")), "\n")
  ok(written:find(MARK, 1, true), "output=file marks it: " .. written)
end
