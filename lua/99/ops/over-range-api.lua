local RequestStatus = require("99.ops.request_status")
local Mark = require("99.ops.marks")
local geo = require("99.geo")
local make_prompt = require("99.ops.make-prompt")
local CleanUp = require("99.ops.clean-up")
local OpenCodeServer = require("99.opencode-server")

local make_clean_up = CleanUp.make_clean_up
local make_observer = CleanUp.make_observer

local Range = geo.Range
local Point = geo.Point

local function extract_result(response)
  local result = response and response:match("<RESULT>(.-)</RESULT>") or nil
  if result == nil then
    return nil
  end
  result = result:gsub("^\n+", ""):gsub("\n+$", "")
  if result:gsub("%s+", "") == "" then
    return ""
  end
  return result
end

--- @param context _99.Prompt
--- @param opts? _99.ops.Opts
local function over_range_api(context, opts)
  opts = opts or {}
  local logger = context.logger:set_area("ask_visual")

  local data = context:visual_data()
  local range = data.range
  local top_mark = Mark.mark_above_range(range)
  local bottom_mark = Mark.mark_point(range.buffer, range.end_)
  context.marks.top_mark = top_mark
  context.marks.bottom_mark = bottom_mark

  logger:debug(
    "ask_visual request start",
    "start",
    Point.from_mark(top_mark),
    "end",
    Point.from_mark(bottom_mark)
  )

  local top_status = RequestStatus.new(
    250,
    context._99.ai_stdout_rows or 1,
    "Implementing",
    top_mark
  )
  local bottom_status = RequestStatus.new(250, 1, "Implementing", bottom_mark)
  local clean_up = make_clean_up(function()
    top_status:stop()
    bottom_status:stop()
  end)

  local system_cmd = context._99.prompts.prompts.visual_selection(range)
  local prompt, refs = make_prompt(context, system_cmd, opts)

  context:add_prompt_content(prompt)
  context:add_references(refs)
  context:add_clean_up(clean_up)
  context:_read_md_files()
  context:add_prompt_content(
    context._99.prompts.get_file_location(context.full_path, range)
  )
  context:add_prompt_content(context._99.prompts.get_range_text(range))
  context:add_prompt_content(context._99.prompts.return_only_code_with_tags())

  local full_prompt = table.concat(context:content(), "\n")
  logger:debug("start", "prompt", full_prompt)
  logger:debug("make_request", "backend", "OpenCodeServer")

  top_status:start()
  bottom_status:start()

  local observer = context:_observer(make_observer(context, {
    on_complete = function(status, response)
      if status == "cancelled" then
        logger:debug("request cancelled for ask_visual selection, removing marks")
        return
      elseif status == "failed" then
        logger:error(
          "request failed for ask_visual",
          "error response",
          response or "no response provided"
        )
        if context._99.display_errors then
          vim.schedule(function()
            vim.api.nvim_err_writeln(response or "ask_visual request failed")
          end)
        end
        return
      elseif status == "success" then
        local valid = top_mark:is_valid() and bottom_mark:is_valid()
        if not valid then
          logger:fatal(
            -- luacheck: ignore 631
            "the original ask_visual selection has been destroyed. You cannot delete the original visual selection during a request"
          )
          return
        end

        local result = extract_result(response)
        if result == nil or result == "" then
          local message = "response missing <RESULT> block, ask_visual replacement aborted"
          print(message)
          logger:debug(message)
          if context._99.display_errors then
            vim.schedule(function()
              vim.api.nvim_err_writeln(message)
            end)
          end
          return
        end

        local new_range = Range.from_marks(top_mark, bottom_mark)
        local lines = vim.split(result, "\n")

        --- HACK: match visual replacement behavior; the top mark is above the original range.
        table.insert(lines, 1, "")

        new_range:replace_text(lines)
      end
    end,
  }))

  observer.on_start()

  OpenCodeServer.ask(full_prompt, function(response, err)
    if context:is_cancelled() then
      observer.on_complete("cancelled", "")
      return
    end

    if err then
      observer.on_complete("failed", err)
      return
    end

    logger:debug("retrieve_results", "results", response or "")
    observer.on_complete("success", response or "")
  end)
end

return over_range_api
