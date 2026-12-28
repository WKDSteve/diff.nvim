-- TESTS/empty_file_spec.lua -- an empty file has no line, one with a blank line has one: the patch of output=file
-- must say so, or `git apply` refuses it or writes another content.

return function(H)
  local eq = H.eq
  local render = require("diff.core.render")
  local resolve = require("diff.core.resolve")

  local dir = H.tmpdir()
  local function file(name, content)
    local f = assert(io.open(dir .. name, "wb"))
    f:write(content)
    f:close()
    return dir .. name
  end
  local empty = resolve.read_file(file("empty", ""))
  local blank = resolve.read_file(file("blank", "\n"))
  local full = resolve.read_file(file("full", "one\ntwo\n"))

  local function hunk(a, b)
    local unified = assert(render.compute_unified(a, b, "myers", 3))
    return (unified:gsub("\n$", ""))
  end
  eq(hunk(empty, full), "@@ -0,0 +1,2 @@\n+one\n+two", "empty to full")
  eq(hunk(full, empty), "@@ -1,2 +0,0 @@\n-one\n-two", "full to empty")
  eq(hunk(empty, blank), "@@ -0,0 +1 @@\n+", "empty to one blank line")
  eq(hunk(blank, empty), "@@ -1 +0,0 @@\n-", "one blank line to empty")
  eq(hunk(empty, empty), "", "two empty files")

  -- buffers, as `:write` would put them into a file
  local function lines_of(path)
    vim.cmd.edit(vim.fn.fnameescape(path))
    return resolve.resolve_lines(vim.api.nvim_get_current_buf(), "source")
  end
  eq(#lines_of(dir .. "empty"), 0, "the buffer of an empty file")
  eq(#lines_of(dir .. "blank"), 1, "the buffer of a file with one blank line")
  vim.cmd("silent %delete _")
  -- what `:write` puts into a file then: nothing up to Neovim 0.12, one blank line since 0.13
  local deleted = dir .. "deleted"
  vim.cmd("silent write " .. vim.fn.fnameescape(deleted))
  eq(
    #resolve.resolve_lines(vim.api.nvim_get_current_buf(), "source"),
    #vim.fn.readfile(deleted),
    "every line deleted"
  )
  vim.fn.delete(deleted)

  local scratch = H.scratch()
  eq(#resolve.resolve_lines(scratch, "source"), 0, "a new buffer")
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "", "" })
  eq(#resolve.resolve_lines(scratch, "source"), 2, "two blank lines")

  -- git:<rev> and url:// hand over text
  eq(#resolve.split_lines(""), 0, "an empty blob")
  eq(#resolve.split_lines("\n"), 1, "a blob of one line break")

  -- through :Diff: the current buffer is the empty side
  local patch
  vim.cmd.edit({ args = { vim.fn.fnameescape(dir .. "empty") }, bang = true })
  require("diff").setup({})
  require("diff").run({ target = dir .. "full", output = "file" }, {
    on_done = function(result)
      patch = result and result.path
    end,
  })
  local written = table.concat(vim.fn.readfile(assert(patch, "a patch was written")), "\n")
  H.ok(written:find("@@ -0,0 +1,2 @@", 1, true), "output=file from an empty buffer: " .. written)

  vim.cmd("silent! %bwipeout!")
  vim.fn.delete(dir, "rf")
end
