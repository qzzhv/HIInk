-- CrossFit Clock for XTEINK X4 Pro / XTOS Licorice.
local fields = {
  mode={1,6,1,1}, language={1,2,1,1}, prep={0,30,5,10}, minutes={1,90,1,12},
  cap={0,90,1,0}, every={15,180,15,60}, emomRounds={1,30,1,10}, tabRounds={1,30,1,8},
  stations={1,9,1,5}, stationSecs={15,180,15,60}, stationRounds={1,9,1,3},
  stationRest={0,300,15,60}, splitRounds={1,15,1,5}, splitRest={0,300,15,180}
}
local cfg = {}
for k,s in pairs(fields) do cfg[k]=s[4] end
local page, stage, wodIndex = "home","setup",nil
local plan, splits, scores = {},{},{}
local resultPage, scoreRound, scoreDraft = 1,nil,""
local anchor,bank,laps,roundStart = 0,0,0,0
local result, alarm, awakeAt
local buttons = {}
local floor,ceil=math.floor,math.ceil
local function tr(ru,en) return cfg.language==2 and en or ru end
local function mmss(sec) return string.format("%02d:%02d",floor(sec/60),floor(sec%60)) end
local function save(c)
  local rows={}
  for k in pairs(fields) do rows[#rows+1]=k.."="..cfg[k] end
  c.storage:write("settings.txt",table.concat(rows,"\n"))
end
local function loadSettings(c)
  local ok,data=pcall(function() return c.storage:read("settings.txt") end)
  if not ok or type(data)~="string" then return end
  for k,raw in data:gmatch("(%a+)=(%d+)") do
    local spec,v=fields[k],tonumber(raw)
    if spec and v>=spec[1] and v<=spec[2] and (v-spec[1])%spec[3]==0 then cfg[k]=v end
  end
end
local function since(now,start) return (now-0.0-start)%4294967296.0 end
local function elapsed(now) return bank+(stage=="running" and since(now,anchor) or 0) end
local function duration()
  if plan.mode==1 then return plan.minutes*60 end
  if plan.mode==2 and plan.cap>0 then return plan.cap*60 end
  if plan.mode==3 then return plan.emomRounds*plan.every end
  if plan.mode==4 then return plan.tabRounds*30 end
  if plan.mode==5 then
    return (plan.stations*plan.stationSecs+plan.stationRest)*plan.stationRounds-plan.stationRest
  end
end
local function stationAt(ms)
  local sec=math.max(0,floor(ms/1000))
  local work=plan.stations*plan.stationSecs
  local cycle=work+plan.stationRest
  local offset=sec%cycle
  return math.min(plan.stationRounds,floor(sec/cycle)+1), offset<work and floor(offset/plan.stationSecs)+1 or 0
end
local function scoredRounds()
  if plan.mode~=5 or bank<0 then return 0 end
  if result=="FINISH" then return plan.stationRounds end
  local round,station=stationAt(bank)
  return station==0 and round or math.min(round,plan.stationRounds)
end
local function sync(now)
  local ms=elapsed(now)
  if stage~="running" then return ms end
  local limit=duration()
  if limit and ms>=limit*1000 then
    bank,stage,result=limit*1000,"finished",plan.mode==2 and "TIME CAP" or "FINISH"
    scoreRound=nil
    return bank
  end
  if scoreRound then
    local round,station=stationAt(ms)
    if station~=0 or round~=scoreRound then scoreRound=nil end
  end
  return ms
end
local function face(ms)
  if stage=="finished" then return "En",floor(ms/1000),false,result end
  if ms<0 then return "Pr",ceil(-ms/1000),false,"GET READY" end
  local sec=floor(ms/1000)
  if plan.mode==1 then return string.format("%02d",laps),duration()-sec,false,"WORK" end
  if plan.mode==2 then return "UP",sec,false,"WORK" end
  if plan.mode==6 then
    local rest=ms<roundStart
    return string.format("%02d",math.min(#splits+1,plan.splitRounds)),
      rest and ceil((roundStart-ms)/1000) or floor((ms-roundStart)/1000),rest,rest and "REST" or "WORK"
  end
  if plan.mode==5 then
    local r,s=stationAt(ms)
    local cycle=plan.stations*plan.stationSecs+plan.stationRest
    local offset=sec%cycle
    return string.format("%02d",r),s==0 and cycle-offset or plan.stationSecs-offset%plan.stationSecs,s==0,s==0 and "REST" or "WORK"
  end
  local period=plan.mode==3 and plan.every or 30
  local offset=sec%period
  local round=string.format("%02d",floor(sec/period)+1)
  if plan.mode==4 and offset>=20 then return round,30-offset,true,"REST" end
  return round,(plan.mode==4 and 20 or period)-offset,false,"WORK"
end
local function cancelAlarm()
  if alarm then alarm:cancel(); alarm=nil end
end
local function wakeLock(c,now)
  if not c.device or not c.device.keep_awake then return end
  if stage=="running" then
    if not awakeAt or since(now,awakeAt)>=30000 then c.device:keep_awake(90000); awakeAt=now end
  elseif awakeAt then c.device:keep_awake(0); awakeAt=nil end
end
local function update(c)
  cancelAlarm()
  local now=c.clock:millis()
  local ms=sync(now)
  wakeLock(c,now)
  c:invalidate()
  if stage=="running" then
    alarm=c:after(math.max(20,1000-floor(ms%1000)),function() alarm=nil; update(c) end)
  end
end
local ink={[0]={fill=true,color=0},[15]={fill=true,color=15}}
local function rect(g,x,y,w,h,color)
  g:rect(floor(x),floor(y),floor(w),floor(h),ink[color])
end
local function label(c,g,x,y,s,size,color,align)
  local font=c.fonts[size]
  if align=="center" then x=x-font:measure(s)/2 elseif align=="right" then x=x-font:measure(s) end
  g:text(floor(x),floor(y),s,{font=font,color=color})
end
local function fitLabel(c,g,x,y,s,size,color,align,maxWidth)
  if c.fonts[size]:measure(s)>maxWidth and size=="large" then size="medium" end
  if c.fonts[size]:measure(s)>maxWidth then size="small" end
  label(c,g,x,y,s,size,color,align)
end
local function hit(x,y,w,h,id)
  buttons[#buttons+1]={x=x,y=y,w=w,h=h,id=id}
end
local function button(c,g,x,y,w,h,title,id,fg,selected)
  g:rect(floor(x),floor(y),floor(w),floor(h),{color=fg,line_width=selected and 3 or 1})
  local line=tonumber(c.fonts.medium.line_height) or 24
  fitLabel(c,g,x+w/2,y+(h-line)/2,title,"medium",fg,"center",w-10)
  hit(x,y,w,h,id)
end


local modes = {
  {"AMRAP", "AMRAP"}, {"На время", "For Time"}, {"EMOM", "EMOM"},
  {"Табата", "Tabata"}, {"Станции", "Stations"}, {"Раунды на время", "Each round for time"}
}
local function modeName(n)
  return tr(modes[n][1], modes[n][2])
end

local function stationWod(name, stations, loads)
  local lines = {
    {"3 раунда на максимум повторов", "3 rounds for maximum reps"},
    {"По 1 мин на станцию", "1 minute at each station"},
    {"Между раундами 1 мин отдыха", "Rest 1 minute between rounds"}
  }
  for i, station in ipairs(stations) do
    local load = loads[i]
    lines[#lines+1] = load and {station[1].."   "..load[1], station[2].."   "..load[2]} or station
  end
  lines[#lines+1] = {"Rx М/Ж, вес и высота округлены", "Rx loads and heights shown as men/women"}
  return {name=name, mode=5, stations=stations, lines=lines,
    overrides={stations=5, stationSecs=60, stationRounds=3, stationRest=60}}
end
local wods = {
  {name="Cindy", mode=1, overrides={minutes=20}, lines={
    {"Максимум кругов за 20 минут", "As many rounds as possible in 20 minutes"},
    {"5 подтягиваний", "5 pull-ups"}, {"10 отжиманий", "10 push-ups"},
    {"15 приседаний", "15 air squats"}}},
  {name="Fran", mode=2, overrides={cap=0}, lines={
    {"21, 15 и 9 повторений на время", "21, 15 and 9 reps of each, for time"},
    {"Трастеры со штангой", "Barbell thrusters"}, {"Подтягивания", "Pull-ups"},
    {"Rx М/Ж   43/29,5 кг", "Rx men/women   95/65 lb"}}},
  {name="Chelsea", mode=3, overrides={emomRounds=30, every=60}, lines={
    {"Каждую минуту в течение 30 минут", "Every minute for 30 minutes"},
    {"5 подтягиваний", "5 pull-ups"}, {"10 отжиманий", "10 push-ups"},
    {"15 приседаний", "15 air squats"}}},
  stationWod("Fight Gone Bad", {
    {"Броски мяча в цель", "Wall-ball shots"}, {"Тяга сумо до подбородка", "Sumo deadlift high pulls"},
    {"Прыжки на тумбу", "Box jumps"}, {"Жимовой швунг", "Push presses"},
    {"Гребля (калории)", "Row for calories"}}, {
    {"9/6,4 кг на 3/2,7 м", "20/14 lb to 10/9 ft"}, {"34/25 кг", "75/55 lb"},
    {"51 см", "20 in"}, {"34/25 кг", "75/55 lb"}}),
  stationWod("Hope", {
    {"Бёрпи", "Burpees"}, {"Рывок в стойку", "Power snatches"},
    {"Прыжки на тумбу", "Box jumps"}, {"Трастеры", "Thrusters"},
    {"Подтягивания до груди", "Chest-to-bar pull-ups"}}, {
    [2]={"34/25 кг", "75/55 lb"}, [3]={"61/51 см", "24/20 in"}, [4]={"34/25 кг", "75/55 lb"}}),
  {name="Barbara", mode=6, overrides={splitRounds=5, splitRest=180}, lines={
    {"5 раундов, каждый на время", "5 rounds, time each separately"},
    {"20 подтягиваний", "20 pull-ups"}, {"30 отжиманий", "30 push-ups"},
    {"40 подъёмов корпуса", "40 sit-ups"}, {"50 приседаний", "50 air squats"},
    {"Между раундами 3 минуты отдыха", "Rest 3 minutes between rounds"}}}
}

local modeFields = {
  {"minutes"}, {"cap"}, {"emomRounds","every"}, {"tabRounds"},
  {"stationRounds","stations","stationSecs","stationRest"}, {"splitRounds","splitRest"}
}
local fieldLabels = {
  minutes={"Длительность","Duration"}, cap={"Лимит времени","Time cap"},
  emomRounds={"Раунды","Rounds"}, every={"Интервал","Interval"},
  tabRounds={"Раунды","Rounds"}, stations={"Станции","Stations"},
  stationRounds={"Раунды","Rounds"}, stationSecs={"На станцию","Per station"},
  stationRest={"Отдых между раундами","Rest between rounds"}, splitRounds={"Раунды","Rounds"},
  splitRest={"Отдых между раундами","Rest between rounds"}, prep={"До старта","Countdown"}
}
local modeHints = {
  {"Максимум кругов за отведённое время", "Complete as many rounds as possible"},
  {"Заверши тренировку и отметь финиш", "Finish the workout and record your time"},
  {"Начинай новый раунд по сигналу таймера", "Start a round at the beginning of each interval"},
  {"20 секунд работы, 10 секунд отдыха", "20 seconds of work, 10 seconds of rest"},
  {"Отдых после всех станций раунда", "Rest after completing every station in a round"},
  {"Отмечай финиш каждого раунда", "Record each round as you finish it"}
}
local function fieldValue(key)
  local n = cfg[key]
  if key == "cap" and n == 0 then return tr("Без лимита","No cap") end
  if key == "minutes" or key == "cap" then return n..tr(" мин"," min") end
  if key == "prep" then return n..tr(" с"," s") end
  if key == "every" or key == "stationSecs" or key == "stationRest" or key == "splitRest" then
    return mmss(n)
  end
  return tostring(n)
end
local function menuField(c,g,w,y,key)
  local m, side, controls = 18, 48, 216
  local left = w-m-controls
  local title = fieldLabels[key]
  fitLabel(c,g,m,y+10,tr(title[1],title[2]),"medium",15,nil,left-m-8)
  button(c,g,left,y,side,side,"−","-"..key,15)
  fitLabel(c,g,left+controls/2,y+10,fieldValue(key),"medium",15,"center",controls-2*side-6)
  button(c,g,w-m-side,y,side,side,"+","+"..key,15)
end

local function drawMenu(c,g,w,h)
  local m, gap, top = 18, 12, 88
  local timerTitle, wodTitle, settingsTitle = tr("Таймеры","Timers"), "WOD", tr("Настройки","Settings")
  local title = "CrossFit Clock"
  if page == "timers" then title = timerTitle
  elseif page == "wods" then title = wodTitle
  elseif page == "settings" then title = settingsTitle
  elseif page == "setup" then title = modeName(cfg.mode)
  elseif page == "card" then title = wods[wodIndex].name end
  fitLabel(c,g,m,19,title,"large",15,nil,w-2*m-(page=="home" and 0 or 132))
  rect(g,m,70,w-2*m,2,15)

  if page == "home" or page == "timers" or page == "wods" then
    local homeNames, homeIds = {timerTitle,wodTitle,settingsTitle}, {"timers","wods","settings"}
    local count = page == "home" and 3 or (page == "timers" and #modes or #wods)
    local cols = w>h and page~="home" and 2 or 1
    local rows = math.ceil(count/cols)
    local bw = floor((w-2*m-(cols-1)*gap)/cols)
    local bh = math.min(120,floor((h-top-m-(rows-1)*gap)/rows))
    local y0 = top+floor((h-top-m-rows*bh-(rows-1)*gap)/2)
    for i=1,count do
      local item, id
      if page=="home" then item,id=homeNames[i],homeIds[i]
      elseif page=="timers" then item,id=modeName(i),"mode"..i
      else item,id=wods[i].name,"wod"..i end
      button(c,g,m+((i-1)%cols)*(bw+gap),y0+floor((i-1)/cols)*(bh+gap),bw,bh,item,id,15)
    end
  elseif page == "settings" then
    label(c,g,m,top,"Русский / English","medium",15)
    local bw = floor((w-2*m-gap)/2)
    button(c,g,m,top+42,bw,60,"Русский","ru",15,cfg.language==1)
    button(c,g,m+bw+gap,top+42,bw,60,"English","en",15,cfg.language==2)
    menuField(c,g,w,top+145,"prep")
  elseif page == "setup" then
    local hint = modeHints[cfg.mode]
    fitLabel(c,g,m,top,tr(hint[1],hint[2]),"medium",15,nil,w-2*m)
    local keys = modeFields[cfg.mode]
    local y0, footer = top+48, h-74
    local step = math.min(80,floor((footer-y0-6)/#keys))
    for i,key in ipairs(keys) do menuField(c,g,w,y0+(i-1)*step,key) end
    button(c,g,m,footer,w-2*m,56,tr("Старт","Start"),"primary",15)
  elseif page == "card" then
    local lines = wods[wodIndex].lines
    local footer = h-74
    local spacing = math.min(56,floor((footer-top-gap)/#lines))
    for i,pair in ipairs(lines) do
      fitLabel(c,g,m,top+(i-1)*spacing,tr(pair[1],pair[2]),"medium",15,nil,w-2*m)
    end
    button(c,g,m,footer,w-2*m,56,tr("Старт","Start"),"primary",15)
  end
  if page ~= "home" then
    button(c,g,w-m-116,11,116,48,tr("Назад","Back"),"back",15)
  end
end


-- Solid seven-segment glyphs. Three bars per stroke bevel its ends on the pixel grid.
local segmentMap = {["0"]="abcdef",["1"]="bc",["2"]="abged",["3"]="abgcd",
  ["4"]="fgbc",["5"]="afgcd",["6"]="afgecd",["7"]="abc",["8"]="abcdefg",
  ["9"]="abfgcd",U="fbcde",P="abfge",r="ge",E="afged",n="gec"}
local segmentBars = {
  a={3,0,20,5},g={3,20,20,5},d={3,40,20,5},
  f={0,3,5,18},b={21,3,5,18},e={0,24,5,18},c={21,24,5,18}
}
local function solidDigits(g,value,x,y,w,h,color)
  local units = -4
  for ch in value:gmatch(".") do units = units + (ch == ":" and 6 or 26) + 4 end
  local scale = math.min(w/units,h/45)
  x,y = x+(w-units*scale)/2,y+(h-45*scale)/2
  local function bar(bx,by,bw,bh)
    local left,top = floor(x+bx*scale),floor(y+by*scale)
    rect(g,left,top,math.max(1,floor(x+(bx+bw)*scale)-left),
                    math.max(1,floor(y+(by+bh)*scale)-top),color)
  end
  for ch in value:gmatch(".") do
    if ch == ":" then
      bar(0,12,6,6)
      bar(0,27,6,6)
      x = x+10*scale
    else
      for stroke in (segmentMap[ch] or ""):gmatch(".") do
        local b = segmentBars[stroke]
        local bx,by,bw,bh = b[1],b[2],b[3],b[4]
        for inset=0,2 do
          local cut = 2-inset
          if bw>bh then bar(bx+cut,by+inset,bw-2*cut,bh-2*inset)
          else bar(bx+inset,by+cut,bw-2*inset,bh-2*cut) end
        end
      end
      x = x+30*scale
    end
  end
end

local function phaseName(phase)
  if phase=="GET READY" then return tr("До старта","Get ready")
  elseif phase=="WORK" then return tr("Работа","Work")
  elseif phase=="REST" then return tr("Отдых","Rest")
  elseif phase=="FINISH" then return tr("Финиш","Finish")
  elseif phase=="TIME CAP" then return tr("Лимит времени","Time cap")
  else return tr("Остановлено","Stopped") end
end

local function boardFooter(c,g,w,h,fg,second,id)
  local first = tr("Пауза","Pause")
  if stage=="finished" then first=tr("Повторить","Repeat")
  elseif stage=="paused" then first=tr("Продолжить","Resume") end
  local bw=second and floor((w-44)/2) or w-36
  button(c,g,18,h-72,bw,54,first,"primary",fg)
  if second then button(c,g,26+bw,h-72,w-44-bw,54,second,id,fg) end
end

local function drawScore(c,g,w,h,seconds,phase,fg)
  local landscape=w>h
  local x=landscape and floor(w*.4) or 18
  local top=landscape and 63 or floor(h*.34)
  local bw=floor((w-x-34)/3)
  local bh=floor((h-88-top-24)/4)
  local leftWidth=landscape and x-42 or w-36
  fitLabel(c,g,18,12,tr("Очки за раунд ","Round score ")..scoreRound,"large",fg,nil,w-36)
  rect(g,18,51,w-36,2,fg)
  local live=phase=="REST" and (phaseName(phase).."  "..mmss(seconds)) or phaseName(phase)
  if stage=="paused" then live=tr("Пауза","Paused").." / "..live end
  fitLabel(c,g,18,72,live,"medium",fg,nil,leftWidth)
  if scoreDraft~="" then
    solidDigits(g,scoreDraft,20,113,leftWidth-4,landscape and 150 or 112,fg)
  else
    label(c,g,18+leftWidth/2,135,"—","large",fg,"center")
  end
  for i=1,9 do
    button(c,g,x+((i-1)%3)*(bw+8),top+floor((i-1)/3)*(bh+8),bw,bh,
      tostring(i),"digit"..i,fg)
  end
  button(c,g,x,top+3*(bh+8),bw,bh,tr("Стереть","Erase"),"erase",fg)
  button(c,g,x+bw+8,top+3*(bh+8),bw,bh,"0","digit0",fg)
  local half=floor((w-44)/2)
  button(c,g,18,h-72,half,54,tr("Отмена","Cancel"),"cancelScore",fg)
  button(c,g,26+half,h-72,w-44-half,54,tr("Сохранить","Save"),"saveScore",fg,true)
end

local function drawRoundsResult(c,g,w,h,ms,fg)
  local scoring=plan.mode==5
  local count=scoring and scoredRounds() or #splits
  local pages=math.max(1,ceil(count/3))
  local page=math.max(1,math.min(resultPage,pages))
  local total=tr("Общее время  ","Elapsed  ")..mmss(floor(math.max(0,ms)/1000))
  if scoring then
    local sum,entered=0,0
    for i=1,count do
      if scores[i]~=nil then sum,entered=sum+scores[i],entered+1 end
    end
    total=tr("Очки  ","Points  ")..(entered>0 and tostring(sum) or "—")..
      tr("   Раундов с очками  ","   Rounds scored  ")..entered.."/"..count
  end
  fitLabel(c,g,18,65,total,"large",fg,nil,w-36)
  local top=119
  local rowH=math.min(72,floor((h-170-top)/3))
  for i=(page-1)*3+1,math.min(page*3,count) do
    local y=top+((i-1)%3)*rowH
    local round=tr("Раунд ","Round ")..i
    if scoring then
      local value=scores[i]~=nil and tostring(scores[i]) or tr("Ввести очки","Enter points")
      button(c,g,18,y,w-36,rowH-6,round.."   /   "..value,"score"..i,fg)
    else
      label(c,g,25,y+4,round,"medium",fg)
      label(c,g,w-25,y+4,mmss(floor(splits[i]/1000)),"large",fg,"right")
      rect(g,18,y+rowH-3,w-36,1,fg)
    end
  end
  if count==0 then label(c,g,18,top,tr("Нет завершённых раундов","No completed rounds"),"medium",fg) end
  if pages>1 then
    if page>1 then button(c,g,18,h-144,90,52,"<","prev",fg) end
    label(c,g,w/2,h-132,page.." / "..pages,"medium",fg,"center")
    if page<pages then button(c,g,w-108,h-144,90,52,">","next",fg) end
  end
end

local function board(c,g,w,h,ms,prefix,seconds,dark,phase)
  local fg,bg=dark and 0 or 15,dark and 15 or 0
  if scoreRound then drawScore(c,g,w,h,seconds,phase,fg); return end
  local mode=plan.mode
  local wod=wodIndex and wods[wodIndex]
  local name=wod and wod.name or modeName(mode)
  local status=phaseName(phase)
  if stage=="paused" then status=tr("Пауза","Paused").." / "..status end
  fitLabel(c,g,18,12,name,"large",fg,nil,w*.52-20)
  fitLabel(c,g,w-18,16,status,"medium",fg,"right",w*.48-22)
  rect(g,18,51,w-36,2,fg)
  local second,id
  if stage=="finished" then
    second=wod and tr("К тренировке","Workout") or tr("Настройки","Settings")
    id="secondary"
    if mode==5 or mode==6 then
      drawRoundsResult(c,g,w,h,ms,fg)
      boardFooter(c,g,w,h,fg,second,id)
      return
    end
  elseif stage=="paused" then
    second=ms<0 and tr("Отменить","Cancel") or tr("Завершить","Finish")
    id="secondary"
  elseif ms>=0 and mode==2 then second,id=tr("Финиш","Finish"),"secondary"
  elseif ms>=0 and mode==1 and laps>0 then second,id=tr("Убрать круг","Undo round"),"undo"
  elseif phase=="REST" and mode==5 then
    local round=stationAt(ms)
    second,id=tr("Очки за раунд ","Score round ")..round,"score"..round
  end
  boardFooter(c,g,w,h,fg,second,id)

  local hint,detail
  local field=tr("Раунд","Round")
  if phase=="GET READY" then field=tr("Старт","Start")
  elseif stage=="finished" then field=tr("Итог","Result")
  elseif mode==1 then field=tr("Круги","Rounds")
  elseif mode==2 then field=tr("Время","Time") end
  if mode==1 then
    hint=tr("Кругов  ","Rounds  ")..laps
    if stage=="running" and ms>=0 then detail=tr("Касание табло  +1 круг","Tap the clock to add a round") end
  elseif mode==2 then
    hint=plan.cap>0 and tr("Лимит  ","Time cap  ")..mmss(plan.cap*60) or tr("Без лимита времени","No time cap")
  elseif mode==5 then
    local round,station=1,1
    if ms>=0 then round,station=stationAt(ms) end
    local function stationName(n)
      local pair=wod and wod.stations and wod.stations[n]
      return pair and tr(pair[1],pair[2]) or tr("Станция ","Station ")..n
    end
    local nextName
    if station==0 then nextName=stationName(1)
    elseif station<plan.stations then nextName=stationName(station+1)
    elseif round<plan.stationRounds and plan.stationRest>0 then nextName=phaseName("REST")
    elseif round<plan.stationRounds then nextName=stationName(1)
    else nextName=phaseName("FINISH") end
    if station==0 then hint=tr("Раунд ","Round ")..round.."/"..plan.stationRounds
    else hint=station.."/"..plan.stations.."   "..stationName(station) end
    detail=tr("Далее  ","Next  ")..nextName
  elseif mode==6 then
    hint=tr("Раунд ","Round ")..prefix.."/"..plan.splitRounds
    if phase=="WORK" and stage=="running" then detail=tr("Касание табло завершает раунд","Tap the clock to finish this round")
    elseif #splits>0 then detail=tr("Последний раунд  ","Last round  ")..mmss(floor(splits[#splits]/1000)) end
  else
    hint=tr("Раундов  ","Rounds  ")..(mode==3 and plan.emomRounds or plan.tabRounds)
  end
  local landscape=w>h
  local endY=h-157
  if landscape then
    local fw=floor(w*.22)
    rect(g,18,64,fw,endY-64,fg)
    fitLabel(c,g,18+fw/2,73,field,"medium",bg,"center",fw-16)
    solidDigits(g,prefix,28,106,fw-20,endY-121,bg)
    solidDigits(g,mmss(seconds),fw+32,69,w-fw-50,endY-74,fg)
  else
    local fw=floor(w*.36)
    rect(g,18,70,fw,155,fg)
    fitLabel(c,g,18+fw/2,76,field,"medium",bg,"center",fw-14)
    solidDigits(g,prefix,28,108,fw-20,100,bg)
    solidDigits(g,mmss(seconds),18,247,w-36,endY-262,fg)
  end
  if hint then fitLabel(c,g,18,endY+5,hint,"large",fg,nil,w-36) end
  if detail then fitLabel(c,g,18,endY+46,detail,"medium",fg,nil,w-36) end
  if stage=="running" and phase=="WORK" and (mode==1 or mode==6) then
    hit(18,63,w-36,h-143,"count")
  end
end


local function start(now)
  plan={}
  for k,v in pairs(cfg) do plan[k]=v end
  if wodIndex then
    local wod=wods[wodIndex]
    plan.mode=wod.mode
    for k,v in pairs(wod.overrides) do plan[k]=v end
  end
  stage,anchor,bank,laps,roundStart="running",now,-cfg.prep*1000,0,0
  splits,scores,resultPage,scoreRound,result={},{},1,nil,nil
end
local function markRound(ms)
  if ms<0 then return end
  if plan.mode==1 then laps=math.min(99,laps+1)
  elseif plan.mode==6 and ms>=roundStart then
    splits[#splits+1]=ms-roundStart
    if #splits==plan.splitRounds then
      bank,stage,result=ms,"finished","FINISH"
    else roundStart=ms+plan.splitRest*1000 end
  end
end
local function returnToSetup()
  stage,page,scoreRound="setup",wodIndex and "card" or "setup",nil
end
local function back(now)
  if scoreRound then scoreRound=nil; return true end
  if stage=="setup" then
    if page=="home" then return false end
    if page=="card" then page,wodIndex="wods",nil
    elseif page=="setup" then page="timers"
    else page="home" end
  elseif stage=="running" then bank,stage=elapsed(now),"paused"
  else returnToSetup() end
  return true
end
local function action(c,id,now)
  if id=="back" then return back(now) end
  if scoreRound then
    local digit=id:match("^digit(%d)$")
    if digit and #scoreDraft<4 then scoreDraft=scoreDraft..digit
    elseif id=="erase" then scoreDraft=scoreDraft:sub(1,-2)
    elseif id=="saveScore" then scores[scoreRound]=tonumber(scoreDraft); scoreRound=nil
    elseif id=="cancelScore" then scoreRound=nil end
    return true
  end
  if stage=="setup" then
    if id=="primary" and (page=="card" or page=="setup") then start(now)
    elseif id=="timers" or id=="wods" or id=="settings" then page,wodIndex=id,nil
    elseif id:match("^mode[1-6]$") then
      cfg.mode=tonumber(id:sub(5)); page,wodIndex="setup",nil; pcall(save,c)
    elseif id:match("^wod[1-6]$") then wodIndex=tonumber(id:sub(4)); page="card"
    elseif id=="en" or id=="ru" then cfg.language=id=="en" and 2 or 1; pcall(save,c)
    else
      local sign,name=id:match("^([+-])(%a+)$")
      local spec=fields[name]
      if spec then
        local step=sign=="+" and spec[3] or -spec[3]
        cfg[name]=math.max(spec[1],math.min(spec[2],cfg[name]+step))
        pcall(save,c)
      end
    end
    return true
  end
  local ms=elapsed(now)
  local score=tonumber(id:match("^score(%d+)$"))
  if score and plan.mode==5 then
    local round,station=stationAt(ms)
    if (stage=="finished" and score>=1 and score<=scoredRounds()) or
       (stage=="running" and ms>=0 and station==0 and score==round) then
      scoreRound,scoreDraft=score,scores[score] and tostring(scores[score]) or ""
    end
  elseif id=="prev" or id=="next" then
    local count=plan.mode==5 and scoredRounds() or #splits
    resultPage=math.max(1,math.min(ceil(count/3),resultPage+(id=="next" and 1 or -1)))
  elseif id=="primary" then
    if stage=="finished" then start(now)
    elseif stage=="running" then bank,stage=ms,"paused"
    else anchor,stage=now,"running" end
  elseif id=="secondary" then
    if stage=="finished" or (stage=="paused" and ms<0) then returnToSetup()
    elseif stage=="paused" or (stage=="running" and plan.mode==2 and ms>=0) then
      bank,stage,result=ms,"finished",plan.mode==2 and "FINISH" or "STOPPED"
    elseif stage=="running" then markRound(ms) end
  elseif id=="count" and stage=="running" then markRound(ms)
  elseif id=="undo" and stage=="running" and plan.mode==1 then laps=math.max(0,laps-1) end
  return true
end
function on_draw(c,g)
  buttons={}
  local w,h=c.screen.width,c.screen.height
  if stage=="setup" then g:clear(0); drawMenu(c,g,w,h); return end
  local now=c.clock:millis()
  local ms=sync(now)
  if stage=="finished" then cancelAlarm(); wakeLock(c,now) end
  local prefix,sec,dark,phase=face(ms)
  g:clear(dark and 15 or 0)
  board(c,g,w,h,ms,prefix,sec,dark,phase)
end
function on_input(c,ev)
  if ev.phase~="up" then return true end
  local now=c.clock:millis()
  local previous,editing=stage,scoreRound
  sync(now)
  if previous~=stage or editing~=scoreRound then update(c); return true end
  local handled=true
  if ev.type=="key" then
    if ev.key=="back" then handled=back(now)
    elseif ev.key=="up" or ev.key=="ok" then action(c,"primary",now)
    elseif ev.key=="down" and stage~="setup" then action(c,"secondary",now) end
  elseif ev.type=="pointer" and not (ev.gesture and ev.gesture:match("^swipe")) then
    for _,b in ipairs(buttons) do
      if ev.x>=b.x and ev.x<b.x+b.w and ev.y>=b.y and ev.y<b.y+b.h then
        action(c,b.id,now); break
      end
    end
  end
  update(c)
  return handled
end
function on_load(c)
  loadSettings(c); c.screen:set_orientation("landscape"); update(c)
end
function on_resume(c)
  c.screen:set_orientation("landscape"); update(c)
end
function on_leave(c)
  cancelAlarm()
  if awakeAt and c and c.device then c.device:keep_awake(0) end
  awakeAt=nil
end
