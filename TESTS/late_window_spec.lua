-- TESTS/late_window_spec.lua — another window is entered while a picker of `:Diff` is open or git is asked: the diff
-- is about the buffer, and a relative path about the directory, `:Diff` was given in.

return function(H)
  local eq, ok = H.eq, H.ok
  local api = vim.api
  local config = require("diff.config")
  local git = require("diff.core.git")
  local home, shown, cwd, hidden =
    api.nvim_get_current_win(), api.nvim_get_current_buf(), vim.fn.getcwd(), vim.o.hidden
  local saved = { kit = package.loaded["ui.kit"], git = git.resolve, notify = vim.notify }
  vim.o.hidden = true
  vim.notify = function() end

  local root = vim.fn.tempname()
  for _, d in ipairs({ "a", "b" }) do
    vim.fn.mkdir(root .. "/" .. d, "p")
    vim.fn.writefile({ "file " .. d }, root .. "/" .. d .. "/f.txt")
    vim.fn.writefile({ "old " .. d }, root .. "/" .. d .. "/old.txt")
  end

  -- every picker is "file path …"; the prompt is answered from the other window
  local submit
  config.setup({
    use_pickers_nvim = false,
    select_fn = function(items, _, on_choice)
      for i, item in ipairs(items) do
        if item:find("file path", 1, true) then
          on_choice(item, i)
        end
      end
    end,
  })
  package.loaded["ui.kit"] = {
    input = function(o)
      submit = o.on_submit
    end,
  }
  package.loaded["diff.core"] = nil
  local core = require("diff.core")

  local a, b
  local function window(dir)
    vim.cmd("edit " .. vim.fn.fnameescape(root .. "/" .. dir .. "/f.txt"))
    vim.cmd("lcd " .. vim.fn.fnameescape(root .. "/" .. dir))
    return { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
  end

  local function clean()
    core.clear()
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    api.nvim_win_set_buf(home, shown)
    for _, t in pairs({ a, b }) do
      pcall(api.nvim_buf_delete, t.buf, { force = true })
    end
  end

  ---@param args string|table
  ---@param answers string[]
  ---@param before? fun()
  ---@return DiffNvim.Result|nil result, string|nil err
  local function detour(args, answers, before)
    clean()
    vim.cmd("split")
    b = window("b")
    vim.cmd("split")
    a = window("a")
    local result, err
    core.run(args, nil, {
      on_done = function(r, e)
        result, err = r, e
      end,
    })
    api.nvim_set_current_win(b.win)
    if before then
      before()
    end
    for _, answer in ipairs(answers) do
      submit(answer)
      if api.nvim_win_is_valid(b.win) then
        api.nvim_set_current_win(b.win)
      end
    end
    return result, err
  end

  local function first_lines(result, err)
    if not result then
      return err
    end
    return table.concat(
      vim.tbl_map(function(buf)
        return api.nvim_buf_get_lines(buf, 0, 1, false)[1]
      end, result.buffers),
      "|"
    )
  end

  do
    local result, err = detour("view=vsplit", { "old.txt" })
    eq(first_lines(result, err), "old a", "target: the file beside the asked buffer")
    ok(vim.wo[a.win].diff and not vim.wo[b.win].diff, "the asked window is the other side")
    local name = result and api.nvim_buf_get_name(result.buffers[1]) or ""
    ok(vim.endswith(name, "[Diff:target] old.txt"), "the label is what was typed: " .. name)
  end

  for name, case in pairs({
    ["source and target"] = { "view=vsplit source=ask", { "f.txt", "old.txt" } },
    ["target of the command"] = { "view=vsplit source=ask target=old.txt", { "f.txt" } },
    ["three-way"] = { "view=vsplit base=ask", { "f.txt", "old.txt" } },
    ["table form"] = { { view = "vsplit", source = "ask", target = "old.txt" }, { "f.txt" } },
  }) do
    eq(first_lines(detour(case[1], case[2])), "file a|old a", name)
  end
  eq(
    first_lines(detour("view=vsplit", { root .. "/b/old.txt" })),
    "old b",
    "an absolute path stays"
  )

  -- the target is read when git has answered
  local deliver
  ---@diagnostic disable-next-line: duplicate-set-field
  git.resolve = function(_, _, _, callback)
    deliver = callback
  end
  local done
  clean()
  vim.cmd("split")
  b = window("b")
  vim.cmd("split")
  a = window("a")
  core.run("view=vsplit source=git:HEAD target=old.txt", nil, {
    on_done = function(r, e)
      done = first_lines(r, e)
    end,
  })
  api.nvim_set_current_win(b.win)
  deliver({ "rev" }, nil)
  eq(done, "rev|old a", "after git")
  git.resolve = saved.git

  do
    local result, err = detour("view=vsplit", { "old.txt" }, function()
      api.nvim_win_close(a.win, true)
    end)
    ok(result == nil and err ~= nil, "window closed: reported")
    ok(not vim.wo[b.win].diff, "window closed: the other window is no part of a diff")
  end

  clean()
  package.loaded["ui.kit"], vim.notify, vim.o.hidden = saved.kit, saved.notify, hidden
  package.loaded["diff.core"] = nil
  config.setup({})
  vim.cmd("cd " .. vim.fn.fnameescape(cwd))
  vim.fn.delete(root, "rf")
end
