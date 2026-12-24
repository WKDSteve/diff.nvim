-- TESTS/second_diff_spec.lua — a second :Diff in a tab page takes the place of the first
-- (core/session.lua). See docs/commands.md, "One diff per tab page".

return function(H)
  local eq, ok = H.eq, H.ok
  local api = vim.api
  local core = require("diff.core")
  local scratch = require("diff.core.scratch")

  require("diff.features.exit").setup({ key = "<Esc><Esc>", scope = "buffer" })

  local dir = H.tmpdir()
  for name, lines in pairs({
    ["file.txt"] = { "one", "two" },
    ["a.txt"] = { "one", "a" },
    ["b.txt"] = { "one", "b" },
    ["c.txt"] = { "one", "c" },
    ["same.txt"] = { "one", "two" },
  }) do
    H.write_file(dir .. name, lines)
  end

  local errors = {}
  local real_notify = vim.notify
  -- Test double over a typed surface; restored at the end of the spec.
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function(msg, level)
    if level == vim.log.levels.ERROR then
      errors[#errors + 1] = msg
    end
  end

  local BOUND = { "diff", "scrollbind", "cursorbind", "foldmethod", "foldenable", "wrap" }
  local function options(win)
    local out = {}
    for _, name in ipairs(BOUND) do
      out[#out + 1] = name .. "=" .. tostring(vim.wo[win][name])
    end
    return table.concat(out, " ")
  end

  --- A single window with the working file, nothing of an earlier case left.
  local function fresh()
    scratch.cleanup_all()
    require("diff.core.session").reset()
    vim.cmd("silent! tabonly | silent! only")
    vim.cmd("silent! %bwipeout!")
    api.nvim_set_current_buf(vim.fn.bufadd(dir .. "file.txt"))
    vim.bo.buflisted = true
    errors = {}
    return api.nvim_get_current_win(), api.nvim_get_current_buf()
  end

  local function run(args)
    local res, err
    core.run(args, nil, {
      on_done = function(r, e)
        res, err = r, e
      end,
    })
    return res, err
  end

  local function diffed(tab)
    return vim.tbl_filter(function(w)
      return vim.wo[w].diff
    end, api.nvim_tabpage_list_wins(tab or 0))
  end

  local function text(win)
    return table.concat(api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false), " ")
  end

  local function body()
    -- the first diff goes, the working window stays --------------------------
    local origin, file = fresh()
    local plain = options(origin)
    local first = run("target=" .. dir .. "a.txt")
    api.nvim_set_current_win(origin)
    api.nvim_buf_set_lines(file, 0, 1, false, { "unsaved" })
    local second = run("target=" .. dir .. "b.txt")
    ok(second, "the second diff opens although the file itself has unsaved changes")
    eq(api.nvim_win_is_valid(first.windows[1]), false, "the window of the first is closed")
    eq(api.nvim_buf_is_valid(first.buffers[1]), false, "and its scratch buffer is gone")
    eq(#api.nvim_tabpage_list_wins(0), 2, "two windows, not three")
    eq(#diffed(), 2, "and both are in diffmode")
    eq(text(second.windows[1]), "one b", "the second diff is the one on screen")
    eq(api.nvim_win_get_buf(origin), file, "the origin window keeps the file")
    eq(api.nvim_buf_get_lines(file, 0, 1, false)[1], "unsaved", "with its unsaved line")
    eq(scratch.active_count(), 1, "one scratch buffer is tracked")
    ok(
      vim.tbl_contains(
        vim.tbl_map(function(m)
          return m.desc
        end, api.nvim_buf_get_keymap(second.buffers[1], "n")),
        "[diff] Exit diff mode"
      ),
      "the exit key is on the new pane"
    )
    core.clear()
    eq(options(origin), plain, "after :DiffClear the origin window has its own options again")

    -- from a pane of the first: "current" is the file, not the pane ------------
    for _, view in ipairs({ "vsplit", "inline", "float" }) do
      origin, file = fresh()
      first = run(("target=%sa.txt view=%s"):format(dir, view))
      api.nvim_set_current_win(first.windows[1])
      second = run("target=" .. dir .. "b.txt")
      eq(#second.windows, 1, view .. ": the file has its window already")
      eq(api.nvim_win_get_buf(origin), file, view .. ": left, the file itself")
      eq(vim.wo[origin].diff, true, view .. ": which is in the diff")
      eq(text(second.windows[1]), "one b", view .. ": right, the target")
      eq(api.nvim_win_is_valid(first.windows[1]), false, view .. ": the pane is closed")
      eq(#diffed(), 2, view .. ": two windows in the diff")
      api.nvim_set_current_win(second.windows[1])
      run("target=" .. dir .. "c.txt")
      eq(vim.wo[origin].diff, true, view .. ": and so on from a pane of the second")
      eq(#api.nvim_tabpage_list_wins(0), 2, view .. ": two windows")
    end

    -- both panes of a diff between two other files, and of the summary of two folders
    for label, args in pairs({
      files = ("source=%sa.txt target=%sb.txt"):format(dir, dir),
      folders = ("source=%s target=%s"):format(dir, H.tmpdir()),
    }) do
      origin = fresh()
      for i = 1, label == "files" and 2 or 1 do
        api.nvim_set_current_win(origin)
        first = run(args)
        api.nvim_set_current_win(first.windows[i])
        local out = run("target=" .. dir .. "c.txt output=file")
        local written = table.concat(vim.fn.readfile(out.path), "\n")
        ok(written:find("%-two\n%+c"), label .. " " .. i .. ": the file: " .. written)
      end
      run("target=" .. dir .. "c.txt")
      eq(vim.wo[origin].diff, true, label .. ": the file is in the next diff")
    end

    -- the summary of two folders that was started in a pane
    origin = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_set_current_win(first.windows[1])
    first = run(("source=%s target=%s"):format(dir, H.tmpdir()))
    api.nvim_set_current_win(first.windows[1])
    run("target=" .. dir .. "c.txt")
    eq(vim.wo[origin].diff, true, "leads back to the file as well")

    -- lines selected in a pane are lines of the pane
    origin = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_set_current_win(first.windows[1])
    core.run("target=" .. dir .. "b.txt", { line1 = 2, line2 = 2 }, {
      on_done = function(r)
        second = r
      end,
    })
    eq(text(second.windows[1]), "a", "the selected line")
    api.nvim_set_current_win(second.windows[1])
    run("target=" .. dir .. "c.txt")
    eq(vim.wo[origin].diff, true, "the next diff is about the file again")

    -- the window has moved on to another file, which is left alone
    origin, file = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_win_set_buf(origin, vim.fn.bufadd(dir .. "c.txt"))
    api.nvim_set_current_win(first.windows[1])
    vim.bo[first.buffers[1]].modifiable = true
    api.nvim_buf_set_lines(first.buffers[1], 0, 1, false, { "typed" })
    eq(run("target=" .. dir .. "b.txt"), nil, "a pane with an edit is not thrown away")
    eq(text(first.windows[1]), "typed a", "the edit is still there")
    core.clear()
    api.nvim_win_set_buf(origin, file)
    first = run("target=" .. dir .. "a.txt")
    api.nvim_win_set_buf(origin, vim.fn.bufadd(dir .. "c.txt"))
    api.nvim_set_current_win(first.windows[1])
    second = run("target=" .. dir .. "b.txt")
    eq(#second.windows, 2, "the file gets a window of its own")
    eq(api.nvim_win_get_buf(second.windows[1]), file, "left: the file")
    eq(vim.wo[origin].diff, false, "the window with the other file is not in the diff")
    eq(api.nvim_win_is_valid(first.windows[1]), false, "the pane is closed")

    -- the buffer of the file is unloaded: its text comes from the disk again
    api.nvim_set_current_win(second.windows[2])
    vim.cmd("silent! only")
    api.nvim_buf_delete(file, { unload = true, force = true })
    local out = run("target=" .. dir .. "c.txt output=file")
    local written = table.concat(vim.fn.readfile(out.path), "\n")
    ok(written:find("%-two\n%+c"), "an unloaded file is read: " .. written)

    -- the pickers of :DiffBuffers and :DiffHistory
    local cfg = require("diff.config").get()
    local history = require("diff.core.history")
    local real_select, real_log = cfg.select_fn, history.log
    for label, start in pairs({
      buffers = function(opts)
        core.run_buffers("", opts)
      end,
      history = function(opts)
        history.run("", opts)
      end,
    }) do
      origin, file = fresh()
      vim.bo[vim.fn.bufadd(dir .. "c.txt")].buflisted = true
      vim.fn.bufload(dir .. "c.txt")
      first = run("target=" .. dir .. "a.txt")
      api.nvim_set_current_win(first.windows[1])
      local items, logged
      cfg.select_fn = function(list, _, choose)
        items = list
        choose(vim.tbl_filter(function(item)
          return item:find("c.txt", 1, true) ~= nil
        end, list)[1])
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      history.log = function(name, _, callback)
        logged = name
        callback(nil, "stub")
      end
      start({ on_done = function() end })
      cfg.select_fn, history.log = real_select, real_log
      if label == "buffers" then
        eq(table.concat(items, " "):find("file.txt", 1, true), nil, "the file is no candidate")
        eq(vim.wo[origin].diff, true, "and it is the left side")
        eq(#diffed(), 2, "of a diff with two windows")
      else
        eq(logged, api.nvim_buf_get_name(file), "the commits of the file are listed")
      end
    end

    -- in the tab page of view=tab, and with the file gone
    origin, file = fresh()
    first = run("target=" .. dir .. "a.txt view=tab")
    api.nvim_set_current_win(first.windows[2])
    second = run("target=" .. dir .. "b.txt")
    eq(#second.windows, 1, "view=tab: the file is beside the pane")
    eq(vim.wo[first.windows[1]].diff, true, "and stays there")
    eq(vim.wo[origin].diff, false, "the window in the first tab page is not touched")
    api.nvim_set_current_win(second.windows[1])
    api.nvim_buf_delete(file, { force = true })
    for _, args in ipairs({ "", " output=file", (" base=%sa.txt"):format(dir) }) do
      local res, err = run("target=" .. dir .. "c.txt" .. args)
      eq(res, nil, "a file that is gone is an error" .. args)
      ok(err and err:find("no longer valid", 1, true), tostring(err))
    end

    -- from the floating window, and with the working window closed ---------------
    fresh()
    first = run("target=" .. dir .. "a.txt view=float")
    eq(api.nvim_get_current_win(), first.windows[1], "the float has the focus")
    run(("source=%sb.txt target=%sc.txt"):format(dir, dir))
    eq(api.nvim_win_is_valid(first.windows[1]), false, "the float is closed")
    eq(#diffed(), 2, "the next diff is in ordinary windows")
    vim.cmd("silent! only")
    ok(run("target=" .. dir .. "a.txt"), "the only window left is a pane of the open diff")
    eq(#api.nvim_tabpage_list_wins(0), 2, "the new diff takes its place")
    eq(#diffed(), 2, "both windows are its own")

    -- every view replaces every other --------------------------------------
    for _, views in ipairs({
      { "vsplit", "split" },
      { "vsplit", "inline" },
      { "split", "float" },
      { "inline", "vsplit" },
      { "float", "inline" },
    }) do
      local label = table.concat(views, " -> ")
      origin = fresh()
      first = run(("target=%sa.txt view=%s"):format(dir, views[1]))
      api.nvim_set_current_win(origin)
      second = run(("target=%sb.txt view=%s"):format(dir, views[2]))
      eq(api.nvim_win_is_valid(first.windows[1]), false, label .. ": the first is closed")
      eq(#api.nvim_tabpage_list_wins(0), 2, label .. ": two windows")
      local side_by_side = views[2] == "split" or views[2] == "vsplit"
      eq(#diffed(), side_by_side and 2 or 0, label .. ": windows in diffmode")
      if not side_by_side then
        eq(options(origin), plain, label .. ": the origin window has its own options again")
        eq(vim.wo[second.windows[1]].scrollbind, false, label .. ": nothing is inherited")
      end
    end

    -- three-way, and two folders ---------------------------------------------
    origin = fresh()
    run(("base=%sa.txt target=%sb.txt"):format(dir, dir))
    eq(#diffed(), 3, "a three-way diff")
    api.nvim_set_current_win(origin)
    second = run("target=" .. dir .. "c.txt")
    eq(#api.nvim_tabpage_list_wins(0), 2, "both of its panes are closed by the next diff")
    local third = run(("source=%s target=%s"):format(dir, H.tmpdir()))
    eq(#third.windows, 1, "the summary of two folders")
    eq(api.nvim_win_is_valid(second.windows[1]), false, "replaces the diff before it")
    eq(#diffed(), 0, "and is not in diffmode")
    api.nvim_set_current_win(origin)
    run(("base=%sa.txt target=%sb.txt"):format(dir, dir))
    eq(#api.nvim_tabpage_list_wins(0), 3, "a three-way diff replaces the summary")
    api.nvim_set_current_win(diffed()[2])
    local res = run(("base=%sa.txt target=%sc.txt"):format(dir, dir))
    eq(#res.windows, 2, "one from a pane has the file on the left, too")
    eq(vim.wo[origin].diff, true, "in its own window")
    eq(#diffed(), 3, "beside base and target")

    -- :DiffOrig ----------------------------------------------------------------
    local orig = require("diff.features.origin").run
    origin, file = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_set_current_win(origin)
    api.nvim_buf_set_lines(file, 0, 1, false, { "unsaved" })
    local function saved()
      local shown = vim.tbl_filter(function(w)
        return w ~= origin
      end, diffed())
      return #shown == 1 and shown[1] or nil
    end
    orig()
    eq(api.nvim_win_is_valid(first.windows[1]), false, ":DiffOrig replaces an open diff")
    eq(#api.nvim_tabpage_list_wins(0), 2, "two windows")
    eq(text(saved()), "one two", "the saved version")
    eq(api.nvim_get_current_win(), origin, "the cursor is in the file")
    local before_orig = saved()
    orig()
    eq(api.nvim_win_is_valid(before_orig), false, "and its own")
    eq(scratch.active_count(), 1, "one scratch buffer")
    before_orig = saved()
    api.nvim_set_current_win(before_orig)
    orig()
    eq(api.nvim_win_is_valid(before_orig), false, "the pane is replaced")
    eq(#diffed(), 2, "also from the pane with the saved version")
    eq(vim.wo[origin].diff, true, "for the same file")
    before_orig = saved()
    api.nvim_set_current_win(before_orig)
    second = run("target=" .. dir .. "b.txt")
    eq(api.nvim_win_is_valid(before_orig), false, "and a :Diff replaces it")
    eq(#diffed(), 2, "two windows in the diff")
    eq(vim.wo[origin].diff, true, "the file is one of them")

    local split_mod = require("diff.util.split")
    local real_split = split_mod.open
    ---@diagnostic disable-next-line: duplicate-set-field
    split_mod.open = function()
      return nil
    end
    errors = {}
    orig()
    split_mod.open = real_split
    eq(#errors, 1, "without room it is an error")
    eq(#diffed(), 2, "and the open diff goes on")
    eq(scratch.active_count(), 1, "with nothing left of the other")

    vim.bo[second.buffers[1]].modifiable = true
    api.nvim_buf_set_lines(second.buffers[1], 0, 1, false, { "typed" })
    errors = {}
    orig()
    ok(errors[1] and errors[1]:find("unsaved changes; save them", 1, true), "an edit is kept")
    eq(text(second.windows[1]), "typed b", "in its pane")

    origin, file = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_win_set_buf(origin, vim.fn.bufadd(dir .. "c.txt"))
    api.nvim_set_current_win(first.windows[1])
    vim.bo.modifiable = true
    api.nvim_buf_set_lines(0, 0, 1, false, { "typed" })
    orig()
    eq(text(first.windows[1]), "typed a", "an edit is kept, too, when the file has no window")
    core.clear()
    api.nvim_win_set_buf(origin, file)
    first = run("target=" .. dir .. "a.txt")
    api.nvim_win_set_buf(origin, vim.fn.bufadd(dir .. "c.txt"))
    api.nvim_set_current_win(first.windows[1])
    orig()
    eq(api.nvim_win_get_buf(0), file, "a file without a window gets one")
    eq(#diffed(), 2, "beside its saved version")
    eq(vim.wo[origin].diff, false, "the window with the other file is not in the diff")
    eq(#api.nvim_tabpage_list_wins(0), 3, "and the pane is closed")

    -- a second diff that fails leaves the first ------------------------------
    origin = fresh()
    first = run("target=" .. dir .. "a.txt")
    api.nvim_set_current_win(origin)
    local before = options(origin)
    res = run("target=" .. dir .. "missing.txt")
    eq(res, nil, "a wrong name is an error")
    eq(#errors, 1, "and reported")
    eq(#diffed(), 2, "the first diff is still there")
    eq(text(first.windows[1]), "one a", "with its content")

    local render = require("diff.core.render")
    local real_render = render.side_by_side
    ---@diagnostic disable-next-line: duplicate-set-field
    render.side_by_side = function()
      return nil
    end
    res = run("target=" .. dir .. "b.txt")
    render.side_by_side = real_render
    eq(res, nil, "a layout that cannot be opened is an error")
    eq(#diffed(), 2, "the first diff is in diffmode again")
    eq(options(origin), before, "with all its options")
    eq(scratch.active_count(), 1, "and nothing of the second is left")

    -- no room for the one window of an inline view or of the summary of two folders
    local split = require("diff.util.split")
    for label, args in pairs({
      inline = "target=" .. dir .. "b.txt view=inline",
      folders = ("source=%s target=%s"):format(dir, H.tmpdir()),
    }) do
      local real_open = split.open
      ---@diagnostic disable-next-line: duplicate-set-field
      split.open = function()
        return nil
      end
      res = run(args)
      split.open = real_open
      eq(res, nil, label .. ": without room it is an error")
      eq(#diffed(), 2, label .. ": the first diff is in diffmode again")
      eq(options(origin), before, label .. ": with all its options")
      eq(api.nvim_get_current_win(), origin, label .. ": the cursor stays in its window")
      eq(scratch.active_count(), 1, label .. ": nothing of the second is left")
    end

    run("target=" .. dir .. "same.txt view=inline")
    eq(#diffed(), 2, "two equal sides open nothing and close nothing")
    run("target=" .. dir .. "b.txt output=stat")
    eq(#diffed(), 2, "nor does an output without a window")

    -- unsaved text in a pane ---------------------------------------------------
    vim.bo[first.buffers[1]].modifiable = true
    api.nvim_buf_set_lines(first.buffers[1], 0, 1, false, { "typed" })
    errors = {}
    local err
    res, err = run("target=" .. dir .. "b.txt")
    eq(res, nil, "a pane with an edit is not thrown away")
    ok(
      err and err:find("unsaved changes; save them", 1, true),
      "the reason is given: " .. tostring(err)
    )
    ok(errors[1] and errors[1]:find(err, 1, true), "and shown")
    eq(text(first.windows[1]), "typed a", "the edit is still there")
    eq(#diffed(), 2, "and so is the diff")

    -- a pane in which the user has opened a file is the user's -----------------
    origin = fresh()
    first = run("target=" .. dir .. "a.txt")
    local other = vim.fn.bufadd(dir .. "c.txt")
    api.nvim_win_set_buf(first.windows[1], other)
    api.nvim_buf_set_lines(other, 0, 1, false, { "mine" })
    api.nvim_set_current_win(origin)
    ok(run("target=" .. dir .. "b.txt"), "the next diff opens")
    eq(api.nvim_win_get_buf(first.windows[1]), other, "the window with the file stays")
    eq(vim.wo[first.windows[1]].diff, false, "but is no part of the new diff")
    eq(#diffed(), 2, "which has two windows")

    -- a diff in another tab page -------------------------------------------------
    origin = fresh()
    first = run("target=" .. dir .. "a.txt")
    local tab = api.nvim_get_current_tabpage()
    vim.cmd("tab split")
    vim.wo.diff = false
    ok(run("target=" .. dir .. "b.txt"), "a diff in a second tab page")
    eq(#diffed(tab), 2, "leaves the one in the first alone")
    ok(api.nvim_win_is_valid(first.windows[1]), "its window is open")
    api.nvim_set_current_win(origin)
    second = run("target=" .. dir .. "c.txt view=tab")
    eq(#diffed(tab), 2, "view=tab replaces nothing either: it has its own tab page")

    -- in the tab page of view=tab the left window is ours, but shows the user's file
    api.nvim_set_current_win(second.windows[1])
    ok(run("target=" .. dir .. "a.txt"), "a diff from the left window of view=tab")
    eq(#diffed(), 2, "two windows")
    ok(api.nvim_win_is_valid(second.windows[1]), "the left one is used again")
    eq(api.nvim_win_is_valid(second.windows[2]), false, "the right one is replaced")

    -- a slow side that arrives after a later :Diff --------------------------------
    fresh()
    local url = require("diff.core.url")
    local real_fetch, deliver = url.fetch, nil
    ---@diagnostic disable-next-line: duplicate-set-field
    url.fetch = function(_, _, _, callback)
      deliver = callback
    end
    local late_err
    core.run("target=https://example.com/x", nil, {
      on_done = function(_, e)
        late_err = e
      end,
    })
    url.fetch = real_fetch
    second = run("target=" .. dir .. "b.txt")
    deliver({ "late" }, nil)
    ok(late_err and late_err:find("later :Diff", 1, true), "it is dropped: " .. tostring(late_err))
    ok(api.nvim_win_is_valid(second.windows[1]), "and the later diff stays")
    eq(#diffed(), 2, "alone")
  end

  local passed, err = xpcall(body, debug.traceback)
  vim.notify = real_notify
  scratch.cleanup_all()
  vim.cmd("silent! tabonly | silent! only")
  vim.cmd("silent! %bwipeout!")
  vim.fn.delete(dir, "rf")
  if not passed then
    error(err, 0)
  end
end
