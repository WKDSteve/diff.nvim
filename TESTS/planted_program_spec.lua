-- TESTS/planted_program_spec.lua: a git or curl that is only in the current folder does not count as installed.
--
-- `executable()` says yes on Windows for a file of the current folder: a cloned project with a `git.cmd` would pass
-- the "is it there?" question. Nothing is started and nothing is fetched here: the starts are only recorded.

return function(H)
  if vim.fn.has("win32") ~= 1 then
    print("n/a  only Windows looks into the current folder")
    return
  end
  local executable = require("lib.nvim.cross.executable")

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root .. "/empty", "p")
  vim.fn.writefile({}, root .. "/git.cmd")
  vim.fn.writefile({}, root .. "/curl.cmd")

  local cwd, shell, path = vim.fn.getcwd(), vim.o.shell, vim.env.PATH
  -- `executable()` looks into the folder with cmd.exe as 'shell' (the default on Windows), and not with the
  -- variable that the editor of a Claude session sets
  local opt_out = vim.env.NoDefaultCurrentDirectoryInExePath
  local real =
    { system = vim.system, health = vim.health, curl = package.loaded["lib.nvim.net.curl"] }
  local started = {}
  vim.system = function(argv)
    started[#started + 1] = argv[1]
    error("nothing is started in this spec")
  end
  package.loaded["lib.nvim.net.curl"] = {
    fetch_raw = function()
      started[#started + 1] = "curl"
    end,
  }
  vim.env.NoDefaultCurrentDirectoryInExePath = nil
  vim.o.shell = "cmd.exe"
  -- nothing on the search path (an empty PATH would not search anywhere at all)
  vim.env.PATH = root .. "/empty"
  vim.uv.chdir(root)
  executable.clear()

  local ok, err = pcall(function()
    H.eq(vim.fn.executable("git"), 1, "the gap: executable() counts the file of the folder")

    local reasons = {}
    local function answer(name)
      return function(_, why)
        reasons[name] = why
      end
    end
    require("diff.core.git").resolve("git:HEAD", root .. "/a.txt", "target", answer("git"))
    require("diff.core.history").log(root .. "/a.txt", 5, answer("history"))
    require("diff.core.url").fetch("http://127.0.0.1:1/x", "target", {}, answer("url"))
    H.ok(
      tostring(reasons.git):find("git executable not found", 1, true),
      "git:<rev> says git is missing: " .. tostring(reasons.git)
    )
    H.ok(
      tostring(reasons.history):find("git executable not found", 1, true),
      "the file history says git is missing: " .. tostring(reasons.history)
    )
    H.ok(
      tostring(reasons.url):find("curl", 1, true),
      "a URL source says curl is missing: " .. tostring(reasons.url)
    )

    local report = {}
    vim.health = setmetatable({}, {
      __index = function()
        return function(msg)
          report[#report + 1] = tostring(msg)
        end
      end,
    })
    require("diff.health").check()
    local text = table.concat(report, "\n")
    H.ok(text:find("git executable not on PATH", 1, true), "health says git is missing")
    H.ok(text:find("curl executable not on PATH", 1, true), "health says curl is missing")
    H.eq(table.concat(started, " "), "", "nothing was started or fetched")
  end)

  vim.system, vim.health = real.system, real.health
  package.loaded["lib.nvim.net.curl"] = real.curl
  vim.uv.chdir(cwd)
  vim.env.PATH, vim.o.shell = path, shell
  vim.env.NoDefaultCurrentDirectoryInExePath = opt_out
  executable.clear()
  vim.fn.delete(root, "rf")
  if not ok then
    error(err, 0)
  end
end
