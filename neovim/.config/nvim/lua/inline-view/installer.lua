local Cache = require('inline-view.cache')
local Config = require('inline-view.config')
local Renderer = require('inline-view.renderer')
local Smiles = require('inline-view.renderers.smiles')
local Util = require('inline-view.util')

local state = require('inline-view.state')
local notify = Util.notify
local non_empty = Util.non_empty

local VENV_DIR = Config.venv_dir()
local VENV_PY = Config.venv_py()

local Installer = {}

---@param py string
---@return boolean
local function is_venv_python(py)
  -- exepath() intentionally avoids resolving symlinks so venv bin/python stays inside the venv root.
  local resolved = vim.fn.exepath(py)
  if resolved == '' then
    return false
  end
  local prefix = vim.fn.fnamemodify(resolved, ':h:h')
  return vim.fn.filereadable(prefix .. '/pyvenv.cfg') == 1
end

---@param py string
---@param on_done fun(ok: boolean, stderr: string)
local function verify_rdkit(py, on_done)
  if vim.fn.executable(py) ~= 1 then
    on_done(false, '')
    return
  end
  vim.system(
    { py, '-c', Smiles.verify_code },
    { text = true },
    vim.schedule_wrap(function(res)
      on_done(res.code == 0, res.stderr or '')
    end)
  )
end

---@param label string
local function mark_ready(label)
  state.init_running = false
  state.renderer_ready[Smiles.name] = true
  state.missing_warned[Smiles.name] = false
  notify('RDKit is already installed in ' .. label .. '.')
  Renderer.update_cursor(0, true)
end

---@param py string
---@param upgrade boolean
---@param label string
local function pip_install(py, upgrade, label)
  local cmd = { py, '-m', 'pip', 'install', '--no-cache-dir' }
  if upgrade then
    cmd[#cmd + 1] = '--upgrade'
  end
  cmd[#cmd + 1] = 'rdkit'

  notify('Installing RDKit into ' .. label .. ' (this may take a moment)...')
  vim.system(
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code ~= 0 then
        state.init_running = false
        local err = non_empty(res.stderr, 'pip exited with ' .. res.code)
        if err:match('No matching distribution found') then
          err = err
            .. '\nHint: if your system Python is too new for RDKit wheels, create '
            .. VENV_DIR
            .. ' with uv using a supported Python version.'
        end
        notify('RDKit installation failed:\n' .. err, vim.log.levels.ERROR)
        return
      end

      verify_rdkit(py, function(ok, verify_err)
        state.init_running = false
        if not ok then
          notify(
            'RDKit is installed, but import check failed:\n'
              .. vim.trim(verify_err),
            vim.log.levels.ERROR
          )
          return
        end
        state.renderer_ready[Smiles.name] = true
        state.missing_warned[Smiles.name] = false
        Cache.clear()
        notify('RDKit is ready in ' .. label .. '.')
        Renderer.update_cursor(0, true)
      end)
    end)
  )
end

---@param sys_py string
---@param clear_existing boolean
local function create_venv_and_install(sys_py, clear_existing)
  notify('Creating venv at ' .. VENV_DIR .. '...')
  local cmd = { sys_py, '-m', 'venv' }
  if clear_existing then
    cmd[#cmd + 1] = '--clear'
  end
  cmd[#cmd + 1] = VENV_DIR

  vim.system(
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code ~= 0 then
        state.init_running = false
        local err = non_empty(res.stderr, 'venv exited with ' .. res.code)
        notify(
          'Failed to create venv (on Debian, install python3-venv):\n' .. err,
          vim.log.levels.ERROR
        )
        return
      end
      pip_install(VENV_PY, clear_existing, VENV_DIR)
    end)
  )
end

---@param opts { bang: boolean }
function Installer.run(opts)
  if state.init_running then
    notify('InlineView init is already running...')
    return
  end
  state.init_running = true
  local force = opts and opts.bang or false

  if vim.g.inline_view_python then
    local py = vim.g.inline_view_python
    verify_rdkit(py, function(ok)
      if ok and not force then
        mark_ready(py)
        return
      end
      if not is_venv_python(py) then
        state.init_running = false
        notify(
          'RDKit is missing in vim.g.inline_view_python ('
            .. py
            .. '), which is not a venv. Unset vim.g.inline_view_python to use '
            .. VENV_DIR
            .. '.',
          vim.log.levels.ERROR
        )
        return
      end
      pip_install(py, force, py)
    end)
    return
  end

  local sys_py = Config.system_python()
  if vim.fn.executable(sys_py) ~= 1 then
    state.init_running = false
    notify('Python interpreter not found in PATH.', vim.log.levels.ERROR)
    return
  end

  if force then
    create_venv_and_install(sys_py, true)
    return
  end

  if vim.fn.executable(VENV_PY) == 1 then
    verify_rdkit(VENV_PY, function(ok)
      if ok then
        mark_ready(VENV_DIR)
        return
      end
      pip_install(VENV_PY, false, VENV_DIR)
    end)
    return
  end

  verify_rdkit(sys_py, function(ok)
    if ok then
      mark_ready('system ' .. sys_py)
      return
    end
    create_venv_and_install(sys_py, false)
  end)
end

return Installer
