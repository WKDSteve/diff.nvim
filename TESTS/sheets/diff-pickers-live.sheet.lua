-- Live check with the REAL pickers.nvim and its telescope and snacks engines, section 11 (task
-- diff.nvim/manual-checklist-run; ALL/manual-test-checklists/diff.md): bare `:Diff` asks through the engine, `<Esc>`
-- closes it, nothing opens, and the editor is not stuck: the next `:Diff` asks again. The `[diff] Diff cancelled`
-- toast may be absent here (the engines give no cancel signal, docs and lua/diff/core/pickers_bridge.lua); the sheet
-- does not ask for it. The plugins come from $<NAME>_DIR, .deps, siblings or what lazy.nvim installed; a reported skip
-- without them. No feature: it runs only where they are installed.
local function engine(name, ft)
  local open = ([[(function()
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == %q then
        return true
      end
    end
    return false
  end)()]]):format(ft)
  return {
    {
      lua = ([[_G.only(); _G.open("a.txt"); require("pickers.config").get().engine = %q]]):format(
        name
      ),
    },
    { keys = ":Diff<CR>", note = name .. ": bare :Diff" },
    { wait = open, timeout = 10000, note = name .. ": the engine's picker asks" },
    { input = "<Esc>" },
    { wait = [[vim.fn.mode() == "n"]], note = "out of Insert mode" },
    { input = "<Esc>", note = "Insert mode first, then the picker" },
    { wait = "not " .. open, timeout = 5000, note = name .. ": <Esc> closes it" },
    { expect = [[#_G.diffwins() == 0 and #_G.wins() == 1]], note = name .. ": nothing opened" },
    { expect = [[vim.fn.mode() == "n"]], note = name .. ": back in Normal mode" },
    { keys = ":Diff<CR>", note = name .. ": the next :Diff" },
    { wait = open, timeout = 10000, note = name .. ": asks again, nothing hung" },
    { input = "<Esc>" },
    { wait = [[vim.fn.mode() == "n"]], note = "out of Insert mode" },
    { input = "<Esc>" },
    { wait = "not " .. open, timeout = 5000 },
  }
end

local steps = {
  {
    lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
    _G.add_live("plenary.nvim", "telescope.nvim", "snacks.nvim", "pickers.nvim")
    require("pickers").setup({ engine = "telescope" })
    require("snacks").setup({ picker = { enabled = true } })
    require("diff").setup({})
    _G.sandbox()
    _G.write("a.txt", { "one", "two" })
    _G.write("b.txt", { "one", "TWO" })]],
    note = "pickers.nvim with telescope and snacks; diff.nvim with use_pickers_nvim at its default",
  },
  {
    expect = [[type(require("diff.core.pickers_bridge").resolve()) == "function"]],
    note = "diff.nvim found pickers.nvim",
  },
}
-- A sheet file loads without the standard library's iterators: plain counting loops.
local list_part =
  { engine("telescope", "TelescopePrompt"), engine("snacks", "snacks_picker_input") }
for i_part = 1, #list_part do
  local part = list_part[i_part]
  for i_step = 1, #part do
    steps[#steps + 1] = part[i_step]
  end
end

return {
  id = "diff.pickers-live",
  title = "diff.nvim: bare :Diff through pickers.nvim (telescope, snacks): <Esc> cancels, nothing hangs",
  task = "diff.nvim/manual-checklist-run",
  requires = {
    {
      lua = [[(function()
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        for _, name in ipairs({ "plenary.nvim", "telescope.nvim", "snacks.nvim", "pickers.nvim" }) do
          if not _G.live_dir(name) then
            return false
          end
        end
        return true
      end)()]],
      reason = "pickers.nvim, telescope.nvim, plenary.nvim or snacks.nvim is not installed here",
    },
  },
  steps = steps,
}
