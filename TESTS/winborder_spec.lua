-- TESTS/winborder_spec.lua — the float of `view=float`: the border is 'winborder' when the user has set it, else ours.

return function(H)
  if vim.fn.exists("&winborder") == 0 then
    print("n/a  'winborder' came with Neovim 0.11")
    return
  end
  ---@param win integer
  ---@return string
  local function corner(win)
    local border = vim.api.nvim_win_get_config(win).border
    return type(border) == "table" and border[1] or tostring(border)
  end

  local function buffer(lines)
    local buf = H.scratch()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    return buf
  end
  local a, b = buffer({ "one", "two" }), buffer({ "one", "TWO" })

  local saved = vim.o.winborder
  local ok, err = pcall(function()
    for option, want in pairs({ [""] = "╭", double = "╔" }) do
      vim.o.winborder = option
      local seen
      require("diff.core").run(string.format("source=%d target=%d view=float", a, b), nil, {
        on_done = function(result)
          seen = result
        end,
      })
      H.eq(corner(seen.windows[1]), want, "'winborder' is '" .. option .. "'")
      vim.api.nvim_win_close(seen.windows[1], true)
      require("diff.core.scratch").discard(seen.buffers[1])
    end
  end)
  vim.o.winborder = saved
  if not ok then
    error(err, 0)
  end
end
