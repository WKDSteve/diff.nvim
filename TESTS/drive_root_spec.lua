-- TESTS/drive_root_spec.lua -- a repository at the root of a drive ("C:/", "/"): its root ends in
-- "/" already, and a file of it is not outside of it. No git process: both runners are doubles.

return function(H)
  local eq = H.eq
  local git = require("diff.core.git")
  local history = require("diff.core.history")
  local lib_git = require("lib.nvim.git")

  local file = H.tmpdir() .. "one.txt"
  H.write_file(file, { "one" })
  -- the temp folder may lie below a link (macOS: /var -> /private/var), and `locate` follows it inside a repository
  file = vim.fs.normalize(assert(vim.uv.fs_realpath(file)), { expand_env = false })
  local abspath = git.locate(file)
  local root = abspath:match("^%a:/") or "/"
  local rel = abspath:sub(#root + 1)

  local saved = {
    repo_root = git.repo_root,
    show_async = lib_git.show_async,
    run_async = lib_git.run_async,
    executable = vim.fn.executable,
  }
  ---@type string|nil, string[]|nil
  local shown, logged
  ---@diagnostic disable-next-line: duplicate-set-field
  git.repo_root = function()
    return root
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  lib_git.show_async = function(_, path)
    shown = path
    return { stop = function() end }
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  lib_git.run_async = function(args)
    logged = args
    return { stop = function() end }
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.executable = function()
    return 1
  end

  local ok, err = pcall(function()
    local resolve_err, log_err
    git.resolve("git:HEAD", file, "target", function(_, e)
      resolve_err = e
    end)
    eq(resolve_err, nil, "git:HEAD")
    eq(shown, rel, "git show is asked for the path below the root")

    history.log(file, 1, function(_, e)
      log_err = e
    end)
    eq(log_err, nil, "history")
    eq(logged and logged[#logged], rel, "git log is asked for the path below the root")
  end)

  git.repo_root = saved.repo_root
  lib_git.show_async, lib_git.run_async = saved.show_async, saved.run_async
  vim.fn.executable = saved.executable
  assert(ok, err)
end
