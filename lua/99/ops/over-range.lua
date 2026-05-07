local RequestStatus = require("99.ops.request_status")
local Mark = require("99.ops.marks")
local geo = require("99.geo")
local make_prompt = require("99.ops.make-prompt")
local CleanUp = require("99.ops.clean-up")
local OpenCodeServer = require("99.servers.opencode-server")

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
local function over_range(context, opts)
  opts = opts or {}
  local logger = context.logger:set_area("visual")

  local data = context:visual_data()
  local range = data.range
  local top_mark = Mark.mark_above_range(range)
  local bottom_mark = Mark.mark_point(range.buffer, range.end_)
  context.marks.top_mark = top_mark
  context.marks.bottom_mark = bottom_mark

  logger:debug(
    "visual request start",
    "start",
    Point.from_mark(top_mark),
    "end",
    Point.from_mark(bottom_mark)
  )

  local display_ai_status = context._99.ai_stdout_rows > 1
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
  --  checks for things like @fileName to replace it with actual file name and other cool stuff like that
  context:add_references(refs)
  context:add_clean_up(clean_up)

  top_status:start()
  bottom_status:start()
  local observer = context:_observer(make_observer(context, {
    on_complete = function(status, response)
      if status == "cancelled" then
        logger:debug("request cancelled for visual selection, removing marks")
      elseif status == "failed" then
        logger:error(
          "request failed for visual_selection",
          "error response",
          response or "no response provided"
        )
      elseif status == "success" then
        local valid = top_mark:is_valid() and bottom_mark:is_valid()
        if not valid then
          logger:fatal(
            -- luacheck: ignore 631
            "the original visual_selection has been destroyed.  You cannot delete the original visual selection during a request"
          )
          return
        end

        local result = extract_result(response)
        if result == nil or result == "" then
          local message = "response missing <RESULT> block, visual replacement aborted"
          print(message)
          logger:debug(message)
          return
        end

        local new_range = Range.from_marks(top_mark, bottom_mark)
        local lines = vim.split(result, "\n")

        --- HACK: i am adding a new line here because above range will add a mark to the line above.
        --- that way this appears to be added to "the same line" as the visual selection was
        --- originally take from
        table.insert(lines, 1, "")

        new_range:replace_text(lines)
        context._99:sync()
      end
    end,
    on_stdout = function(line)
      if display_ai_status then
        top_status:push(line)
      end
    end,
  }))

  observer.on_start()

  if not context:_ready_request_files() then
    observer.on_complete("failed", "failed to prepare visual request files")
    return
  end

  context:_read_md_files()
  context:add_prompt_content(
    context._99.prompts.get_file_location(context.full_path, range)
  )
  context:add_prompt_content(context._99.prompts.get_range_text(range))
  context:add_prompt_content(context._99.prompts.return_only_code_with_tags())

  local full_prompt = table.concat(context:content(), "\n")
  context:save_prompt(full_prompt)
  logger:debug("make_request", "backend", "OpenCodeServer")

  local server_opts = vim.tbl_extend("force", opts, {
    log_id = context.xid,
    model = context.model,
  })

  OpenCodeServer.run(function()
    local response, err = OpenCodeServer.ask(full_prompt, server_opts)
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

return over_range
