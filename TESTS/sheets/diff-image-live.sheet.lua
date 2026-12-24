-- Live check with the REAL images.nvim, section 9 (task diff.nvim/manual-checklist-run;
-- ALL/manual-test-checklists/diff.md): `:Diff target=<a>.png source=<b>.png` reaches images.nvim's own gallery, which
-- lays the two pictures out side by side, and a `view=`/`output=` passed along is ignored (no text diff, no hunk
-- message). Only the last step of images.nvim, writing the graphics to the terminal, is a recorder: a child editor
-- has no terminal that draws pictures, so how the gallery looks stays a person's check (`manual`). images.nvim comes
-- from $IMAGES_NVIM_DIR, .deps, a sibling or what lazy.nvim installed; a reported skip without it, and on Neovim 0.11,
-- where images.nvim sends nothing to the terminal. No feature.
return {
  id = "diff.image-live",
  title = "diff.nvim: an image pair goes to the real images.nvim gallery, side by side",
  task = "diff.nvim/manual-checklist-run",
  requires = {
    {
      lua = [[(function()
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        return _G.live_dir("images.nvim") ~= nil
      end)()]],
      reason = "images.nvim is not installed here",
    },
    {
      lua = [[vim.api.nvim_ui_send ~= nil]],
      reason = "images.nvim draws no pictures on Neovim 0.11 (nvim_ui_send came with 0.12)",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      _G.add_live("images.nvim")
      require("images").setup({ display = { assume_supported = true } })
      _G.drawn = {}
      require("images.terminal").draw_many = function(placements)
        _G.drawn[#_G.drawn + 1] = placements
        return #placements, {}
      end
      require("diff").setup(_G.NO_PICKERS)
      _G.sandbox()
      -- a real 1x1 PNG, twice
      local png = vim.base64.decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")
      for _, name in ipairs({ "a.png", "b.png" }) do
        local f = assert(io.open(name, "wb"))
        f:write(png)
        f:close()
      end
      _G.write("start.txt", { "x" })
      _G.open("start.txt")]],
      note = "the real images.nvim; only its terminal output records",
    },
    { keys = ":Diff target=a.png source=b.png view=inline output=stat<CR>" },
    { wait = [[#_G.drawn == 1]], timeout = 5000, note = "the gallery draws once" },
    { expect = [[#_G.drawn[1] == 2]], note = "both pictures" },
    {
      expect = [[_G.drawn[1][1].row == _G.drawn[1][2].row and _G.drawn[1][1].col < _G.drawn[1][2].col]],
      note = "side by side, one row",
    },
    {
      expect = [[_G.has(_G.drawn[1][1].file .. _G.drawn[1][2].file, "a.png")
        and _G.has(_G.drawn[1][1].file .. _G.drawn[1][2].file, "b.png")]],
      note = "the two files of the command",
    },
    {
      expect = [[#_G.diffwins() == 0 and #_G.wins() == 1 and not _G.noted("hunk")]],
      note = "view= and output= ignored: no text diff",
    },
    { expect = [[not _G.noted("images.nvim is not installed")]], note = "no warning" },
  },
  manual = {
    "With the real images.nvim in a terminal that shows pictures: :Diff target=<a>.png source=<b>.png shows the "
      .. "two pictures side by side and they read well",
  },
}
