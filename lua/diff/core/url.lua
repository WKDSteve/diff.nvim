---@module 'diff.core.url'
--- Resolve a `http(s)://…` specifier to fetched content lines, async.
---
--- Fetches a URL through `lib.nvim.net.curl.fetch_raw` (a direct argv exec via
--- `vim.system`, never a shell string) without blocking the editor. The
--- timeout is `vim.system`'s own: it kills the process from the outside — not
--- curl's `--max-time`, which can still hang under some network conditions
--- (e.g. a stalled TLS handshake). The HTTP status comes from the response's
--- status line, not from curl's exit code.
--- Never notifies — callers get `(lines, err)` through a callback, the same
--- shape `core/git.lua` uses and `core/resolve.lua` returns synchronously.
---
--- See docs/url-sources.md for requirements, configuration, and usage
--- examples (this is the one specifier type that talks to the network, so
--- it gets a dedicated write-up).

local M = {}

---Is `spec` an http(s):// URL specifier?
---@param spec any
---@return boolean
function M.is_url_spec(spec)
  if type(spec) ~= "string" then
    return false
  end
  return spec:sub(1, 7) == "http://" or spec:sub(1, 8) == "https://"
end

---Fetch a URL asynchronously and hand the result to `callback(lines, err)`.
---`callback` always runs on the main loop (scheduled), so it's safe to call
---notify/API functions from it directly.
---@param url string
---@param label string  "target"|"source" — used only in error text
---@param opts { timeout_ms: integer, max_bytes: integer }
---@param callback fun(lines: string[]|nil, err: string|nil): nil
---@return nil
function M.fetch(url, label, opts, callback)
  local timeout_ms = (type(opts) == "table" and type(opts.timeout_ms) == "number")
      and opts.timeout_ms
    or 10000
  -- A download needs both a timeout (above) and a byte limit, so an
  -- unexpectedly huge response can't be read entirely into memory. `curl`
  -- enforces this itself via `--max-filesize` (checked against a known
  -- Content-Length upfront where the server sends one -- true for every
  -- documented use case: raw.githubusercontent.com, gists, JSON APIs).
  local max_bytes = (type(opts) == "table" and type(opts.max_bytes) == "number") and opts.max_bytes
    or (10 * 1024 * 1024)

  if type(vim.system) ~= "function" then
    callback(nil, label .. ": URL sources require Neovim 0.10+ (vim.system)")
    return
  end
  if not require("lib.nvim.cross.executable").installed("curl") then
    -- The reason and this host's install command come out of
    -- docs/install.json. `lines`, not `check`: this module never notifies
    -- (see the header) -- the error travels back through `callback`, and a
    -- notification next to it would say the same thing twice.
    local ok_rt, rt = pcall(require, "lib.nvim.deps.require_tool")
    local why = ok_rt and table.concat(rt.lines("diff.nvim", "curl"), " ")
      or "curl executable not found on PATH"
    callback(nil, label .. ": " .. why)
    return
  end

  ---@param lines string[]|nil
  ---@param err string|nil
  local function finish(lines, err)
    callback(lines, err)
  end

  -- `-L`: redirects are followed (raw.githubusercontent.com, gists). fetch_raw hands back the final
  -- response, so an HTTP error is a status here and no longer curl's `--fail` exit code 22.
  -- `-g`: the URL is taken as it is. curl reads `[1-3]` and `{a,b}` in it as a pattern: `?id[]=1` fails, and
  -- `{a,b}` fetches two documents and puts them into one.
  local ok, err_start = pcall(require("lib.nvim.net.curl").fetch_raw, url, {
    raw_args = { "-L", "-g" },
    timeout_ms = timeout_ms,
    max_bytes = max_bytes,
  }, function(ok_req, resp, raw)
    if not ok_req then
      local code = type(raw) == "table" and raw.code or nil
      local msg
      if code == 124 then
        msg = string.format("timed out after %dms fetching %s", timeout_ms, url)
      elseif code == 63 then
        msg = string.format("response exceeds max_bytes limit (%d bytes)", max_bytes)
      elseif type(resp) == "string" and vim.trim(resp) ~= "" then
        msg = vim.trim(resp)
      else
        msg = "curl exited with code " .. tostring(code)
      end
      finish(nil, label .. ": " .. msg)
      return
    end
    if resp.status < 200 or resp.status >= 300 then
      local text = resp.status_text ~= "" and (" " .. resp.status_text) or ""
      finish(nil, ("%s: HTTP %d%s fetching %s"):format(label, resp.status, text, url))
      return
    end
    -- split_lines drops curl's trailing newline and any CR a CRLF-served
    -- document carries, so line counts and contents match readfile()/buffer
    -- content -- see resolve.split_lines.
    finish(require("diff.core.resolve").split_lines(resp.body or ""), nil)
  end)
  if not ok then
    finish(nil, label .. ": failed to start curl: " .. tostring(err_start))
  end
end

return M
