-- Live check with the REAL gitsigns.nvim, section 16 (task diff.nvim/manual-checklist-run;
-- ALL/manual-test-checklists/diff.md): the cursor on a changed hunk of a file in a throwaway git repository, `gh`
-- shows gitsigns' inline hunk preview. gitsigns is no dependency of the suite: the sheet takes it from
-- $GITSIGNS_NVIM_DIR, .deps, a sibling or what lazy.nvim installed, and is a reported skip without it.
-- No feature: it runs only where gitsigns is installed. `diff-gh` checks the key without gitsigns.
local INLINE = [[(function()
  for name, ns in pairs(vim.api.nvim_get_namespaces()) do
    if name:find("gitsigns", 1, true) and name:find("inline", 1, true) then
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
        if m[4].virt_lines then
          -- the old line in chunks (gitsigns marks the changed words apart): their text, joined
          local out = {}
          for _, line in ipairs(m[4].virt_lines) do
            for _, chunk in ipairs(line) do
              out[#out + 1] = chunk[1]
            end
          end
          return table.concat(out)
        end
      end
    end
  end
  return ""
end)()]]

return {
  id = "diff.gh-live",
  title = "diff.nvim: gh opens gitsigns' inline hunk preview (real gitsigns)",
  task = "diff.nvim/manual-checklist-run",
  requires = {
    {
      lua = [[(function()
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        return _G.live_dir("gitsigns.nvim") ~= nil
      end)()]],
      reason = "gitsigns.nvim is not installed here",
    },
    { lua = [[vim.fn.executable("git") == 1]], reason = "git is not installed" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      _G.add_live("gitsigns.nvim")
      require("gitsigns").setup({ update_debounce = 50 })
      require("diff").setup(_G.NO_PICKERS)
      _G.history_repo()
      _G.open("a.txt")]],
      note = "gitsigns, then diff.nvim (its gh); a.txt committed in a throwaway repository",
    },
    {
      expect = [[_G.has(vim.fn.execute("verbose nmap gh"), "[diff] Git hunk peek")]],
      note = "gh is diff's",
    },
    { wait = [[vim.b.gitsigns_status_dict ~= nil]], timeout = 10000, note = "gitsigns attached" },
    { keys = "3Gccversion changed<Esc>", note = "change line 3, do not save" },
    {
      wait = [[#(require("gitsigns").get_hunks() or {}) == 1]],
      timeout = 10000,
      note = "gitsigns sees the hunk",
    },
    { keys = "gh" },
    { wait = INLINE .. [[ ~= ""]], timeout = 5000, note = "gitsigns' inline preview opens" },
    {
      expect = INLINE .. [[:find("version 5", 1, true) ~= nil]],
      note = "it shows the committed line",
    },
    { expect = [[not _G.noted("requires gitsigns")]], note = "no toast about a missing gitsigns" },
    {
      expect = [[vim.api.nvim_get_current_line() == "version changed"]],
      note = "the buffer keeps its text",
    },
  },
}
