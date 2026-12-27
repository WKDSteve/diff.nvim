-- TESTS/path_names_spec.lua — names that are ordinary on Linux, against the real git: a pattern
-- (`*.txt`, `[1].txt`), a variable (`$HOME.md`), a quote or a backslash in a file name, a file reached
-- through a link (dotfiles), a linked file in a directory diff, a killed git.

return function(H)
  local eq, ok = H.eq, H.ok
  if vim.fn.executable("git") == 0 then
    print("n/a  git is not installed")
    return
  end
  local windows = vim.fn.has("win32") == 1
  local git = require("diff.core.git")
  local history = require("diff.core.history")

  local base = vim.fs.normalize(assert(vim.uv.fs_realpath(H.tmpdir())))
  local repo = base .. "/repo"

  local function run_git(...)
    local argv = { "git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com" }
    -- maintenance.auto: no `git maintenance` child behind each commit (one more process each)
    vim.list_extend(argv, { "-c", "commit.gpgsign=false", "-c", "maintenance.auto=false", ... })
    local res = vim.system(argv):wait()
    assert(res.code == 0, res.stderr)
  end

  ---@param start fun(cb: fun(value: any, err: string|nil))
  local function await(start)
    local got
    start(function(value, err)
      got = { value, err }
    end)
    vim.wait(15000, function()
      return got ~= nil
    end, 10)
    return got[1], got[2]
  end

  local names = { "1.txt", "[1].txt", "$HOME.md" }
  if not windows then
    -- no file can have these names on Windows
    vim.list_extend(names, { "*.txt", 'q"t.md', "b\\s.md" })
  end
  for _, name in ipairs(names) do
    H.write_file(repo .. "/sub/" .. name, { "one " .. name })
  end
  run_git("init", "-q")
  run_git("add", ".")
  run_git("commit", "-qm", "all")
  for _, name in ipairs(names) do
    H.write_file(repo .. "/sub/" .. name, { "two " .. name })
    run_git("commit", "-qam", "only " .. name)
  end

  -- the file itself, its history, and the diff target a history entry makes
  local function check(path, name)
    local lines, err = await(function(cb)
      git.resolve("git:HEAD", path, "target", cb)
    end)
    eq(lines and lines[1], "two " .. name, "git:HEAD of " .. path .. " " .. tostring(err))
    local entries, log_err = await(function(cb)
      history.log(path, 50, cb)
    end)
    eq(entries and #entries, 2, "two commits touch " .. path .. " " .. tostring(log_err))
    eq(entries[1].subject, "only " .. name, "the newest of them")
    eq(entries[1].path, "sub/" .. name, "its path is the plain name")
  end
  for _, name in ipairs(names) do
    check(repo .. "/sub/" .. name, name)
  end

  -- a link needs a privilege on Windows
  if not windows then
    assert(vim.uv.fs_symlink(repo .. "/sub", base .. "/folder"))
    assert(vim.uv.fs_symlink(repo .. "/sub/1.txt", base .. "/linked.txt"))
    check(base .. "/folder/1.txt", "1.txt")
    check(base .. "/linked.txt", "1.txt")
  end

  eq(
    history.parse('\1a\31a\31d\31n\31s\nR100\t"o\\tld.md"\t"\\303\\234.md"')[1].path,
    "Ü.md",
    "a quoted name with octal bytes"
  )

  -- a killed git: code 0 and a signal, not "no history"
  local real_system = vim.system
  -- Test double over a typed surface; restored right after the case.
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(_, _, cb)
    vim.schedule(function()
      cb({ code = 0, signal = 9, stdout = "", stderr = "" })
    end)
    return {}
  end
  local _, killed = await(function(cb)
    history.log(repo .. "/sub/1.txt", 5, cb)
  end)
  vim.system = real_system
  eq(killed, "git log failed", "a killed git is a failure")

  if windows then
    return
  end

  -- directory diff: a linked file counts, a linked folder is not walked
  H.write_file(base .. "/a/plain.txt", { "same" })
  H.write_file(base .. "/b/plain.txt", { "same" })
  assert(vim.uv.fs_symlink(repo .. "/sub/1.txt", base .. "/b/new.txt"))
  assert(vim.uv.fs_symlink(base .. "/b", base .. "/b/loop"))
  require("diff").run({ source = base .. "/a", target = base .. "/b", output = "buffer" })
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  ok(text:find("A  .*new%.txt"), "a linked file is listed: " .. text)
  ok(not text:find("loop", 1, true), "a linked folder is not walked")
end
