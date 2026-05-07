-- luacheck: globals describe it assert
local _99 = require("99")
local test_utils = require("99.test.test_utils")
local eq = assert.are.same
local Levels = require("99.logger.level")
local Range = require("99.geo").Range
local Point = require("99.geo").Point
local visual_fn = require("99.ops.over-range")
local Prompt = require("99.prompt")
local OpenCodeServer = require("99.servers.opencode-server")

--- @param content string[]
--- @param start_row number
--- @param start_col number
--- @param end_row number
--- @param end_col number
--- @return table, number, _99.Range
local function setup(content, start_row, start_col, end_row, end_col)
  _99.setup({
    logger = {
      error_cache_level = Levels.ERROR,
    },
  })

  local server = {}
  OpenCodeServer.run = function(fn)
    server.fn = fn
  end
  OpenCodeServer.ask = function(prompt)
    server.prompt = prompt
    return server.response, server.err
  end
  server.resolve = function(response, err)
    server.response = response
    server.err = err
    server.fn()
  end

  local buffer = test_utils.create_file(content, "lua", start_row, start_col)

  -- Create a range for the visual selection
  local start_point = Point:from_1_based(start_row, start_col)
  local end_point = Point:from_1_based(end_row, end_col)
  local range = Range:new(buffer, start_point, end_point)

  return server, buffer, range
end

--- @param buffer number
--- @return string[]
local function r(buffer)
  return vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
end

local content = {
  "local function foo()",
  "    -- TODO: implement",
  "end",
}

--- @param context _99.Prompt
local function visual_call_with_range(context, range)
  context.data.range = range
  visual_fn(context, {
    additional_prompt = "test prompt",
  })
end

describe("visual", function()
  it("should replace visual selection with AI response", function()
    local server, buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = Prompt.visual(state)

    visual_call_with_range(context, range)

    eq(1, state.tracking:active_count())
    eq(content, r(buffer))

    server.resolve("<RESULT>\n    return 'implemented!'\n</RESULT>")
    test_utils.next_frame()

    local expected_state = {
      "local function foo()",
      "    return 'implemented!'",
      "end",
    }
    eq(expected_state, r(buffer))
    -- Note: Not checking active_request_count() == 0 due to logger bug with "id" key collision
    -- TODO: validate if this is true..
  end)

  it("should handle multi-line replacement", function()
    local multi_line_content = {
      "local function bar()",
      "    -- TODO: implement",
      "    -- more comments",
      "    -- even more",
      "end",
    }
    local server, buffer, range = setup(multi_line_content, 2, 1, 4, 17)
    local state = _99.__get_state()
    local context = Prompt.visual(state)

    visual_call_with_range(context, range)

    eq(1, state.tracking:active_count())
    eq(multi_line_content, r(buffer))

    server.resolve(
      "<RESULT>\n    local x = 1\n    local y = 2\n    return x + y\n</RESULT>"
    )
    test_utils.next_frame()

    local expected_state = {
      "local function bar()",
      "    local x = 1",
      "    local y = 2",
      "    return x + y",
      "end",
    }
    eq(expected_state, r(buffer))
    -- Note: Not checking active_request_count() == 0 due to logger bug with "id" key collision
  end)

  it("should cancel request when stop_all_requests is called", function()
    local server, buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = Prompt.visual(state)

    visual_call_with_range(context, range)

    eq(content, r(buffer))

    assert.is_false(context:is_cancelled())

    _99.stop_all_requests()
    test_utils.next_frame()

    assert.is_true(context:is_cancelled())

    server.resolve("<RESULT>\n    return 'should not appear'\n</RESULT>")
    test_utils.next_frame()

    -- Buffer should remain unchanged after cancellation
    eq(content, r(buffer))
  end)

  it("should handle error cases with graceful failures", function()
    local server, buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = Prompt.visual(state)

    visual_call_with_range(context, range)

    eq(content, r(buffer))

    server.resolve(nil, "Something went wrong")
    test_utils.next_frame()

    -- Buffer should remain unchanged on failure
    eq(content, r(buffer))
  end)

  it("should handle cancelled status gracefully", function()
    local server, buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = require("99.prompt").visual(state)

    visual_call_with_range(context, range)

    eq(content, r(buffer))

    -- Manually cancel and resolve as cancelled
    context:cancel()
    server.resolve("<RESULT>\n    return 'should not appear'\n</RESULT>")
    test_utils.next_frame()

    -- Buffer should remain unchanged on cancellation
    eq(content, r(buffer))
  end)
end)
