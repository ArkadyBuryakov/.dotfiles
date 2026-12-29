-- Integration with mdpreview (bin/mdpreview, mdpreview/), the standalone markdown/PlantUML previewer.
-- It has one window per project, which is the directory nvim was started in, and outlives nvim;
-- all nvim sessions of a project share it. `mdpreview --attach` relays messages to it, see
-- mdpreview/server.py for these.
-- Attached buffers push their contents on every change; once a buffer is unloaded, or nvim exits,
-- its tab follows the file on disk instead. Edits made in the page (checkboxes, double-click block
-- editing) land in the buffer, or in the file when no buffer is loaded.
local M = {}

local DEBOUNCE_MS = 150

local root = vim.g.mdpreview_root or vim.fn.getcwd() -- set at startup, before any :cd (plugins/markdown.lua)
local job -- the relay to the previewer
local previewed = {} -- path -> true for every tab open in the preview window
local attached = {} -- bufnr -> path
local timers = {} -- bufnr -> uv timer
local group = vim.api.nvim_create_augroup("mdpreview", { clear = true })

local function send(msg)
  if job then
    vim.fn.chansend(job, vim.json.encode(msg) .. "\n")
  end
end

local function buf_content(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- Paths are exchanged with symlinks resolved, so a file has one tab however it was opened.
local function real_path(path)
  path = vim.fn.fnamemodify(path, ":p")
  local real = vim.uv.fs_realpath(path)
  if real then
    return real
  end
  local parent = vim.uv.fs_realpath(vim.fs.dirname(path)) -- a file not written yet
  return parent and vim.fs.joinpath(parent, vim.fs.basename(path)) or path
end

--- The loaded buffer of a file, if any.
local function loaded_buf(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) or ""
    if name ~= "" and real_path(name) == path then
      return buf
    end
  end
end

local function detach(buf)
  local path = attached[buf]
  if not path then
    return
  end
  attached[buf] = nil
  if timers[buf] then
    timers[buf]:stop()
    timers[buf]:close()
    timers[buf] = nil
  end
  pcall(vim.api.nvim_clear_autocmds, { group = group, buffer = buf })
  send({ cmd = "detach", path = path })
end

local function attach(buf, path)
  if attached[buf] == path then
    return
  end
  detach(buf)
  attached[buf] = path
  timers[buf] = vim.uv.new_timer()
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    callback = function()
      timers[buf]:start(DEBOUNCE_MS, 0, vim.schedule_wrap(function()
        if attached[buf] and vim.api.nvim_buf_is_valid(buf) then
          send({ cmd = "update", path = path, content = buf_content(buf) })
        end
      end))
    end,
  })
  vim.api.nvim_create_autocmd({ "BufUnload", "BufFilePre" }, {
    group = group,
    buffer = buf,
    callback = function()
      detach(buf)
    end,
  })
end

-- Line at 0-based `at` onward equals `old`?
local function lines_match(lines, at, old)
  for i, l in ipairs(old) do
    if lines[at + i] ~= l then
      return false
    end
  end
  return true
end

-- Edit from the preview page: replace the lines `old` (expected at 0-based `start`) with `new`.
-- If the text moved meanwhile, a single other match is used; otherwise the edit is refused.
local function apply_edit(msg)
  local function fail(why)
    send({ cmd = "edit_failed", path = msg.path, msg = why })
  end
  local buf
  for b, p in pairs(attached) do
    if p == msg.path then
      buf = b
    end
  end
  if not buf or not vim.api.nvim_buf_is_loaded(buf) then
    return fail("the nvim buffer is gone; try again")
  end
  if not vim.bo[buf].modifiable then
    return fail("the nvim buffer is not modifiable")
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local old, start = msg.old, msg.start
  if #old == 0 or not lines_match(lines, start, old) then
    start = nil
    for i = 0, #lines - #old do
      if #old > 0 and lines_match(lines, i, old) then
        if start then
          return fail("the text changed in nvim; edit not applied")
        end
        start = i
      end
    end
    if not start then
      return fail("the text changed in nvim; edit not applied")
    end
  end
  vim.api.nvim_buf_set_lines(buf, start, start + #old, false, msg.new)
  -- TextChanged only fires for the current buffer, so push the result ourselves.
  send({ cmd = "update", path = msg.path, content = buf_content(buf) })
end

local partial = "" -- on_stdout may split a line across calls
local function on_stdout(_, data)
  data[1] = partial .. data[1]
  partial = table.remove(data)
  for _, line in ipairs(data) do
    local ok, msg = pcall(vim.json.decode, line)
    if ok and type(msg) == "table" then
      if msg.event == "edit" then
        apply_edit(msg)
      elseif msg.event == "opened" then
        previewed[msg.path] = true
        -- Opened in the previewer itself: show the buffer, unless another nvim already does.
        local buf = not msg.attached and loaded_buf(msg.path)
        if buf then
          attach(buf, msg.path)
          send({ cmd = "update", path = msg.path, content = buf_content(buf) })
        end
      elseif msg.event == "closed" then
        previewed[msg.path] = nil
        for buf, path in pairs(attached) do
          if path == msg.path then
            detach(buf)
          end
        end
      end
    end
  end
end

local function create_global_autocmds()
  local global = vim.api.nvim_create_augroup("mdpreview_global", { clear = true })
  -- A file that is already a preview tab goes live again when its buffer is reopened.
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = global,
    callback = function(ev)
      local path = job and real_path(vim.api.nvim_buf_get_name(ev.buf))
      if path and previewed[path] then
        attach(ev.buf, path)
        send({ cmd = "update", path = path, content = buf_content(ev.buf) })
      end
    end,
  })
end

local function start()
  if job then
    return true
  end
  if not M._autocmds then
    M._autocmds = true
    create_global_autocmds()
  end
  partial = ""
  local ok, id = pcall(vim.fn.jobstart, { "mdpreview", "--attach", root }, {
    on_stdout = on_stdout,
    on_stderr = function(_, lines)
      local text = vim.trim(table.concat(lines, "\n"))
      if text ~= "" then
        vim.schedule(function()
          vim.notify(text, vim.log.levels.WARN, { title = "mdpreview" })
        end)
      end
    end,
    on_exit = function() -- the window was closed
      job = nil
      for buf in pairs(attached) do
        detach(buf)
      end
      previewed = {}
    end,
  })
  if not ok or id <= 0 then
    vim.notify("mdpreview is not in PATH (dotfiles/bin)", vim.log.levels.ERROR)
    return false
  end
  job = id
  return true
end

--- Preview a file: adds/focuses its tab and switches to the window, opening it if needed.
--- A loaded buffer for it is previewed live; otherwise the tab follows the file on disk.
function M.open_path(path)
  path = real_path(path)
  if not start() then
    return
  end
  previewed[path] = true
  local buf = loaded_buf(path)
  if buf then
    send({ cmd = "open", path = path, content = buf_content(buf) })
    attach(buf, path)
  else
    send({ cmd = "open", path = path })
  end
end

--- Preview the current buffer.
function M.open()
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then
    return vim.notify("mdpreview: buffer has no file name", vim.log.levels.WARN)
  end
  M.open_path(path)
end

--- Close the project's preview window, also for other nvim sessions using it.
function M.close()
  send({ cmd = "quit" })
end

function M.setup()
  vim.api.nvim_create_user_command("MdPreview", M.open, { desc = "Preview markdown/plantuml in the project window" })
  vim.api.nvim_create_user_command("MdPreviewClose", M.close, { desc = "Close the preview window" })
end

return M
