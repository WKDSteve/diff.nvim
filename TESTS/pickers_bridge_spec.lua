-- TESTS/pickers_bridge_spec.lua — core.pickers_bridge: optional
-- lib.nvim.pick adapter for select_fn.

return function(H)
  local eq, ok = H.eq, H.ok
  local bridge = require("diff.core.pickers_bridge")

  -- No provider is registered: resolve() is nil, even while an installed pickers.nvim could be
  -- required (it is reached only as a lib.nvim.pick provider).
  local saved_engines = package.loaded["pickers.engines"]
  package.loaded["pickers.engines"] = {
    load = function()
      return { pick_item = function() end }
    end,
  }
  local without = bridge.resolve()
  package.loaded["pickers.engines"] = saved_engines
  eq(without, nil, "resolve() is nil without a lib.nvim.pick provider")

  -- Through a lib.nvim.pick provider: the select goes to the provider, the chosen item comes back with its
  -- index, and a dismissal is reported.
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
end
