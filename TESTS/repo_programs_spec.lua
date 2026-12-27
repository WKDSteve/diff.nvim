-- TESTS/repo_programs_spec.lua — a repository whose own configuration names a program (`gpg.program` with
-- `log.showSignature`): looking at the history of a file does not start it. Real git in a temp repository.

return function(H)
  local eq, ok = H.eq, H.ok
  if vim.fn.has("win32") == 1 or vim.fn.executable("git") == 0 then
    print("n/a  needs git and a shell script as a program")
    return
  end
  if not pcall(require, "lib.nvim.git.safe") then
    print("n/a  this lib.nvim has no lib.nvim.git.safe")
    return
  end
  local base = vim.fs.normalize(assert(vim.uv.fs_realpath(H.tmpdir())))
  local repo, marker = base .. "/repo", base .. "/ran"

  local function git(...)
    local argv = { "git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com" }
    -- maintenance.auto: no `git maintenance` child behind each commit (one more process each)
    vim.list_extend(argv, { "-c", "commit.gpgsign=false", "-c", "maintenance.auto=false", ... })
    local res = vim.system(argv):wait()
    assert(res.code == 0, res.stderr)
    return vim.trim(res.stdout)
  end

  H.write_file(repo .. "/a.txt", { "one" })
  git("init", "-q")
  git("add", ".")
  git("commit", "-qm", "first")
  -- the same commit with a signature: git asks the program about it
  H.write_file(base .. "/commit", {
    "tree " .. git("rev-parse", "HEAD^{tree}"),
    "author t <t@example.com> 1700000000 +0000",
    "committer t <t@example.com> 1700000000 +0000",
    "gpgsig -----BEGIN PGP SIGNATURE-----",
    " ",
    " none",
    " -----END PGP SIGNATURE-----",
    "",
    "signed",
  })
  git("reset", "-q", "--hard", git("hash-object", "-t", "commit", "-w", base .. "/commit"))
  H.write_file(base .. "/gpg.sh", { "#!/bin/sh", ": > '" .. marker .. "'", "exit 1" })
  assert(vim.uv.fs_chmod(base .. "/gpg.sh", 448)) -- 0700
  git("config", "gpg.program", base .. "/gpg.sh")
  git("config", "log.showSignature", "true")

  git("log", "-1")
  ok(vim.uv.fs_stat(marker) ~= nil, "a plain git log runs it: the case tests what it says")
  vim.fn.delete(marker)

  local entries, err, done
  require("diff.core.history").log(repo .. "/a.txt", 50, function(e, why)
    entries, err, done = e, why, true
  end)
  vim.wait(15000, function()
    return done
  end, 10)
  eq(entries and #entries, 1, "the history is listed: " .. tostring(err))
  eq(entries and entries[1].subject, "signed", "with the commit")
  eq(vim.uv.fs_stat(marker), nil, "the program of the repository did not run")
end
