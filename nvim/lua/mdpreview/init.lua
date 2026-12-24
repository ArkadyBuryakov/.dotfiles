-- Markdown/PlantUML preview: one Chromium app window per nvim session, one tab per file.
-- Attached buffers push their contents on every change; once a buffer is unloaded,
-- its tab follows the file on disk instead. Window and server die with nvim.
-- Edits made in the page (checkboxes, double-click block editing) land in the buffer, or in
-- the file when no buffer is loaded.
local M = {}

local dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h")
local DEBOUNCE_MS = 150

local server, port, browser
local previewed = {} -- path -> true for every tab open in the preview window
local attached = {} -- bufnr -> path
local timers = {} -- bufnr -> uv timer
local group = vim.api.nvim_create_augroup("mdpreview", { clear = true })

local function send(msg)
  if server then
    vim.fn.chansend(server, vim.json.encode(msg) .. "\n")
  end
end

local function buf_content(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function profile_dir()
  return vim.fn.stdpath("run") .. "/mdpreview-" .. vim.fn.getpid()
end

local function open_window()
  if browser or not port then
    return
  end
  browser = vim.fn.jobstart({
    "chromium",
    "--app=http://127.0.0.1:" .. port .. "/",
    "--user-data-dir=" .. profile_dir(),
    "--class=mdpreview",
    "--no-first-run",
    "--no-default-browser-check",
    "--disable-extensions",
    "--disable-sync",
  }, {
    on_exit = function()
      browser = nil
    end,
  })
end

local function focus_window()
  if browser then
    vim.fn.jobstart({ dir .. "/focus.sh", tostring(vim.fn.jobpid(browser)) })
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
      if msg.port then
        port = msg.port
        open_window()
      elseif msg.event == "edit" then
        apply_edit(msg)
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
      local path = vim.fn.fnamemodify(ev.file, ":p")
      if server and previewed[path] then
        attach(ev.buf, path)
        send({ cmd = "update", path = path, content = buf_content(ev.buf) })
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = global,
    callback = function()
      M.close()
      -- Chromium needs a moment to exit before its throwaway profile can go.
      vim.fn.jobstart({ "sh", "-c", "sleep 3; rm -rf \"$0\"", profile_dir() }, { detach = true })
    end,
  })
end

local function start_server()
  if server then
    return
  end
  if not M._autocmds then
    M._autocmds = true
    create_global_autocmds()
  end
  partial = ""
  local label = "preview · " .. vim.fn.fnamemodify(vim.fn.getcwd(), ":~")
  server = vim.fn.jobstart({ "python3", dir .. "/server.py", label }, {
    on_stdout = on_stdout,
    on_stderr = function(_, lines)
      local text = vim.trim(table.concat(lines, "\n"))
      if text ~= "" then
        vim.schedule(function()
          vim.notify(text, vim.log.levels.WARN, { title = "mdpreview" })
        end)
      end
    end,
    on_exit = function()
      server, port = nil, nil
      previewed, attached = {}, {}
      pcall(vim.api.nvim_clear_autocmds, { group = group })
    end,
  })
end

--- Preview a file: adds/focuses its tab and switches to the window, opening it if needed.
--- A loaded buffer for it is previewed live; otherwise the tab follows the file on disk.
function M.open_path(path)
  path = vim.fn.fnamemodify(path, ":p")
  start_server()
  if browser then
    focus_window()
  else
    open_window() -- a new window gets the focus by itself
  end
  previewed[path] = true
  local buf = vim.fn.bufnr(path)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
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

--- Close the preview window and stop the server.
function M.close()
  if browser then
    vim.fn.jobstop(browser)
  end
  if server then
    vim.fn.jobstop(server)
  end
end

function M.setup()
  vim.api.nvim_create_user_command("MdPreview", M.open, { desc = "Preview markdown/plantuml in the session window" })
  vim.api.nvim_create_user_command("MdPreviewClose", M.close, { desc = "Close the preview window" })
end

return M
