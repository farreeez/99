local Window = require("99.window")
local Logger = require("99.logger.logger")
local get_id = require("99.id")

local M = {}

local DEFAULT_HOST = "127.0.0.1"
local DEFAULT_PORT = 4096

local server_proc = nil

local function logger()
  return Logger:set_area("opencode-server"):set_id(get_id())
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

local function system(command, opts, cb)
  return vim.system(command, opts, vim.schedule_wrap(cb))
end

--- @param method string
--- @param path string
--- @param body table|nil
--- @param cb fun(data: table|nil, err: string|nil): nil
--- @param opts table|nil
function M.request(method, path, body, cb, opts)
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

  system(command, { text = true }, function(obj)
    if obj.code ~= 0 then
      cb(nil, obj.stderr ~= "" and obj.stderr or "request failed")
      return
    end

    local data, err = decode_json(obj.stdout)
    if err then
      cb(nil, err)
      return
    end

    cb(data, nil)
  end)
end

--- @param cb fun(ok: boolean): nil
--- @param opts table|nil
function M.health(cb, opts)
  M.request("GET", "/global/health", nil, function(data)
    cb(data ~= nil and data.healthy == true)
  end, opts)
end

--- @param cb fun(ok: boolean, err: string|nil): nil
--- @param opts table|nil
function M.ensure_running(cb, opts)
  M.health(function(ok)
    if ok then
      cb(true, nil)
      return
    end

    opts = opts or {}
    logger():info(
      "starting opencode server",
      "host",
      opts.host or DEFAULT_HOST,
      "port",
      opts.port or codebase_port(),
      "cwd",
      vim.uv.cwd()
    )

    server_proc = vim.system({
      "opencode",
      "serve",
      "--hostname",
      opts.host or DEFAULT_HOST,
      "--port",
      tostring(opts.port or codebase_port()),
    }, { text = true, cwd = vim.uv.cwd() })

    local remaining = opts.startup_attempts or 10
    local function wait_for_health()
      M.health(function(healthy)
        if healthy then
          cb(true, nil)
          return
        end

        remaining = remaining - 1
        if remaining <= 0 then
          cb(false, "opencode server did not become healthy")
          return
        end

        vim.defer_fn(wait_for_health, opts.startup_delay or 500)
      end, opts)
    end

    vim.defer_fn(wait_for_health, opts.startup_delay or 500)
  end, opts)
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
--- @param cb fun(response: string|nil, err: string|nil): nil
--- @param opts table|nil
function M.ask(message, cb, opts)
  M.ensure_running(function(ok, err)
    if not ok then
      cb(nil, err)
      return
    end

    M.request("POST", "/session", { title = "99 Ask" }, function(session, session_err)
      if not session then
        cb(nil, session_err)
        return
      end

      local session_id = session.id or session.ID
      if not session_id then
        cb(nil, "opencode session response did not include an id")
        return
      end

      M.request(
        "POST",
        "/session/" .. session_id .. "/message",
        {
          agent = "build",
          model = opts and opts.model or nil,
          parts = {
            { type = "text", text = message },
          },
        },
        function(response, message_err)
          if not response then
            cb(nil, message_err)
            return
          end

          cb(extract_text(response), nil)
        end,
        opts
      )
    end, opts)
  end, opts)
end

--- @param message string
--- @param opts table|nil
function M.ask_and_display(message, opts)
  M.ask(message, function(response, err)
    if err then
      Window.display_error(err)
      return
    end

    Window.display_full_screen_message(vim.split(response or "", "\n"))
  end, opts)
end

function M.stop()
  if server_proc and server_proc.pid then
    pcall(function()
      server_proc:kill((vim.uv and vim.uv.constants and vim.uv.constants.SIGTERM) or 15)
    end)
  end
  server_proc = nil
end

return M
