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
    vim.cmd("silent edit " .. vim.fn.fnameescape(path))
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
        eq(api.nvim_buf_get_name(api.nvim_win_get_buf(win)), other, "the window keeps its buffer")
        diff.clear()
        vim.cmd("silent! tabonly! | silent! only!")
      end
    end)
    git.resolve = resolve
    assert(ok, err)
  end)

  if #failed > 0 then
    error(table.concat(failed, "\n"), 0)
  end
end
