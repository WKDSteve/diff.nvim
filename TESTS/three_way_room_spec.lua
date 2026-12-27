-- TESTS/three_way_room_spec.lua -- a three-way diff without room for its windows: the window at
-- hand keeps its buffer, nothing is diffed and nothing is left behind.

return function(H)
  local eq = H.eq
  local api = vim.api
  local diff = require("diff")

  local dir = H.tmpdir()
  local one, base, theirs = dir .. "one.txt", dir .. "base.txt", dir .. "theirs.txt"
  H.write_file(one, { "one" })
  H.write_file(base, { "base" })
  H.write_file(theirs, { "theirs" })

  local options = {}
  for name, value in pairs({ winminheight = 1, winminwidth = 1, equalalways = false }) do
    options[name], vim.o[name] = vim.o[name], value
  end
  local real_notify = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function() end

  local ok, err = pcall(function()
    for view, split in pairs({ vsplit = "vsplit", split = "split" }) do
      -- room for no window at all, and for the first of the two
      for spare = 0, 1 do
        local label = ("view=%s, room for %d"):format(view, spare)
        vim.cmd({ cmd = "edit", args = { one }, magic = { file = false, bar = false } })
        while pcall(vim.cmd, "silent " .. split) do
        end
        local win = api.nvim_get_current_win()
        for _ = 1, spare do
          local other = vim.tbl_filter(function(w)
            return w ~= win
          end, api.nvim_tabpage_list_wins(0))[1]
          api.nvim_win_close(other, true)
        end
        local before = #api.nvim_list_wins()

        local result, run_err, done
        diff.run({ target = theirs, base = base, view = view }, {
          on_done = function(r, e)
            result, run_err, done = r, e, true
          end,
        })

        eq(done, true, "on_done " .. label)
        eq(result, nil, "no result " .. label)
        eq(type(run_err), "string", label)
        eq(api.nvim_buf_get_name(api.nvim_win_get_buf(win)):match("one%.txt$"), "one.txt", label)
        eq(vim.wo[win].diff, false, "not diffed " .. label)
        eq(#api.nvim_list_wins(), before, "no window left " .. label)
        eq(require("diff.core.scratch").active_count(), 0, "nothing left behind " .. label)
        diff.clear()
        vim.cmd("silent! only! | silent! %bwipeout!")
      end
    end
  end)

  vim.notify = real_notify
  for name, value in pairs(options) do
    vim.o[name] = value
  end
  assert(ok, err)
end
