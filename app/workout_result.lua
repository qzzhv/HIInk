local R = {}

local names = {
  time={"Время", "Finish time"}, cap={"Объём до лимита", "Work at time cap"},
  rounds={"Круги и повторы", "Rounds and reps"}, reps={"Повторы", "Reps"},
  points={"Очки", "Points"}, kg={"Вес", "Weight"}, m={"Дистанция", "Distance"},
  kcal={"Калории", "Calories"}, roundReps={"Повторы по раундам", "Reps per round"},
  roundPoints={"Очки по раундам", "Points per round"}, roundTime={"Время по раундам", "Time per round"}
}
local formats = {"time", "rounds", "reps", "points", "kg", "m", "kcal", "roundReps", "roundPoints", "roundTime"}
local suggestions = {[1]="rounds", [2]="time", [5]="roundPoints", [6]="roundTime"}
local perRound = {roundPoints=true, roundReps=true, roundTime=true}

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

local function timeText(secs)
  return string.format("%02d:%02d", math.floor(secs/60), secs%60)
end

local function measured(record, kind)
  local v = {kind=kind}
  local splits = record.splits or {}
  if kind == "time" and record.ms ~= nil then
    v.time = math.floor(record.ms/1000)
  elseif (kind == "rounds" and record.mode == 1) or
      (kind == "cap" and (#splits > 0 or (record.target or 0) > 0)) then
    v.rounds = #splits
  elseif kind == "roundTime" and record.mode == 6 then
    for i, ms in ipairs(splits) do v["round"..i] = math.floor(ms/1000) end
  elseif record.mode == 5 then
    for i, score in pairs(record.scores or {}) do
      if kind == "roundPoints" or kind == "roundReps" then
        v["round"..i] = score
      elseif kind == "points" or kind == "reps" then
        v.amount = (v.amount or 0) + score
      end
    end
  end
  return v
end

local function useFormat(d, kind)
  if kind == "time" and d.record.mode == 2 and d.record.status == "TIME CAP" then kind = "cap" end
  if d.values then d.formats[d.values.kind] = d.values end
  d.values = d.formats[kind] or measured(d.record, kind)
  d.round = 1
  d.count = math.max(1, d.record.rounds or 0, d.record.target or 0)
  for key in pairs(d.values) do
    local i = tonumber(key:match("^round(%d+)$"))
    if i then d.count = math.max(d.count, i) end
  end
  d.page = "form"
end

function R.defaultKind(record, wod)
  local kind = wod and wod.score or record.scoreKind or suggestions[record.mode]
  if kind == "time" and record.status == "TIME CAP" then return "cap" end
  if kind == "cap" and record.status ~= "TIME CAP" then return "time" end
  return names[kind] and kind
end

function R.attempt(record)
  if record.result then return record.result end
  local kind = R.defaultKind(record)
  if (kind == "rounds" or kind == "cap") and #(record.splits or {}) == 0 then return end
  if kind then return measured(record,kind) end
end

function R.formatName(record,wod,tr)
  local kind = record.result and record.result.kind or R.defaultKind(record,wod)
  local title = names[kind]
  return title and tr(title[1],title[2])
end

function R.open(record, wod)
  local d = {record=record, wod=wod, fixed=wod and names[wod.score], formats={}}
  local saved = record.result
  local kind = R.defaultKind(record, wod)
  if saved and names[saved.kind] then
    kind = saved.kind
    d.formats[kind] = copy(saved)
  end
  if kind then useFormat(d, kind) else d.page = "formats" end
  return d
end

function R.value(d)
  if not d.values then return {} end
  local v = copy(d.values)
  local moves = d.wod and d.wod.moves
  if v.kind == "rounds" and moves and moves[v.movement] then
    v.extra = nil
    if v.movementReps ~= nil then
      local reps = v.movementReps
      for i=1,v.movement-1 do reps = reps + moves[i][3] end
      v.extra = reps
      if v.movement == #moves and v.movementReps == moves[#moves][3] then
        v.rounds = (v.rounds or 0) + 1
        v.extra, v.movement, v.movementReps = 0, 1, 0
      end
    end
  end
  return v
end

local units = {
  rounds={"круг", "круга", "кругов", "round", "rounds"},
  reps={"повтор", "повтора", "повторов", "rep", "reps"},
  points={"очко", "очка", "очков", "point", "points"}
}
local function quantity(n, unit, tr)
  local forms = units[unit]
  local ending, lastTwo = n % 10, n % 100
  local ru = forms[3]
  if lastTwo < 11 or lastTwo > 14 then
    if ending == 1 then ru = forms[1] elseif ending >= 2 and ending <= 4 then ru = forms[2] end
  end
  return tostring(n) .. " " .. tr(ru, n == 1 and forms[4] or forms[5])
end

local function format(v, tr)
  if not v then return "" end
  local k = v.kind
  if k == "rounds" or k == "cap" then
    local parts = {}
    if v.rounds ~= nil then parts[#parts+1] = quantity(v.rounds, "rounds", tr) end
    if v.extra ~= nil then parts[#parts+1] = quantity(v.extra, "reps", tr) end
    return table.concat(parts, " + ")
  elseif k == "time" then
    return v.time and timeText(v.time) or ""
  elseif perRound[k] then
    local count, total = 0, 0
    for key, n in pairs(v) do
      if key:match("^round%d+$") then count, total = count+1, total+n end
    end
    if count == 0 then return "" end
    if k == "roundTime" then
      return quantity(count, "rounds", tr) .. " · " .. timeText(total) .. tr(" работы", " work")
    end
    return quantity(total, k == "roundReps" and "reps" or "points", tr)
  elseif v.amount ~= nil then
    if k == "reps" or k == "points" then return quantity(v.amount, k, tr) end
    local unit = k == "kg" and tr("кг","kg") or k == "m" and tr("м","m") or tr("ккал","kcal")
    local s = tostring(v.amount)
    return tr(s:gsub("%.", ","), s) .. " " .. unit
  end
  return ""
end

function R.format(record, tr)
  return format(record.result, tr)
end
R.formatValue = format

local function fieldType(d, field)
  local k = d.values.kind
  if field == "rounds" and (k == "rounds" or k == "cap") then return "int" end
  if field == "extra" and (k == "cap" or (k == "rounds" and not (d.wod and d.wod.moves))) then return "int" end
  if field == "movementReps" and k == "rounds" and d.wod and d.wod.moves and d.values.movement then return "int" end
  if field == "time" and k == "time" then return "clock" end
  if field == "round"..d.round and perRound[k] then return k == "roundTime" and "clock" or "int" end
  if field == "amount" and not perRound[k] and k ~= "time" and k ~= "rounds" and k ~= "cap" then
    if k == "kg" or k == "m" then return "decimal" end
    return "int"
  end
end

local function openKeypad(d, field)
  local inputType = fieldType(d, field)
  if not inputType then return end
  d.page, d.field, d.inputType = "keypad", field, inputType
  local n = d.values[field]
  d.input = ""
  if n ~= nil then
    if inputType == "clock" then d.input = tostring(tonumber(timeText(n):gsub(":", ""), 10))
    else d.input = tostring(n) end
  end
  d.replace, d.error = true, nil
end

-- All integral scores and their totals fit exactly on single-precision Lua builds.
local scoreLimit = 9999999

local function inputValue(d)
  if d.input == "" then return nil end
  local n = tonumber(d.input)
  if not n then return nil, "number" end
  if d.inputType == "clock" then
    if n%100 >= 60 then return nil, "seconds" end
    n = math.floor(n/100)*60 + n%100
  elseif d.field == "movementReps" and n > d.wod.moves[d.values.movement][3] then
    return nil, "target"
  end
  if n > scoreLimit then return nil, "limit" end
  if perRound[d.values.kind] then
    local remaining = scoreLimit - n
    for key, score in pairs(d.values) do
      if key ~= d.field and key:match("^round%d+$") then
        if score > remaining then return nil, "sumLimit" end
        remaining = remaining - score
      end
    end
  end
  return n
end

local function keyAction(d, key)
  d.error = nil
  if key == "ok" then
    local n, err = inputValue(d)
    if err then d.error = err; return end
    d.values[d.field], d.page = n, "form"
  elseif key == "clear" then d.input, d.replace = "", false
  elseif key == "del" then d.input, d.replace = d.input:sub(1, -2), false
  elseif key:match("^%d$") or ((key == "." or key == ",") and d.inputType == "decimal") then
    local text = d.replace and "" or d.input
    if key == "," then key = "." end
    if key == "." then
      if text:find(".", 1, true) then return end
      if text == "" then text = "0" end
    end
    if #text < 9 then d.input = text .. key end
    d.replace = false
  end
end

function R.action(d, id)
  if type(id) ~= "string" then return end
  if id == "back" or id == "result:cancel" then
    if d.page == "form" or not d.values then return "cancel" end
    d.page = "form"
    return
  end
  if d.page == "form" then
    if id == "primary" or id == "result:save" then return "save" end
    if id == "result:formats" and not d.fixed then d.page = "formats"
    elseif id == "result:movement" and d.wod and d.wod.moves then d.page = "moves"
    elseif id == "result:roundPrev" then d.round = math.max(1, d.round-1)
    elseif id == "result:roundNext" then
      if d.round < d.count or not d.fixed then
        d.round = d.round+1
        d.count = math.max(d.round, d.count)
      end
    else
      local field = id:match("^result:field:(.+)$")
      if field then openKeypad(d, field) end
    end
  elseif d.page == "keypad" then
    local key = id:match("^result:key:(.+)$") or (id == "primary" and "ok")
    if key then keyAction(d, key) end
  elseif d.page == "formats" then
    local k = id:match("^result:kind:(.+)$")
    if k and names[k] then useFormat(d, k) end
  elseif d.page == "moves" then
    local i = tonumber(id:match("^result:move:(%d+)$"))
    if i and (i == 0 or d.wod.moves[i]) then
      if d.values.movement ~= i then d.values.movementReps, d.values.extra = nil, nil end
      d.values.movement = i > 0 and i or nil
      d.page = "form"
    end
  end
end

local function fieldLabel(d, key, tr)
  local k = d.values.kind
  if key == "rounds" then return tr("Полные круги", "Completed rounds") end
  if key == "extra" then return tr("Дополнительные повторы", "Additional reps") end
  if key == "movementReps" then
    local max = d.wod.moves[d.values.movement][3]
    return tr("Повторы из ", "Reps out of ") .. max
  end
  if key == "time" then return tr("Время финиша (мм:сс)", "Finish time (mm:ss)") end
  if k == "roundTime" then return tr("Время раунда (мм:сс)", "Round time (mm:ss)") end
  if k == "kg" then return tr("Вес (кг)", "Weight (kg)") end
  if k == "m" then return tr("Дистанция (м)", "Distance (m)") end
  if k == "kcal" then return tr("Калории (ккал)", "Calories (kcal)") end
  if k == "points" or k == "roundPoints" then return tr("Очки", "Points") end
  return tr("Повторы", "Reps")
end

function R.draw(d, ui, c, g, w, h)
  local tr, v = ui.tr, d.values
  local margin, gap = 18, 8
  local width = w - margin*2
  local footerH = h < 600 and 54 or 66
  local footerY = h - margin - footerH
  local function label(x,y,s,size,align,maxWidth)
    ui.fitLabel(c,g,x,y,s,size,15,align,maxWidth or width)
  end
  local function button(x,y,bw,bh,title,id,selected)
    ui.button(c,g,x,y,bw,bh,title,"result:"..id,15,selected)
  end
  local function rowButtons(y, bh, options)
    local n = #options
    local bw = math.floor((width - (n-1)*gap)/n)
    for i, opt in ipairs(options) do
      if opt[2] then button(margin+(i-1)*(bw+gap), y, bw, bh, opt[1], opt[2], opt[3]) end
    end
  end
  local cancel = {tr("Отмена","Cancel"), "cancel"}
  local function localName(k)
    if k == "time" and d.record.mode == 2 and d.record.status == "TIME CAP" then k = "cap" end
    return tr(names[k][1], names[k][2])
  end
  local function menu(items, cols)
    local top = 72
    local rows = math.ceil(#items/cols)
    local bh = math.min(88, math.floor((footerY-top-gap*rows)/rows))
    local bw = math.floor((width-gap*(cols-1))/cols)
    for i,item in ipairs(items) do
      button(margin+(i-1)%cols*(bw+gap), top+math.floor((i-1)/cols)*(bh+gap),
        bw,bh,item[1],item[2],item[3])
    end
    rowButtons(footerY,footerH,{cancel})
  end

  if d.page == "formats" then
    label(margin,margin,tr("Что записать?", "What did you score?"),"large")
    local items = {}
    for _, k in ipairs(formats) do
      items[#items+1] = {localName(k),"kind:"..k,v and (k==v.kind or (k=="time" and v.kind=="cap"))}
    end
    menu(items,2)
  elseif d.page == "moves" then
    label(margin,margin,tr("Упражнение", "Movement"),"large")
    local items = {{tr("Только полные круги","Full rounds only"), "move:0", not v.movement}}
    for i, move in ipairs(d.wod.moves) do
      items[#items+1] = {tr(move[1],move[2]) .. "  ("..move[3]..")", "move:"..i, v.movement==i}
    end
    menu(items,1)
  elseif d.page == "keypad" then
    label(margin,margin,fieldLabel(d,d.field,tr),"large")
    local text = d.input
    if text == "" then text = "—"
    elseif d.inputType == "clock" then
      local n = tonumber(text) or 0
      text = string.format("%02d:%02d", math.floor(n/100), n%100)
    else text = tr(text:gsub("%.",","),text) end
    local hint
    if d.error == "seconds" then hint = tr("Секунды от 00 до 59", "Seconds must be 00–59")
    elseif d.error == "target" then hint = tr("Максимум ", "Maximum ") .. d.wod.moves[v.movement][3]
    elseif d.error == "limit" then hint = tr("До ", "Max ") .. scoreLimit
    elseif d.error == "sumLimit" then hint = tr("Итог до ", "Total max ") .. scoreLimit
    elseif d.error then hint = tr("Введите число", "Enter a number") end
    label(margin,65,text,"large",nil,math.floor(width/2))
    if hint then label(w-margin,70,hint,"small","right",math.floor(width/2)) end
    local top = 118
    local bh = math.floor((footerY-top-gap*4)/4)
    for row=1,3 do
      local keys = {}
      for col=1,3 do
        local n = tostring((row-1)*3+col)
        keys[col] = {n,"key:"..n}
      end
      rowButtons(top+(row-1)*(bh+gap),bh,keys)
    end
    local sep = tr(",",".")
    rowButtons(top+3*(bh+gap),bh,{
      {tr("Стереть","Delete"), "key:del"}, {"0","key:0"},
      {sep, d.inputType=="decimal" and "key:"..sep}
    })
    rowButtons(footerY,footerH,{cancel,{tr("Очистить","Clear"),"key:clear"},{tr("Готово","Done"),"key:ok",true}})
  else
    local heading = tr("Результат", "Result")
    if d.wod then heading = heading .. " · " .. d.wod.name end
    label(margin,margin,heading,"large")
    local top = 70
    if d.fixed then
      label(margin,top,localName(v.kind),"medium")
      top = top+42
    else
      button(margin,top,width,50,tr("Формат", "Format") .. "   " .. localName(v.kind),"formats")
      top = top+50+gap
    end
    local previewY = footerY-52
    local fields
    if v.kind == "rounds" and d.wod and d.wod.moves then
      fields = {"rounds","movement"}
      if v.movement then fields[3] = "movementReps" end
    elseif v.kind == "rounds" or v.kind == "cap" then fields = {"rounds","extra"}
    elseif perRound[v.kind] then fields = {"roundIndex", "round"..d.round}
    elseif v.kind == "time" then fields = {"time"}
    else fields = {"amount"} end
    local bh = math.min(88, math.floor((previewY-top-gap*#fields)/#fields))
    for i,key in ipairs(fields) do
      local y = top+(i-1)*(bh+gap)
      if key == "movement" then
        local move = d.wod.moves[v.movement]
        local name = move and tr(move[1],move[2]) or tr("Выбрать","Choose")
        button(margin,y,width,bh,tr("Упражнение","Movement").."   "..name,"movement")
      elseif key == "roundIndex" then
        local bw = math.floor(width/4)
        if d.round > 1 then button(margin,y,bw,bh,tr("Назад","Previous"),"roundPrev") end
        label(math.floor(w/2),y+math.floor((bh-29)/2),
          tr("Раунд ","Round ")..d.round.."/"..d.count,"medium","center",width-2*bw-2*gap)
        if d.round < d.count or not d.fixed then
          button(w-margin-bw,y,bw,bh,tr("Далее","Next"),"roundNext")
        end
      else
        local n = v[key]
        local shown = "—"
        if n ~= nil then
          if fieldType(d,key) == "clock" then shown = timeText(n)
          else local s = tostring(n); shown = tr(s:gsub("%.",","),s) end
        end
        button(margin,y,width,bh,fieldLabel(d,key,tr).."   "..shown,"field:"..key)
      end
    end
    local preview = format(R.value(d),tr)
    label(margin,previewY,tr("Итог", "Score").."   "..(preview ~= "" and preview or "—"),"medium")
    rowButtons(footerY,footerH,{cancel,{tr("Сохранить","Save"),"save",true}})
  end
end

return R
