-- Live sheet: section 8 of ALL/manual-test-checklists/diff.md with a real https:// URL ("TLS, redirect, a proxy if
-- there is one", task diff.nvim/manual-checklist-run). `diff-url` serves a local server; this one goes to the real
-- network: a local file against https://example.com/ (a page kept for this, its title "Example Domain"), through the
-- real curl of the machine. A path that does not exist on the same host is an error and opens nothing (control: a
-- 200 means something).
-- Runs only with `testing sheets run --live`; in the suite, without --live and under CI it is a reported skip
-- (testing.nvim docs/SHEETS.md, "Live sheets"). No live.env: no key, only the network.
return {
  id = "diff.url-live",
  title = "diff.nvim: a real https:// URL opens a diff like a local file, a missing page is an error",
  task = "diff.nvim/manual-checklist-run",
  engine = "rpc",
  sizes = { { rows = 24, cols = 80 } },
  live = {
    hosts = { "example.com" },
    programs = { "curl" },
    cost = "two GET requests to example.com, no key",
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      require("diff").setup(_G.NO_PICKERS)
      _G.sandbox()
      _G.write("local.txt", { "one", "two", "three" })
      _G.open("local.txt")]],
      note = "a local file open",
    },
    {
      keys = [[:Diff source=local.txt target=https://example.com/<CR>]],
      note = "diff against the real https page",
    },
    {
      wait = [[#_G.diffwins() == 2]],
      timeout = 30000,
      note = "the diff opens once the page is there",
    },
    {
      expect = [[_G.has(_G.text(_G.buf_named("[Diff:target]")), "Example Domain")]],
      note = "the body of the real page",
    },
    {
      expect = [[_G.has(_G.text(_G.buf_named("[Diff:source]")), "three")]],
      note = "the local file on the other side",
    },
    { lua = [[_G.only(); _G.open("local.txt")]] },
    {
      keys = [[:Diff source=local.txt target=https://example.com/no-such-page-of-the-sheet<CR>]],
      note = "a missing page",
    },
    { wait = [[_G.noted("404")]], timeout = 30000, note = "a clear error" },
    {
      expect = [[#_G.diffwins() == 0 and _G.buf_named("[Diff:target]") == nil]],
      note = "the error page is not diffed",
    },
  },
}
