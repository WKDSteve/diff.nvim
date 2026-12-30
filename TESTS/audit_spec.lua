-- TESTS/audit_spec.lua — defects found by reading the plugin module by module, one case each: what
-- `:Diff` compares, what it leaves behind, and what it does to windows that are not its own.

return function(H)
  local eq = H.eq
  local api = vim.api
  local diff = require("diff")

  local base = assert(vim.uv.fs_realpath(H.tmpdir()))
  ---@type string[]
  local failed = {}

  ---@param rel string
  ---@param content string
  ---@return string path
  local function write(rel, content)
    local path = base .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fh = assert(io.open(path, "wb"))
    fh:write(content)
    fh:close()
    return path
  end

  ---One case, with every window and buffer of the one before gone.
  ---@param name string
  ---@param body fun()
  local function case(name, body)
    local ok, err = pcall(body)
    if not ok then
      failed[#failed + 1] = name .. ": " .. tostring(err)
    end
    pcall(vim.cmd, "silent! tabonly! | silent! only!")
    require("diff.core.scratch").cleanup_all()
    pcall(vim.cmd, "silent! %bwipeout!")
  end

  ---@param path string
  local function edit(path)
    -- not fnameescape(): on Windows a `$HOME` in the name would be replaced all the same
    vim.cmd({
      cmd = "edit",
      args = { path },
      magic = { file = false, bar = false },
      mods = { silent = true },
    })
  end

  ---Neovim 0.13 on Windows spells a buffer name with `/`, `fs_realpath` a path with `\`.
  ---@param path string
  local function spelled(path)
    return vim.fs.normalize(path, { expand_env = false })
  end

  ---The file of the buffer in a window.
  ---@param win integer
  local function name_in(win)
    return spelled(api.nvim_buf_get_name(api.nvim_win_get_buf(win)))
  end

  ---Run a diff and wait for its end.
  ---@param args string|table
  ---@return table|nil result
  ---@return string|nil err
  local function run(args)
    local got
    diff.run(args, {
      on_done = function(result, err)
        got = { result, err }
      end,
    })
    vim.wait(15000, function()
      return got ~= nil
    end, 5)
    assert(got, "on_done was not called")
    return got[1], got[2]
  end

  ---The contents of the windows in diffmode, left to right.
  ---@return string
  local function diffed()
    local out = {}
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.wo[win].diff then
        local lines = api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false)
        out[#out + 1] = table.concat(lines, "|")
      end
    end
    table.sort(out)
    return table.concat(out, " <> ")
  end

  case("the source is the buffer :Diff was run from, not what its window shows later", function()
    local one, other = write("a/1", "one\n"), write("a/3", "other\n")
    -- a source that takes its time, as git: and http: do
    local git = require("diff.core.git")
    local resolve = git.resolve
    git.resolve = function(_, _, _, cb)
      vim.schedule(function()
        cb({ "two" }, nil)
      end)
    end
    local ok, err = pcall(function()
      for _, args in ipairs({
        "target=git:HEAD",
        "target=git:HEAD view=tab",
        "base=git:HEAD target=git:HEAD",
      }) do
        edit(one)
        local win, done = api.nvim_get_current_win(), false
        diff.run(args, {
          on_done = function()
            done = true
          end,
        })
        edit(other)
        vim.wait(15000, function()
          return done
        end, 5)
        eq(diffed(), args:find("base") and "one <> two <> two" or "one <> two", args)
        eq(name_in(win), spelled(other), "the window keeps its buffer")
        diff.clear()
        vim.cmd("silent! tabonly! | silent! only!")
      end
    end)
    git.resolve = resolve
    assert(ok, err)
  end)

  case("a buffer that is not loaded yet is not empty", function()
    local one, two = write("b/1", "one\n"), write("b/2", "two\n")
    edit(one)
    vim.cmd("badd " .. two)
    run("target=" .. vim.fn.bufnr(two))
    eq(diffed(), "one <> two")
  end)

  case("a diff with a NUL byte can be written and copied", function()
    local a, b = write("c/1", "a\0b\nx\n"), write("c/2", "a\0c\nx\n")
    local result, err = run({ source = a, target = b, output = "file" })
    eq(err, nil)
    local fh = assert(io.open(result.path, "rb"))
    local text = fh:read("*a")
    fh:close()
    eq(text:find("-a\0b\n+a\0c\n", 1, true) ~= nil, true, "the bytes are in the file")

    local clipboard = vim.g.clipboard
    vim.g.clipboard = {
      name = "spec",
      copy = {
        ["+"] = function(lines)
          text = table.concat(lines, "~")
        end,
        ["*"] = function() end,
      },
      paste = {
        ["+"] = function()
          return {}
        end,
        ["*"] = function()
          return {}
        end,
      },
    }
    local ok, run_err = pcall(run, { source = a, target = b, output = "clipboard" })
    vim.g.clipboard = clipboard
    assert(ok, run_err)
    eq(text:find("-a\nb~+a\nc~", 1, true) ~= nil, true, "and on the clipboard: " .. text)
  end)

  case("without room for a split the window at hand keeps its buffer", function()
    local one, two = write("d/1/x", "one\n"), write("d/2/x", "two\n")
    local options = {}
    for name, value in pairs({ winminheight = 1, winminwidth = 1, equalalways = false }) do
      options[name], vim.o[name] = vim.o[name], value
    end
    local ok, err = pcall(function()
      for _, args in ipairs({
        { target = two, view = "inline" },
        { target = two, view = "vsplit" },
        { target = two, view = "split" },
        { source = base .. "/d/1", target = base .. "/d/2" },
        "DiffOrig",
      }) do
        edit(one)
        for _, cmd in ipairs({ "split", "vsplit" }) do
          while pcall(vim.cmd, "silent " .. cmd) do
          end
        end
        local win = api.nvim_get_current_win()
        if type(args) == "table" then
          local result, run_err = run(args)
          eq(result, nil, vim.inspect(args))
          eq(type(run_err), "string")
        else
          diff.diff_origin()
        end
        eq(name_in(win), spelled(one), vim.inspect(args))
        eq(vim.wo[win].diff, false)
        eq(require("diff.core.scratch").active_count(), 0, "nothing left behind")
        vim.cmd("silent! only!")
      end
    end)
    for name, value in pairs(options) do
      vim.o[name] = value
    end
    assert(ok, err)
  end)

  case("view=tab leaves no empty buffer in the list", function()
    local one, two = write("e/1", "one\n"), write("e/2", "two\n")
    edit(one)
    run("view=tab target=" .. two)
    eq(diffed(), "one <> two")
    for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
      eq(spelled(info.name), spelled(one), "a listed buffer")
    end
  end)

  case("a directory diff lists a file whose name has a line break", function()
    if vim.fn.has("win32") == 1 then
      return
    end
    write("f/1/x", "1\n")
    write("f/2/x\ny", "1\n")
    local result, err = run({ source = base .. "/f/1", target = base .. "/f/2" })
    eq(err, nil)
    local text = table.concat(api.nvim_buf_get_lines(result.buffers[1], 0, -1, false), "\n")
    eq(text:find("A  +1     -0      x y", 1, true) ~= nil, true, text)
  end)

  case("a directory diff does not call files deleted that it cannot read", function()
    write("g/1/s/x", "1\n")
    write("g/2/s/x", "1\n")
    write("g/2/.hidden/x", "1\n")
    vim.uv.fs_chmod(base .. "/g/2/.hidden", 0)
    vim.uv.fs_chmod(base .. "/g/2/s", 0)
    local locked = vim.uv.fs_scandir(base .. "/g/2/s") == nil -- not so on Windows or for root
    local result, err = run({ source = base .. "/g/1", target = base .. "/g/2", output = "file" })
    vim.uv.fs_chmod(base .. "/g/2/s", 448)
    if locked then
      eq(result, nil)
      eq(tostring(err):find("could not read", 1, true) ~= nil, true, err)
    end
    -- a hidden folder is not part of the diff, readable or not
    result, err = run({ source = base .. "/g/1", target = base .. "/g/2", output = "file" })
    vim.uv.fs_chmod(base .. "/g/2/.hidden", 448)
    eq(err, nil)
    eq(vim.fn.readfile(result.path)[3], "No differences found")
  end)

  case(":DiffOrig reads UTF-16, and shows a binary file as its bytes", function()
    edit(write("h/wide", "\255\254o\0n\0e\0\n\0t\0w\0o\0\n\0"))
    vim.cmd("silent edit ++enc=utf-16le")
    diff.diff_origin()
    eq(diffed(), "one|two <> one|two")
    diff.clear()
    vim.cmd("silent! only!")
    edit(write("h/binary", "\137PNG\0\1\n"))
    diff.diff_origin()
    eq(diffed():find("\137PNG\0\1", 1, true) ~= nil, true, "the bytes")
  end)

  case(":DiffOrig shows no difference without an edit", function()
    for name, content in pairs({
      latin1 = "gr\252n\nzwei\n",
      mixed = "one\r\ntwo\nthree\r\n",
      crlf = "one\r\ntwo\r\n",
      bom = "\239\187\191one\ntwo\n",
      ["no newline"] = "one\ntwo",
      empty = "",
    }) do
      edit(write("h/" .. name .. " $HOME", content))
      local before = api.nvim_get_current_buf()
      diff.diff_origin()
      local own = table.concat(api.nvim_buf_get_lines(before, 0, -1, false), "|")
      eq(diffed(), own .. " <> " .. own, name)
      diff.clear()
      vim.cmd("silent! only!")
    end
  end)

  case("a BOM is no difference", function()
    local resolve = require("diff.core.resolve")
    eq(table.concat(resolve.split_lines("\239\187\191one\r\ntwo\r\n"), "|"), "one|two")
  end)

  case("a latin1 file does not differ from itself", function()
    local path = write("i/1", "gr\252n\nzwei\n")
    edit(path)
    eq(vim.bo.fileencoding, "latin1")
    run("target=" .. path)
    eq(diffed(), "grün|zwei <> grün|zwei")
  end)

  case(":DiffExit ends a diff in another tab page", function()
    local one, two = write("j/1", "one\n"), write("j/2", "two\n")
    edit(one)
    run("target=" .. two)
    vim.cmd("silent tabnew")
    diff.exit()
    vim.cmd("silent tabfirst")
    eq(diffed(), "")
  end)

  case("two dots in the path of git:<rev>:<path> are no range", function()
    local resolve = require("diff.core.resolve")
    eq(resolve.split_git_range("git:HEAD:a..b.txt"), nil)
    eq(select(2, resolve.split_git_range("git:v1.2..HEAD")), "HEAD")
  end)

  case('default_source = "ask" asks', function()
    local one, two = write("k/1", "one\n"), write("k/2", "two\n")
    local config = require("diff.config")
    local asked = {}
    config.setup({
      diff = { default_source = "ask" },
      select_fn = function(items, opts, on_choice)
        asked[#asked + 1] = opts.prompt
        on_choice(items[1], 1)
      end,
    })
    edit(one)
    local ok, err = pcall(run, "target=" .. two)
    config.setup()
    assert(ok, err)
    eq(table.concat(asked, "|"), "Diff source:")
    eq(diffed(), "one <> two")
  end)

  case("only the changed characters are highlighted at the end of a line", function()
    run({ source = write("l/1", "grün\n"), target = write("l/2", "grün!\n"), view = "inline" })
    local marked = {}
    for _, mark in ipairs(api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      local line = api.nvim_buf_get_lines(0, mark[2], mark[2] + 1, false)[1]
      marked[#marked + 1] = line:sub(mark[3] + 1, mark[4].end_col)
    end
    eq(table.concat(marked, "|"), "!")
  end)

  if #failed > 0 then
    error(table.concat(failed, "\n"), 0)
  end
end
