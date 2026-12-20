-- TESTS/pickers_bridge_spec.lua — core.pickers_bridge: optional
-- pickers.nvim adapter for select_fn.

return function(H)
  local eq, ok = H.eq, H.ok
  local bridge = require("diff.core.pickers_bridge")

  -- pickers.nvim is not on rtp/package.path yet in this process: resolve()
  -- must return nil, never error.
  local without = bridge.resolve()
  eq(without, nil, "resolve() is nil when pickers.nvim is not installed")

  -- Through a lib.nvim.pick provider: the select goes to the provider, the chosen item comes back with its
  -- index, and a dismissal is reported (the old direct adapter had no cancel signal).
  local pick = require("lib.nvim.pick")
  local fake = pick.testing.fake()
  local via = bridge.resolve()
  ok(
    type(via) == "function",
    "resolve() is a function while a lib.nvim.pick provider is registered"
  )

  local got
  via({ "alpha", "beta", "beta" }, { prompt = "Pick:" }, function(item, idx)
    got = { item = item, idx = idx }
  end)
  eq(fake.calls[#fake.calls].op, "select", "the call reaches the provider as a select")
  eq(fake.calls[#fake.calls].opts.prompt, "Pick:", "the caller's prompt is forwarded")
  fake:choose(3)
  eq(got.item, "beta", "the chosen item comes back")
  eq(got.idx, 3, "with its index, equal texts staying apart")

  got = nil
  via({ "a" }, nil, function(item, idx)
    got = { item = item, idx = idx, called = true }
  end)
  eq(fake.calls[#fake.calls].opts.prompt, "Select:", "a missing prompt falls back to a default")
  fake:cancel()
  ok(got and got.called, "a dismissal calls back")
  eq(got.item, nil, "with no item")
  eq(got.idx, nil, "and no index")
  fake:restore()
  eq(bridge.resolve(), nil, "resolve() is nil again once the provider is gone")

  -- Best-effort: add a sibling pickers.nvim checkout to rtp. If it's not
  -- present, the nil-fallback check above already covers the module's core
  -- contract, and the adapter half is reported as n/a.
  local candidate = vim.fs.normalize(vim.fn.getcwd() .. "/../pickers.nvim")
  if vim.fn.isdirectory(candidate .. "/lua/pickers") ~= 1 then
    print("n/a  pickers.nvim adapter: no sibling checkout ../pickers.nvim")
    return
  end
  -- Both are put back at the end: the sibling checkout must not stay on the search path for
  -- whatever runs after this file in the same process.
  local saved_rtp, saved_path = vim.o.runtimepath, package.path
  local saved_loaded = {}
  for name in pairs(package.loaded) do
    saved_loaded[name] = true
  end
  vim.opt.rtp:append(candidate)
  package.path = table.concat({
    candidate .. "/lua/?.lua",
    candidate .. "/lua/?/init.lua",
    package.path,
  }, ";")

  -- pickers.nvim is now resolvable, but this headless test environment has
  -- no telescope.nvim/fzf-lua/snacks.nvim installed, so no engine is
  -- available either — resolve() must still degrade to nil, never error.
  -- pickers.engines.load() notifies (by design) when it finds nothing; that
  -- notification is expected noise here, not a test failure — silence it.
  local saved_notify = vim.notify
  -- Test double over a typed surface; restored right after the case.
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function() end
  local call_ok, result = pcall(bridge.resolve)
  vim.notify = saved_notify
  ok(call_ok, "resolve() does not throw when pickers.nvim has no usable engine")
  ok(
    result == nil or type(result) == "function",
    "resolve() returns nil or a function, never anything else"
  )

  -- Undo the search path additions and forget what was loaded through them.
  vim.o.runtimepath = saved_rtp
  package.path = saved_path
  for name in pairs(package.loaded) do
    if not saved_loaded[name] and (name == "pickers" or name:find("^pickers%.")) then
      package.loaded[name] = nil
    end
  end
end
