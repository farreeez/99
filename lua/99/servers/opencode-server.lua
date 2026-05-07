local Window = require("99.window")
local Logger = require("99.logger.logger")

local Server = {}

local DEFAULT_HOST = "127.0.0.1"
local DEFAULT_PORT = 4096

local server_proc = nil

local opencode_logger = Logger:set_area("opencode-server")

local function logger(log_id)
  if log_id then
    return opencode_logger:set_id(log_id)
  end

  return opencode_logger
end

local function codebase_port()
  local cwd = vim.uv.cwd() or ""
  local hash = 0
  for i = 1, #cwd do
    hash = (hash + string.byte(cwd, i) * i) % 1000
  end
  return DEFAULT_PORT + hash
end

local function base_url(opts)
  opts = opts or {}
  local host = opts.host or DEFAULT_HOST
  local port = opts.port or codebase_port()
  return string.format("http://%s:%d", host, port)
end

local function decode_json(text)
  if not text or text == "" then
    return nil, "empty response"
  end

  local ok, decoded = pcall(vim.json.decode, text)
  if not ok then
    return nil, decoded
  end
  return decoded, nil
end

local function model_body(model)
  if type(model) ~= "string" or model == "" then
    return nil
  end

  local provider_id, model_id = model:match("^([^/]+)/(.+)$")
  if not provider_id or not model_id then
    return nil
  end

  return {
    providerID = provider_id,
    modelID = model_id,
  }
end

local function resume(co, ...)
  local ok, err = coroutine.resume(co, ...)
  if not ok then
    vim.schedule(function()
      error(err)
    end)
  end
end

local function run_async(fn)
  resume(coroutine.create(fn))
end

function Server.run(fn)
  run_async(fn)
end

local function await_system(command, opts)
  local co = coroutine.running()
  assert(co, "await_system must be called from a coroutine")

  vim.system(
    command,
    opts,
    vim.schedule_wrap(function(obj)
      resume(co, obj)
    end)
  )

  return coroutine.yield()
end

local function sleep(ms)
  local co = coroutine.running()
  assert(co, "sleep must be called from a coroutine")

  vim.defer_fn(function()
    resume(co)
  end, ms)

  coroutine.yield()
end

--- @param method string
--- @param path string
--- @param body table|nil
--- @param opts table|nil
--- @return table|nil data
--- @return string|nil err
function Server.request(method, path, body, opts)
  local command = {
    "curl",
    "--silent",
    "--show-error",
    "--fail",
    "--request",
    method,
    base_url(opts) .. path,
  }

  if body then
    vim.list_extend(command, {
      "--header",
      "Content-Type: application/json",
      "--data",
      vim.json.encode(body),
    })
  end

  local obj = await_system(command, { text = true })
  if obj.code ~= 0 then
    return nil, obj.stderr ~= "" and obj.stderr or "request failed"
  end

  return decode_json(obj.stdout)
end

--- @param opts table|nil
--- @return boolean ok
function Server.health(opts)
  local data = Server.request("GET", "/global/health", nil, opts)
  return data ~= nil and data.healthy == true
end

--- @param opts table|nil
--- @return boolean ok
--- @return string|nil err
function Server.ensure_running(opts)
  opts = opts or {}

  if Server.health(opts) then
    return true, nil
  end

  server_proc = vim.system({
    "opencode",
    "serve",
    "--hostname",
    opts.host or DEFAULT_HOST,
    "--port",
    tostring(opts.port or codebase_port()),
  }, { text = true, cwd = vim.uv.cwd() })

  local remaining = opts.startup_attempts or 10
  while remaining > 0 do
    sleep(opts.startup_delay or 500)

    if Server.health(opts) then
      return true, nil
    end

    remaining = remaining - 1
  end

  return false, "opencode server did not become healthy"
end

local function extract_text(response)
  local lines = {}
  for _, part in ipairs(response.parts or {}) do
    if type(part.text) == "string" then
      table.insert(lines, part.text)
    elseif type(part.content) == "string" then
      table.insert(lines, part.content)
    end
  end
  return table.concat(lines, "\n")
end

--- @param message string
--- @param opts table|nil
--- @return string|nil response
--- @return string|nil err
function Server.ask(message, opts)
  local ok, err = Server.ensure_running(opts)
  if not ok then
    return nil, err
  end

  local session, session_err =
    Server.request("POST", "/session", { title = "99 Ask" }, opts)
  if not session then
    return nil, session_err
  end

  local session_id = session.id or session.ID
  if not session_id then
    return nil, "opencode session response did not include an id"
  end

  logger(opts and opts.log_id or nil):debug(
    "sending opencode message",
    "session_id",
    session_id,
    "model",
    model_body(opts and opts.model or nil)
  )

  local response, message_err =
    Server.request("POST", "/session/" .. session_id .. "/message", {
      agent = "build",
      model = model_body(opts and opts.model or nil),
      parts = {
        { type = "text", text = message },
      },
    }, opts)
  if not response then
    return nil, message_err
  end

  return extract_text(response), nil
end

--- @param message string
--- @param opts table|nil
function Server.ask_and_display(message, opts)
  run_async(function()
    local response, err = Server.ask(message, opts)
    if err then
      Window.display_error(err)
      return
    end

    Window.display_full_screen_message(vim.split(response or "", "\n"))
  end)
end

function Server.stop()
  if server_proc and server_proc.pid then
    pcall(function()
      server_proc:kill(
        (vim.uv and vim.uv.constants and vim.uv.constants.SIGTERM) or 15
      )
    end)
  end
  server_proc = nil
end

return Server
