-- Live check on the installed config: the preamble of ALL/manual-test-checklists/diff.md (task
-- diff.nvim/manual-checklist-run). In the real config, with no file open, :DiffHistory, :DiffProfile and :DiffBuffers
-- exist (an E492 would be a gap in the `cmd` of the config's plugin spec); after a file is open they still do, and
-- :DiffProfile runs. A skip on CI and where there is no installed config (`config = "user"`).
local COMMANDS = [[vim.fn.exists(":DiffHistory") == 2 and vim.fn.exists(":DiffProfile") == 2
  and vim.fn.exists(":DiffBuffers") == 2]]
return {
  id = "diff.real-config",
  title = "diff.nvim on the installed config: the three commands exist before and after a file is opened",
  task = "diff.nvim/manual-checklist-run",
  config = "user",
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    { wait = "package.loaded['lazy'] ~= nil", timeout = 30000, note = "the config started" },
    { expect = COMMANDS, note = "as the first thing: no E492 for any of the three" },
    { lua = [[vim.cmd.edit("README.md")]], note = "a file of the project" },
    {
      expect = COMMANDS,
      note = "after a file: all three are there (gitsuite.nvim pulls diff.nvim in)",
    },
    { keys = ":DiffProfile review<CR>", timeout = 20000 },
    {
      expect = [[not vim.fn.execute("messages"):find("E%d+:")]],
      note = "the command ran without an error",
    },
  },
}
