-- luacheck: globals describe it assert before_each after_each
local _99 = require("99")
local test_utils = require("99.test.test_utils")
local eq = assert.are.same
local Levels = require("99.logger.level")
local Range = require("99.geo").Range
local Point = require("99.geo").Point
local Prompt = require("99.prompt")
local ask_visual_fn = require("99.ops.over-range-api")
local OpenCodeServer = require("99.opencode-server")

local original_ask = OpenCodeServer.ask

--- @param content string[]
--- @param start_row number
--- @param start_col number
--- @param end_row number
--- @param end_col number
--- @return number, _99.Range
local function setup(content, start_row, start_col, end_row, end_col)
  _99.setup({
    logger = {
      error_cache_level = Levels.ERROR,
    },
  })

  local buffer = test_utils.create_file(content, "lua", start_row, start_col)
  local start_point = Point:from_1_based(start_row, start_col)
  local end_point = Point:from_1_based(end_row, end_col)
  local range = Range:new(buffer, start_point, end_point)

  return buffer, range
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

describe("ask_visual", function()
  after_each(function()
    OpenCodeServer.ask = original_ask
  end)

  it("should replace visual selection with API response", function()
    local callback
    OpenCodeServer.ask = function(prompt, cb)
      assert.truthy(prompt:find("test prompt", 1, true))
      assert.truthy(prompt:find("<SELECTION_CONTENT>", 1, true))
      assert.is_nil(prompt:find("<TEMP_FILE>", 1, true))
      assert.truthy(prompt:find("<MustObey>", 1, true))
      assert.truthy(prompt:find("<RESULT>", 1, true))
      callback = cb
    end

    local buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = Prompt.ask_visual(state)
    context.data.range = range

    ask_visual_fn(context, {
      additional_prompt = "test prompt",
    })

    eq("ask_visual", context.operation)
    eq(1, state.tracking:active_count())
    eq(content, r(buffer))

    callback("<RESULT>\n\n    return 'implemented!'\n</RESULT>", nil)
    test_utils.next_frame()

    eq({
      "local function foo()",
      "    return 'implemented!'",
      "end",
    }, r(buffer))
    eq("success", context.state)
  end)

  it("should not replace visual selection when API fails", function()
    local callback
    OpenCodeServer.ask = function(_, cb)
      callback = cb
    end

    local buffer, range = setup(content, 2, 1, 2, 23)
    local state = _99.__get_state()
    local context = Prompt.ask_visual(state)
    context.data.range = range

    ask_visual_fn(context, {
      additional_prompt = "test prompt",
    })

    callback(nil, "api failed")
    test_utils.next_frame()

    eq(content, r(buffer))
    eq("failed", context.state)
  end)

  it("should not replace visual selection after cancellation", function()
    local callback
    OpenCodeServer.ask = function(_, cb)
      callback = cb
    end

    local buffer, range = setup(content, 2, 1, 2, 23)
    local context = Prompt.ask_visual(_99.__get_state())
    context.data.range = range

    ask_visual_fn(context, {
      additional_prompt = "test prompt",
    })

    _99.stop_all_requests()
    test_utils.next_frame()

    callback("<RESULT>\n    return 'should not appear'\n</RESULT>", nil)
    test_utils.next_frame()

    eq(content, r(buffer))
    eq("cancelled", context.state)
  end)
end)

describe("ask_visual response parsing", function()
  after_each(function()
    OpenCodeServer.ask = original_ask
  end)

  it("should reject responses without RESULT block", function()
    local callback
    OpenCodeServer.ask = function(_, cb)
      callback = cb
    end

    local buffer, range = setup(content, 2, 1, 2, 23)
    local context = Prompt.ask_visual(_99.__get_state())
    context.data.range = range

    ask_visual_fn(context, {
      additional_prompt = "test prompt",
    })

    callback("    return 'not wrapped'", nil)
    test_utils.next_frame()

    eq(content, r(buffer))
  end)
end)
