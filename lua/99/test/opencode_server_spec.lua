-- luacheck: globals describe it before_each after_each assert
local eq = assert.are.same
local test_utils = require("99.test.test_utils")

local function wait_for(fn)
  test_utils.next_frame()
  vim.wait(1000, fn)
end

describe("opencode server", function()
  local original_system
  local original_defer_fn
  local calls

  local function has_arg(command, arg)
    for _, value in ipairs(command) do
      if value == arg then
        return true
      end
    end
    return false
  end

  before_each(function()
    package.loaded["99.opencode-server"] = nil
    original_system = vim.system
    original_defer_fn = vim.defer_fn
    calls = {}

    vim.defer_fn = function(cb)
      cb()
    end
  end)

  after_each(function()
    vim.system = original_system
    vim.defer_fn = original_defer_fn
    package.loaded["99.opencode-server"] = nil
  end)

  it("reuses a healthy server and sends a message", function()
    vim.system = function(command, _, cb)
      table.insert(calls, command)

      if has_arg(command, "http://127.0.0.1:4096/global/health") then
        cb({ code = 0, stdout = vim.json.encode({ healthy = true }), stderr = "" })
      elseif has_arg(command, "http://127.0.0.1:4096/session") then
        cb({ code = 0, stdout = vim.json.encode({ id = "session-id" }), stderr = "" })
      else
        assert(has_arg(command, "http://127.0.0.1:4096/session/session-id/message"))
        cb({
          code = 0,
          stdout = vim.json.encode({
            parts = {
              { type = "text", text = "answer" },
            },
          }),
          stderr = "",
        })
      end
    end

    local server = require("99.opencode-server")
    local response
    server.ask("hello", function(res, err)
      response = res
      eq(nil, err)
    end, { model = "test/model", port = 4096 })
    wait_for(function()
      return response ~= nil
    end)

    eq("answer", response)
    eq(3, #calls)
    eq("curl", calls[1][1])
    eq("curl", calls[2][1])
    eq("curl", calls[3][1])
  end)

  it("starts opencode serve when health fails", function()
    local health_calls = 0
    vim.system = function(command, _, cb)
      table.insert(calls, command)

      if command[1] == "opencode" then
        return { pid = 123, kill = function() end }
      end

      if has_arg(command, "http://127.0.0.1:4096/global/health") then
        health_calls = health_calls + 1
        cb({
          code = health_calls == 1 and 7 or 0,
          stdout = health_calls == 1 and "" or vim.json.encode({ healthy = true }),
          stderr = health_calls == 1 and "down" or "",
        })
        return
      end

      if has_arg(command, "http://127.0.0.1:4096/session") then
        cb({ code = 0, stdout = vim.json.encode({ id = "session-id" }), stderr = "" })
        return
      end

      cb({
        code = 0,
        stdout = vim.json.encode({ parts = { { text = "answer" } } }),
        stderr = "",
      })
    end

    local server = require("99.opencode-server")
    local response
    server.ask("hello", function(res)
      response = res
    end, { port = 4096 })
    wait_for(function()
      return response ~= nil
    end)

    eq("answer", response)
    eq({ "opencode", "serve", "--hostname", "127.0.0.1", "--port", "4096" }, calls[2])
  end)
end)
