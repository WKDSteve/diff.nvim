-- TESTS/url_stub_spec.lua — core.url without a real curl process.
--
-- url_spec.lua covers `is_url_spec` and two guard clauses, then does a
-- best-effort *live* round-trip. That last part is the only network access in
-- this suite and it is deliberately skipped rather than failed when offline --
-- which means everything it was meant to prove is unproven on a CI runner
-- without egress. This spec closes that: `vim.system` is replaced with a
-- double, so the argv curl would have been given, the byte limit, the timeout
-- kill, and every non-zero-exit branch are asserted deterministically and
-- without a single packet leaving the machine.

return function(H)
  local eq, ok = H.eq, H.ok

  local saved_system = vim.system
  local saved_executable = vim.fn.executable

  -- Test double over a typed surface; restored at the end of the spec.
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.executable = function(name)
    if name == "curl" then
      return 1
    end
    return saved_executable(name)
  end

  ---@return table
  local function fresh_url()
    package.loaded["diff.core.url"] = nil
    return require("diff.core.url")
  end

  ---@param u string
  ---@param opts table|nil
  ---@return string[]|nil lines, string|nil err, boolean done
  local function await(u, opts, url)
    local mod = url or require("diff.core.url")
    local done, lines, err = false, nil, nil
    mod.fetch(u, "target", opts or {}, function(l, e)
      lines, err, done = l, e, true
    end)
    vim.wait(5000, function()
      return done
    end, 5)
    return lines, err, done
  end

  ---A curl `-i` answer: status line, blank line, body (what lib.nvim.net.curl.fetch_raw parses).
  ---@param status integer
  ---@param body string
  ---@param reason? string
  ---@return string
  local function http(status, body, reason)
    return ("HTTP/1.1 %d %s\r\ncontent-type: text/plain\r\n\r\n%s"):format(
      status,
      reason or "OK",
      body
    )
  end

  ---Install a `vim.system` double replying with `res`; returns an argv getter.
  ---@param res table
  ---@return fun(): string[]|nil
  local function stub_system(res)
    local captured = nil
    -- Test double over a typed surface; restored at the end of the spec.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(cmd, _opts, cb)
      captured = cmd
      vim.schedule(function()
        cb(res)
      end)
      return { kill = function() end }
    end
    return function()
      return captured
    end
  end

  -- argv shape ---------------------------------------------------------------
  do
    local get = stub_system({ code = 0, stdout = http(200, "alpha\nbeta\n"), stderr = "" })
    local url = fresh_url()
    local lines, err = await("https://example.invalid/a.txt", { max_bytes = 4321 }, url)

    local argv = get()
    ok(argv ~= nil, "fetch() spawned something")
    eq(
      (argv[1] or ""):match("[^/\\]*$"):match("^[^.]*"),
      "curl",
      "argv[1] is the bare binary, never a shell string"
    )
    eq(argv[#argv], "https://example.invalid/a.txt", "the URL is the last element, unquoted")

    local flags = {}
    for _, a in ipairs(argv) do
      flags[a] = true
    end
    ok(flags["-sS"], "-sS: curl's progress meter would corrupt stdout, errors stay")
    ok(flags["-i"], "-i: the status line comes from the response, not from curl's exit code")
    ok(flags["-L"], "-L: redirects are followed")
    ok(flags["-g"], "-g: brackets and braces of a URL are not a curl pattern")

    -- The byte cap has to arrive as the *configured* value, not curl's own
    -- default -- an unbounded response is read entirely into memory.
    local max_idx
    for i, a in ipairs(argv) do
      if a == "--max-filesize" then
        max_idx = i
      end
    end
    ok(max_idx ~= nil, "--max-filesize is passed")
    eq(argv[max_idx + 1], "4321", "--max-filesize carries opts.max_bytes, as a string")

    eq(err, nil, "a clean exit reports no error")
    eq(table.concat(lines or {}, "|"), "alpha|beta", "stdout becomes the content lines")
  end

  -- Defaults when opts is absent or of the wrong shape ------------------------
  do
    local get = stub_system({ code = 0, stdout = http(200, "x\n"), stderr = "" })
    local url = fresh_url()
    ---@diagnostic disable-next-line: param-type-mismatch
    await("https://example.invalid/b", "not a table", url)
    local argv = get()
    local max_idx
    for i, a in ipairs(argv) do
      if a == "--max-filesize" then
        max_idx = i
      end
    end
    eq(argv[max_idx + 1], tostring(10 * 1024 * 1024), "a junk opts falls back to the 10MiB default")
  end

  -- CRLF normalization -------------------------------------------------------
  -- A CRLF-served document left alone makes two identical sides differ in
  -- every single line, which renders as a plausible diff rather than a bug.
  do
    stub_system({ code = 0, stdout = http(200, "one\r\ntwo\r\n"), stderr = "" })
    local url = fresh_url()
    local lines = await("https://example.invalid/crlf", {}, url)
    eq(table.concat(lines or {}, "|"), "one|two", "a CRLF response yields buffer-shaped lines")
  end

  -- Non-zero exits -----------------------------------------------------------
  do
    local url

    -- 63 is curl's own --max-filesize refusal; it gets a message naming the
    -- limit, because "exited with code 63" is unactionable.
    stub_system({ code = 63, stdout = "", stderr = "" })
    url = fresh_url()
    local _, e63 = await("https://example.invalid/big", { max_bytes = 99 }, url)
    eq(e63, "target: response exceeds max_bytes limit (99 bytes)", "code 63 names the byte limit")

    -- An HTTP error is a status of the answer (curl itself exits 0), named with its reason and the URL.
    stub_system({ code = 0, stdout = http(404, "<html>nope</html>", "Not Found"), stderr = "" })
    url = fresh_url()
    local l404, e404 = await("https://example.invalid/missing", {}, url)
    eq(l404, nil, "a 404 yields no lines, not the error page")
    eq(
      e404,
      "target: HTTP 404 Not Found fetching https://example.invalid/missing",
      "an HTTP failure names status, reason and URL"
    )

    -- Anything else with stderr surfaces curl's own words, trimmed.
    stub_system({ code = 6, stdout = "", stderr = "curl: (6) Could not resolve host\n" })
    url = fresh_url()
    local _, e6 = await("https://example.invalid/nohost", {}, url)
    eq(
      e6,
      "target: curl: (6) Could not resolve host",
      "a transport failure surfaces curl's message, trimmed"
    )

    -- Anything else without stderr still names the code.
    stub_system({ code = 7, stdout = "", stderr = "" })
    url = fresh_url()
    local _, e7 = await("https://example.invalid/down", {}, url)
    eq(e7, "target: curl exited 7", "a silent failure still names the exit code")
  end

  -- Timeout ------------------------------------------------------------------
  -- The timeout is vim.system's own (`timeout`, which kills the process from outside), not curl's
  -- --max-time. The double reports what vim.system reports for a killed process: code 124.
  do
    local seen_opts
    -- Test double over a typed surface; restored at the end of the spec.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(_cmd, o, cb)
      seen_opts = o
      vim.schedule(function()
        cb({ code = 124, signal = 15, stdout = "", stderr = "" })
      end)
      return { kill = function() end }
    end
    local url = fresh_url()
    local lines, err, done = await("https://example.invalid/slow", { timeout_ms = 80 }, url)
    ok(done, "a killed process still ends the fetch")
    eq(lines, nil, "a timed-out fetch produces no lines")
    eq(seen_opts and seen_opts.timeout, 80, "the budget is handed to vim.system as its timeout")
    ok(err and err:find("timed out after 80ms", 1, true) ~= nil, "the timeout names its own budget")
    ok(
      err and err:find("https://example.invalid/slow", 1, true) ~= nil,
      "and the URL it gave up on"
    )
  end

  -- A real process that never answers (a stalled handshake) is ended by the timeout ----
  -- The listener accepts and then says nothing, which is what a stalled TLS handshake looks like to curl.
  do
    vim.system = saved_system
    if saved_executable("curl") ~= 1 then
      print("n/a  no real curl on this machine")
    else
      local uv = vim.uv or vim.loop
      local server = assert(uv.new_tcp())
      assert(server:bind("127.0.0.1", 0))
      local clients = {}
      server:listen(8, function()
        local c = uv.new_tcp()
        server:accept(c)
        clients[#clients + 1] = c
      end)
      local port = server:getsockname().port
      local url = fresh_url()
      local started = uv.hrtime()
      local lines, err, done =
        await("https://127.0.0.1:" .. port .. "/hang", { timeout_ms = 400 }, url)
      local elapsed_ms = (uv.hrtime() - started) / 1e6
      for _, c in ipairs(clients) do
        c:close()
      end
      server:close()
      ok(done, "a hung handshake ends the fetch")
      eq(lines, nil, "with no lines")
      ok(
        err and err:find("timed out after 400ms", 1, true) ~= nil,
        "reported as the timeout: " .. tostring(err)
      )
      ok(elapsed_ms < 4000, "and promptly (" .. math.floor(elapsed_ms) .. " ms)")
    end
  end

  -- The spawn itself throwing is reported, never propagated -------------------
  do
    -- Test double over a typed surface; restored at the end of the spec.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function()
      error("ENOENT")
    end
    local url = fresh_url()
    local lines, err, done = await("https://example.invalid/x", {}, url)
    ok(done, "a throwing spawn still calls back")
    eq(lines, nil, "a throwing spawn produces no lines")
    ok(
      err and err:find("failed to start curl", 1, true) ~= nil,
      "a throwing spawn is reported as our own error"
    )
  end

  vim.system = saved_system
  vim.fn.executable = saved_executable
  package.loaded["diff.core.url"] = nil
end
