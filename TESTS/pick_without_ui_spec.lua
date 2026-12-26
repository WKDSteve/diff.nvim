-- TESTS/pick_without_ui_spec.lua
-- Without ui.nvim (and without pickers.nvim) `:Diff` without target= asks with `vim.ui.select`,
-- and `:checkhealth diff` says so.

return function(H)
  local modules = { "ui.kit", "ui.kit.confirm" }
  local saved = {}
  for _, name in ipairs(modules) do
    saved[name] = { package.loaded[name], package.preload[name] }
    package.loaded[name] = nil
    package.preload[name] = function()
      error("module '" .. name .. "' not found")
    end
  end
  local select, input, info = vim.ui.select, vim.ui.input, vim.health.info
  local asked
  vim.ui.select = function(items, _, on_choice)
    asked = items
    on_choice(nil, nil)
  end
  local said = {}
  vim.health.info = function(msg)
    said[#said + 1] = msg
  end

  local ran, err = pcall(function()
    require("diff").setup({ use_pickers_nvim = false })
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a" })
    require("diff.core").run("target=ask source=current")
    H.ok(asked and #asked > 1, "the target chooser comes up through vim.ui.select")
    -- the two prompts behind the chooser, and the buffer list of :DiffBuffers
    local prompts = {}
    vim.ui.input = function(opts, on_confirm)
      prompts[#prompts + 1] = opts.prompt
      on_confirm(nil)
    end
    for _, index in ipairs({ 2, 3 }) do -- "file path …", "buffer number …"
      vim.ui.select = function(items, _, on_choice)
        on_choice(items[index], index)
      end
      require("diff.core").run("target=ask source=current")
    end
    H.eq(table.concat(prompts, "|"), "File path: |Buffer number: ", "both prompts use vim.ui.input")

    vim.cmd("badd other.txt")
    vim.fn.bufload("other.txt")
    local listed
    vim.ui.select = function(items, _, on_choice)
      listed = items
      on_choice(nil, nil)
    end
    require("diff.core").run_buffers("")
    H.ok(
      listed and listed[1]:find("other.txt", 1, true),
      "the buffer list comes up through vim.ui.select"
    )

    require("diff.health").check()
    H.ok(table.concat(said, "\n"):find("vim.ui.select", 1, true), "health names the fallback")
  end)

  vim.ui.select, vim.ui.input, vim.health.info = select, input, info
  for _, name in ipairs(modules) do
    package.loaded[name], package.preload[name] = saved[name][1], saved[name][2]
  end
  assert(ran, err)
end
