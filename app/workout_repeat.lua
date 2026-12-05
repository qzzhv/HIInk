local Result = require("workout_result")
local Summary = require("workout_summary")
local Blocks = require("workout_blocks")
local M = {}

-- A catalog index alone cannot identify the original workout after an update.
local function description(wod)
  local lines = {wod.name, wod.score or ""}
  for _, line in ipairs(wod.lines) do lines[#lines+1] = line[2] end
  for _, move in ipairs(wod.moves or {}) do
    lines[#lines+1] = move[2] .. "=" .. move[3]
  end
  return table.concat(lines, "\n")
end

function M.snapshot(plan, wod, modeFields)
  local setup = {prep=plan.prep}
  for _, key in ipairs(modeFields[plan.mode] or {}) do setup[key] = plan[key] end
  if wod then setup.wodName, setup.wodDefinition = wod.name, description(wod) end
  return setup
end

function M.restore(record, catalog, modeFields, fields)
  local setup = record.setup
  if type(setup) ~= "table" or not modeFields[record.mode] then return end
  local function valid(key)
    local v, bounds = setup[key], fields[key]
    return type(v) == "number" and v == math.floor(v) and v >= bounds[1] and v <= bounds[2]
  end
  if not valid("prep") then return end
  local values = {prep=setup.prep}
  for _, key in ipairs(modeFields[record.mode]) do
    if not valid(key) then return end
    values[key] = setup[key]
  end
  if record.wod == 0 then return values end
  for i, wod in ipairs(catalog) do
    if wod.mode == record.mode and wod.name == setup.wodName and description(wod) == setup.wodDefinition then
      return values, i
    end
  end
end

local function equal(a,b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function sameProgram(a,b)
  if not a or not b then return a==b end
  if type(a)~="table" or type(b)~="table" then return false end
  if #a~=#b then return false end
  for i,block in ipairs(a) do
    if type(block)~="table" or type(b[i])~="table" then return false end
    if not equal(Blocks.canonical(block),Blocks.canonical(b[i])) then return false end
  end
  return true
end

local function decimalPlaces(value)
  local text = tostring(value)
  local mantissa, exponent = text:match("^([%d%.]+)e([+-]?%d+)$")
  local fraction = (mantissa or text):match("%.(%d+)") or ""
  return math.max(0,#fraction-tonumber(exponent or 0))
end

local function distance(diff, kind, tr, precision)
  if diff == 0 then return tr("Без изменений", "No change") end
  if kind == "time" or kind == "roundTime" then
    return (diff < 0 and tr("Быстрее на ", "Faster by ") or tr("Медленнее на ", "Slower by "))
      .. math.abs(diff) .. tr(" с", " s")
  end
  local more = diff > 0 and tr("Больше на ", "More by ") or tr("Меньше на ", "Less by ")
  if kind == "rounds" then return more .. Result.formatValue({kind=kind,rounds=math.abs(diff)},tr) end
  local amount = math.abs(diff)
  if precision then amount = tonumber(string.format("%."..precision.."f",amount)) end
  return more .. Result.formatValue({kind=kind,amount=amount},tr)
end

local function delta(a,b,tr)
  if not a or not b or a.kind ~= b.kind then return end
  local kind = a.kind
  if kind == "time" then
    if a.time and b.time then return distance(b.time-a.time,kind,tr) end
  elseif kind == "rounds" or kind == "cap" then
    if (a.rounds == nil) ~= (b.rounds == nil) or (a.extra == nil) ~= (b.extra == nil) then return end
    if a.rounds == nil and a.extra == nil then return end
    local rounds = (b.rounds or 0) - (a.rounds or 0)
    local reps = (b.extra or 0) - (a.extra or 0)
    if rounds == 0 then return distance(reps,"reps",tr) end
    local change = distance(rounds,"rounds",tr)
    return reps == 0 and change or change .. " · " .. distance(reps,"reps",tr)
  elseif kind == "roundTime" or kind == "roundReps" or kind == "roundPoints" then
    local sum, count = 0, 0
    for key,v in pairs(a) do
      if key:match("^round%d+$") then
        if b[key] == nil then return end
        sum, count = sum+b[key]-v, count+1
      end
    end
    for key in pairs(b) do if key:match("^round%d+$") and a[key] == nil then return end end
    if count > 0 then
      return distance(sum,kind == "roundReps" and "reps" or kind == "roundPoints" and "points" or kind,tr)
    end
  elseif a.amount and b.amount then
    local precision = math.max(decimalPlaces(a.amount),decimalPlaces(b.amount))
    return distance(b.amount-a.amount,kind,tr,precision)
  end
end

local function attemptText(record, value, tr, mmss)
  local text = Result.formatValue(value,tr)
  if text == "" and not value and record.mode == 7 then
    text = tr("Всего ", "Total ") .. mmss(record.ms/1000)
  end
  if text == "" then text = tr("Без результата","No score") end
  if record.status ~= "FINISH" then text = Summary.status(record,tr) .. " · " .. text end
  return text
end

function M.comparison(previous, current, tr, mmss, font, width)
  local a, b = Result.attempt(previous), Result.attempt(current)
  local lines = {}
  local function add(text)
    if not text then return end
    local row = ""
    for word in text:gmatch("%S+") do
      local nextRow = row == "" and word or row .. " " .. word
      if row ~= "" and font:measure(nextRow) > width then
        lines[#lines+1], row = row, word
      else row = nextRow end
    end
    lines[#lines+1] = row
  end
  local function append(record,value,prefix)
    local date = prefix .. (record.date ~= "" and record.date or tr("Без даты","Undated"))
    local score = attemptText(record,value,tr,mmss)
    local line = date .. " · " .. score
    if font:measure(line) <= width then lines[#lines+1] = line
    else add(date); add(score) end
  end
  append(previous,a,tr("Было: ", "Previous: "))
  append(current,b,tr("Сейчас: ", "Current: "))
  for _,attempt in ipairs({previous,current}) do
    for _,block in ipairs(attempt.blocks or {}) do
      if block.status=="EARLY" then return lines end
    end
  end
  if previous.mode == current.mode and previous.setup and equal(previous.setup,current.setup)
    and sameProgram(previous.program,current.program) and previous.status == current.status
    and (current.status == "FINISH" or current.status == "TIME CAP") then
    add(delta(a,b,tr))
  end
  return lines
end

return M
