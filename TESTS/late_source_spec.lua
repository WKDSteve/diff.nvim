-- TESTS/late_source_spec.lua -- the file :Diff was run from is wiped while a slow side is still
-- loading: no diff opens, and the file its window shows instead stays out of diffmode.

return function(H)
  local eq = H.eq
  local api = vim.api
  local diff = require("diff")
  local url = require("diff.core.url")

  local dir = H.tmpdir()
  local one, other = dir .. "one.txt", dir .. "other.txt"
  H.write_file(one, { "one" })
  H.write_file(other, { "other" })

  local real_fetch, real_notify = url.fetch, vim.notify
  ---@type fun(lines: string[])|nil
  local deliver
  ---@diagnostic disable-next-line: duplicate-set-field
  url.fetch = function(_, _, _, callback)
    deliver = callback
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function() end

  local ok, err = pcall(function()
    for _, args in ipairs({
      { target = "https://example.invalid/x" },
      { target = "https://example.invalid/x", view = "tab" },
      { target = "https://example.invalid/x", base = other },
    }) do
      local label = vim.inspect(args)
      vim.cmd({ cmd = "edit", args = { other }, magic = { file = false, bar = false } })
      vim.cmd({ cmd = "edit", args = { one }, magic = { file = false, bar = false } })
      local source = api.nvim_get_current_buf()

      local result, run_err
      diff.run(args, {
        on_done = function(r, e)
          result, run_err = r, e
        end,
      })
      vim.cmd("bwipeout " .. source)
      assert(deliver, "the URL side was not asked for: " .. label)
      deliver({ "remote" })
      deliver = nil

      eq(result, nil, "no result " .. label)
      eq(run_err, "source buffer is no longer valid", label)
      eq(#api.nvim_list_wins(), 1, "no window opened " .. label)
      eq(vim.wo.diff, false, "the other file is not diffed " .. label)
      eq(require("diff.core.scratch").active_count(), 0, "nothing left behind " .. label)
      diff.clear()
      vim.cmd("silent! tabonly | silent! only | silent! %bwipeout!")
    end
  end)

  url.fetch, vim.notify = real_fetch, real_notify
  assert(ok, err)
end
