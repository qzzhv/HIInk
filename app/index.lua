-- CrossFit Clock for XTEINK X4 Pro / XTOS Licorice.
local clockFont=require("clock_font")
local fields = {
  homeWod={0,6,1,0},
  mode={1,6,1,1}, language={1,2,1,1}, prep={0,30,5,10}, minutes={1,90,1,12},
  cap={0,90,1,0}, every={15,180,15,60}, emomRounds={1,30,1,10}, tabRounds={1,30,1,8},
  stations={1,9,1,5}, stationSecs={15,180,15,60}, stationRounds={1,9,1,3},
  stationRest={0,300,15,60}, splitRounds={1,15,1,5}, splitRest={0,300,15,180}
}
local cfg = {}
for k,s in pairs(fields) do cfg[k]=s[4] end
local page, stage, wodIndex = "home","setup",nil
local cardParent="wods"
local editField,draft,replaceDraft,valueParent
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
  button(c,g,left+side+4,y,controls-2*side-8,side,fieldValue(key),"field"..key,15)
  button(c,g,w-m-side,y,side,side,"+","+"..key,15)
end

-- All outlines and advances are generated once, including the letters in Pr, UP and En.
local function solidDigits(g,value,x,y,w,h,color)
  local units=-clockFont.tracking
  for ch in value:gmatch(".") do units=units+clockFont.glyphs[ch].advance end
  local scale=math.min(w/units,h/clockFont.height)
  x,y=x+(w-units*scale)/2,y+(h-clockFont.height*scale)/2
  for ch in value:gmatch(".") do
    local glyph=clockFont.glyphs[ch]
    for _,index in ipairs(glyph.paths) do
      local vertices=clockFont.contours[index]
      local path={}
      for i=1,#vertices,2 do
        path[i]=floor(x+vertices[i]*scale+.5)
        path[i+1]=floor(y+vertices[i+1]*scale+.5)
      end
      g:polygon(path,ink[color])
    end
    x=x+glyph.advance*scale
  end
end

-- Presets change one visible field; all other values remain as configured.
local presets={
  {key="minutes",values={10,15,20}},
  {key="cap",values={0,10,20}},
  {key="emomRounds",values={10,15,20}},
  {key="tabRounds",values={4,8,12}},
  {key="stationRounds",values={3,4,5}},
  {key="splitRounds",values={3,5,7}}
}
local function preview(mode,v)
  if mode==1 then
    return v.minutes*60,cfg.prep>0 and tr("До старта","Countdown") or tr("Обратный отсчёт","Count down"),
      cfg.prep>0 and (cfg.prep..tr(" с"," s")) or ""
  elseif mode==2 then
    if v.cap>0 then return v.cap*60,tr("Лимит времени","Time cap"),tr("Прямой отсчёт","Count up") end
    return 0,tr("Прямой отсчёт","Count up"),tr("Без лимита","No cap")
  elseif mode==3 then
    return v.every,tr("Интервал","Interval"),tr("Раундов  ","Rounds  ")..v.emomRounds
  elseif mode==4 then
    return 20,tr("Работа / отдых","Work / rest"),v.tabRounds..tr(" × 20 / 10 с"," × 20 / 10 s")
  elseif mode==5 then
    return v.stationSecs,tr("На станцию","Per station"),v.stationRounds.." × "..v.stations..tr(" станц."," stations")
  end
  return v.splitRest,tr("Отдых","Rest"),tr("Раундов  ","Rounds  ")..v.splitRounds
end
local function startButton(c,g,x,y,w,h,id)
  rect(g,x,y,w,h,15)
  local name=tr("Старт","Start")
  local font=c.fonts.large
  local left=x+(w-font:measure(name)-27)/2
  local cy=floor(y+h/2)
  g:polygon({floor(left),cy-9,floor(left),cy+9,floor(left+14),cy},ink[0])
  label(c,g,left+27,y+(h-font.line_height)/2,name,"large",0)
  hit(x,y,w,h,id)
end
local function drawHome(c,g,w,h)
  local landscape=w>h
  local m,gap=24,10
  local settingsW=landscape and 142 or 124
  local navX=w-m-settingsW-78-gap
  fitLabel(c,g,m,20,"CrossFit Clock","large",15,nil,navX-m-gap)
  button(c,g,navX,13,78,48,"WOD","wods",15)
  button(c,g,w-m-settingsW,13,settingsW,48,tr("Настройки","Settings"),"settings",15)
  rect(g,m,74,w-2*m,2,15)

  local wod=cfg.homeWod>0 and wods[cfg.homeWod]
  local mode=wod and wod.mode or cfg.mode
  local panel=landscape and floor((w-2*m)*.54) or w-2*m
  local y=94
  local bottom=landscape and h-m or 390
  local heroH=landscape and 157 or 128
  rect(g,m,y,panel,heroH,15)
  fitLabel(c,g,m+16,y+12,wod and wod.name or modeName(mode),"large",0,nil,panel-32)
  local sec,caption,detail=preview(mode,wod and wod.overrides or cfg)
  local digitW=floor(panel*.47)
  local digitY=y+floor((heroH+40)/2)-29
  solidDigits(g,mmss(sec),m+12,digitY,digitW,60,0)
  local metaX=m+digitW+26
  local metaW=panel-digitW-36
  fitLabel(c,g,metaX,digitY+3,caption,"medium",0,nil,metaW)
  if detail~="" then fitLabel(c,g,metaX,digitY+33,detail,"small",0,nil,metaW) end
  if not wod then
    local p=presets[mode]
    local names=fieldLabels[p.key]
    local chipY=landscape and 306 or 267
    label(c,g,m,chipY-31,tr(names[1],names[2]),"small",15)
    local cw=floor((panel-3*gap)/4)
    for i,n in ipairs(p.values) do
      local title=tostring(n)
      if p.key=="minutes" or p.key=="cap" then
        title=n==0 and tr("Без лимита","No cap") or n..tr(" мин"," min")
      end
      button(c,g,m+(i-1)*(cw+gap),chipY,cw,48,title,"preset"..i,15,cfg[p.key]==n)
    end
    button(c,g,m+3*(cw+gap),chipY,cw,48,tr("Своё","Custom"),"customPreset",15)
  else
    for i=1,math.min(2,#wod.lines) do
      local line=wod.lines[i]
      fitLabel(c,g,m,bottom-143+(i-1)*30,tr(line[1],line[2]),"small",15,nil,panel)
    end
  end
  local actionY=bottom-64
  if wod or #modeFields[mode]>1 then
    local editW=floor(panel*.41)
    button(c,g,m,actionY,editW,64,wod and tr("Карточка","Workout") or tr("Изменить","Adjust"),"editHome",15)
    startButton(c,g,m+editW+gap,actionY,panel-editW-gap,64,"primary")
  else
    startButton(c,g,m,actionY,panel,64,"primary")
  end

  local listX=landscape and m+panel+42 or m
  local listW=w-listX-m
  local listY=landscape and 97 or bottom+28
  if landscape then rect(g,listX-21,97,1,bottom-97,15) end
  label(c,g,listX,listY,tr("Таймеры","Timers"),"medium",15)
  local first=listY+35
  local rh=math.min(67,floor((h-m-first-5*7)/6))
  for i=1,#modes do
    local selected=not wod and i==mode
    local by=first+(i-1)*(rh+7)
    if selected then
      g:rect(listX,by,listW,rh,{color=15,line_width=2})
      rect(g,listX,by,6,rh,15)
    else rect(g,listX,by+rh-1,listW,1,15) end
    fitLabel(c,g,listX+14,by+(rh-c.fonts.medium.line_height)/2,modeName(i),
             "medium",15,nil,listW-28)
    hit(listX,by,listW,rh,"mode"..i)
  end
end
local function drawNumber(c,g,w,h)
  local spec=fields[editField]
  local value=tonumber(draft)
  local valid=value and value>=spec[1] and value<=spec[2] and (value-spec[1])%spec[3]==0
  local unit=""
  if editField=="cap" or editField=="minutes" then unit=tr(" мин"," min")
  elseif editField=="prep" or editField=="every" or editField=="stationSecs" or
    editField=="stationRest" or editField=="splitRest" then unit=tr(" с"," s") end
  local m,gap=18,8
  local y=86
  local kw=w>h and floor(w*.45) or w-2*m
  local x=w-m-kw
  local bh=math.min(66,floor((h-174-3*gap)/4))
  local keypadY=w>h and y or 211
  local cw=floor((kw-2*gap)/3)
  label(c,g,m,y+4,(draft=="" and "—" or draft)..unit,"large",15)
  local hint=spec[1].."–"..spec[2]..unit
  if spec[3]>1 then hint=hint..tr(" · шаг "," · step ")..spec[3] end
  fitLabel(c,g,m,y+61,hint,"medium",15,nil,w>h and x-2*m or kw)
  for i,title in ipairs({"1","2","3","4","5","6","7","8","9",tr("Стереть","Erase"),"0"}) do
    local col,row=(i-1)%3,floor((i-1)/3)
    button(c,g,x+col*(cw+gap),keypadY+row*(bh+gap),cw,bh,title,i==10 and "eraseValue" or "value"..title,15)
  end
  if valid and valueParent=="home" then
    local half=floor((w-2*m-gap)/2)
    button(c,g,m,h-74,half,56,tr("Сохранить","Save"),"applyValue",15)
    startButton(c,g,m+half+gap,h-74,w-2*m-gap-half,56,"primary")
  elseif valid then
    button(c,g,m,h-74,w-2*m,56,tr("Готово","Done"),"applyValue",15,true)
  else
    fitLabel(c,g,m,h-62,tr("Введите значение из диапазона","Enter a value in range"),"medium",15,nil,w-2*m)
  end
end

local function drawMenu(c,g,w,h)
  local m, gap, top = 18, 12, 88
  if page=="home" then drawHome(c,g,w,h); return end
  local wodTitle,settingsTitle="WOD",tr("Настройки","Settings")
  local title = "CrossFit Clock"
  if page=="number" then title=tr(fieldLabels[editField][1],fieldLabels[editField][2])
  elseif page == "wods" then title = wodTitle
  elseif page == "settings" then title = settingsTitle
  elseif page == "setup" then title = modeName(cfg.mode)
  elseif page == "card" then title = wods[wodIndex].name end
  fitLabel(c,g,m,19,title,"large",15,nil,w-2*m-132)
  rect(g,m,70,w-2*m,2,15)

  if page=="number" then
    drawNumber(c,g,w,h)
  elseif page=="wods" then
    local row=math.min(80,floor((h-top-m-5*8)/6))
    local launchW=math.min(160,floor(w*.25))
    for i,wod in ipairs(wods) do
      local y=top+(i-1)*(row+8)
      button(c,g,m,y,w-2*m-launchW-8,row,wod.name,"wod"..i,15)
      button(c,g,w-m-launchW,y,launchW,row,tr("Старт","Start"),"runWod"..i,15)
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
    startButton(c,g,m,footer,w-2*m,56,"primary")
  elseif page == "card" then
    local lines = wods[wodIndex].lines
    local footer = h-74
    local spacing = math.min(56,floor((footer-top-gap)/#lines))
    for i,pair in ipairs(lines) do
      fitLabel(c,g,m,top+(i-1)*spacing,tr(pair[1],pair[2]),"medium",15,nil,w-2*m)
    end
    startButton(c,g,m,footer,w-2*m,56,"primary")
  end
  button(c,g,w-m-116,11,116,48,tr("Назад","Back"),"back",15)
end


local function phaseName(phase)
  if phase=="GET READY" then return tr("До старта","Get ready")
  elseif phase=="WORK" then return tr("Работа","Work")
  elseif phase=="REST" then return tr("Отдых","Rest")
  elseif phase=="FINISH" then return tr("Финиш","Finish")
  elseif phase=="TIME CAP" then return tr("Лимит времени","Time cap")
  else return tr("Остановлено","Stopped") end
end

-- Monochrome outlines for the fixed legends on the clock face, in native pixels.
-- The second set of contours cuts out the counters inside letters.
local legends={
  ["AMRAP"]={width=141,height=35,
    ink={{11,0, 18,1, 18,5, 19,5, 19,9, 20,9, 20,13, 21,13, 21,17, 22,17, 22,21, 23,21, 26,35, 19,35, 17,28, 8,28, 7,35, 0,35, 1,27, 3,24, 4,16, 5,16, 5,11, 7,8, 7,3, 8,3, 8,1, 11,1},
      {54,0, 59,1, 59,34, 52,35, 52,14, 51,14, 47,28, 41,28, 37,14, 36,14, 36,35, 29,35, 29,1, 38,1, 43,19, 45,19, 46,12, 49,7, 49,3, 50,3, 50,1, 54,1},
      {65,0, 81,1, 85,4, 86,17, 81,22, 84,26, 84,29, 85,29, 87,35, 80,35, 79,34, 75,23, 71,23, 71,35, 64,34, 64,31, 65,31, 64,13, 65,13, 65,9, 64,9, 64,5, 65,4, 64,4, 64,1},
      {120,0, 136,1, 141,7, 140,20, 136,23, 133,23, 133,24, 126,24, 126,35, 119,35, 119,1},
      {97,1, 107,1, 110,15, 111,15, 111,19, 112,19, 113,28, 115,31, 115,35, 108,35, 107,28, 97,28, 96,35, 89,35, 90,30, 91,30, 91,26, 92,26, 94,13, 95,13, 95,9, 96,9, 96,5, 97,5}},
    holes={{72,7, 71,7, 71,16, 76,17, 76,16, 78,16, 79,12, 80,12, 79,8},
      {127,7, 126,7, 126,17, 133,17, 134,16, 134,9, 132,7},
      {13,8, 12,8, 12,12, 11,12, 10,22, 16,22},
      {103,9, 101,10, 99,22, 105,22}},
  },
  ["WORK"]={width=95,height=24,
    ink={{0,0, 5,0, 8,15, 9,15, 12,0, 18,1, 20,14, 22,14, 24,0, 29,0, 28,9, 27,9, 24,23, 18,23, 16,12, 14,9, 11,23, 5,23},
      {37,0, 46,0, 51,5, 51,18, 45,24, 38,24, 32,18, 32,6, 33,6, 34,2, 36,2},
      {56,0, 68,0, 72,3, 73,9, 72,9, 72,12, 69,14, 69,16, 71,17, 73,23, 67,23, 64,15, 61,15, 61,23, 56,23},
      {77,0, 82,0, 82,9, 84,9, 84,7, 87,5, 87,3, 90,0, 95,0, 95,2, 92,4, 92,6, 89,8, 88,11, 89,11, 90,15, 92,16, 92,18, 94,19, 95,23, 89,23, 87,17, 84,14, 82,16, 82,23, 77,23}},
    holes={{40,4, 37,7, 37,16, 39,19, 42,20, 42,19, 45,19, 45,17, 46,17, 46,7, 44,4},
      {62,4, 61,4, 61,11, 66,11, 67,5}},
  },
  ["REST"]={width=87,height=24,
    ink={{1,0, 14,0, 18,3, 18,11, 14,15, 16,16, 19,23, 13,23, 10,15, 6,15, 6,23, 1,23, 1,21, 0,21, 1,12, 0,12, 0,6, 1,6, 1,3, 0,3, 0,1},
      {25,0, 41,0, 41,4, 30,4, 30,9, 39,9, 39,14, 30,14, 30,19, 41,19, 41,23, 25,23},
      {50,0, 60,0, 63,3, 63,7, 59,7, 58,4, 52,4, 53,9, 57,9, 64,14, 64,19, 61,23, 51,24, 46,20, 46,16, 50,16, 53,20, 57,20, 59,18, 58,15, 50,13, 46,8, 48,1, 50,1},
      {68,0, 86,0, 87,1, 87,4, 80,4, 80,23, 74,23, 75,22, 75,5, 68,4}},
    holes={{7,4, 6,4, 6,11, 11,11, 13,9, 13,6, 11,4}},
  },

}

local function drawLegend(g,title,x,y,w,h,fg,leftAligned)
  local glyph=legends[title]
  if not glyph then return false end
  local scale=math.min(1,w/glyph.width,h/glyph.height)
  if not leftAligned then x=x+(w-glyph.width*scale)/2 end
  y=y+(h-glyph.height*scale)/2
  local function paint(contours,color)
    for _,vertices in ipairs(contours) do
      local points={}
      for i=1,#vertices,2 do
        points[i]=floor(x+vertices[i]*scale+.5)
        points[i+1]=floor(y+vertices[i+1]*scale+.5)
      end
      g:polygon(points,ink[color])
    end
  end
  paint(glyph.ink,fg)
  paint(glyph.holes,15-fg)
  return true
end

local function boardLabel(c,g,x,y,w,h,title,fg,suggested)
  local size=suggested or "large"
  if c.fonts[size]:measure(title)>w-8 then size="medium" end
  if c.fonts[size]:measure(title)>w-8 then size="small" end
  local font=c.fonts[size]
  local left=x+(w-font:measure(title))/2
  local top=y+(h-(tonumber(font.line_height) or 25))/2
  label(c,g,left,top,title,size,fg)
end
local function outline(g,x,y,w,h,fg)
  g:rect(floor(x),floor(y),floor(w),floor(h),{color=fg,line_width=2})
end
local function boardFooter(c,g,w,h,fg,bg,second,id,countable)
  local band=math.max(84,floor(h*.175))
  local top=h-band
  rect(g,0,top,w,band,fg)
  local margin=floor(w*.044)
  local bh=math.min(60,floor(band*.60))
  local y=top+floor((band-bh)/2)
  local bw=floor(w*(w>h and .27 or .38))
  local right=w-margin-bw
  local pause=stage=="running"
  local first=tr("ПАУЗА","PAUSE")
  if stage=="finished" then first=tr("Повторить","Repeat")
  elseif stage=="paused" then first=tr("Продолжить","Resume") end
  outline(g,right,y,bw,bh,bg)
  if pause then
    local icon=floor(bw*.13)
    local bar=math.max(4,floor(bh*.13))
    local iconY=y+floor(bh*.22)
    rect(g,right+icon,iconY,bar,floor(bh*.56),bg)
    rect(g,right+icon+bar+math.max(3,floor(bh*.065)),iconY,bar,floor(bh*.56),bg)
    local textX=right+icon+2*bar+8
    boardLabel(c,g,textX,y,bw-(textX-right)-9,bh,first,bg)
  else boardLabel(c,g,right,y,bw,bh,first,bg) end
  hit(right-8,top,w-right+8,band,"primary")
  local leftWidth=floor(w*(w>h and .30 or .42))
  if countable then
    local badge=floor(leftWidth*.38)
    outline(g,margin,y,leftWidth,bh,bg)
    rect(g,margin,y,badge,bh,bg)
    boardLabel(c,g,margin,y,badge,bh,"+1",fg)
    boardLabel(c,g,margin+badge,y,leftWidth-badge,bh,tr("КРУГ","ROUND"),bg)
    hit(0,top,margin+leftWidth+6,band,"lapKey")
    if plan.mode==1 and laps>0 then
      -- Keep undo within thumb reach, with a quieter outline-free label.
      local left=margin+leftWidth+6
      boardLabel(c,g,left,y,right-8-left,bh,"−1",bg,"medium")
      hit(left,top,right-8-left,band,"undo")
    end
  elseif second then
    outline(g,margin,y,leftWidth,bh,bg)
    boardLabel(c,g,margin,y,leftWidth,bh,second,bg)
    hit(0,top,margin+leftWidth+6,band,id)
  end
  return top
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

local function board(c,g,w,h,ms,prefix,seconds,rest,phase)
  local fg,bg=rest and 15 or 0,rest and 0 or 15
  if scoreRound then drawScore(c,g,w,h,seconds,phase,fg); return end
  local mode=plan.mode
  local wod=wodIndex and wods[wodIndex]
  local name=wod and wod.name or modeName(mode)
  local second,id
  if stage=="finished" then
    second,id=wod and tr("К тренировке","Workout") or tr("Настройки","Settings"),"secondary"
    if mode==5 or mode==6 then
      fitLabel(c,g,18,12,name,"large",fg,nil,w*.56-20)
      fitLabel(c,g,w-18,16,phaseName(phase),"medium",fg,"right",w*.44-22)
      rect(g,18,51,w-36,2,fg)
      drawRoundsResult(c,g,w,h,ms,fg)
      boardFooter(c,g,w,h,fg,bg,second,id,false)
      return
    end
  elseif stage=="paused" then
    second,id=ms<0 and tr("Отменить","Cancel") or tr("Завершить","Finish"),"secondary"
  elseif ms>=0 and mode==2 then second,id=tr("Финиш","Finish"),"secondary"
  elseif rest and mode==5 then
    local round=stationAt(ms)
    second,id=tr("Очки за раунд ","Score round ")..round,"score"..round
  end
  local countable=stage=="running" and phase=="WORK" and (mode==1 or mode==6)
  local footer=boardFooter(c,g,w,h,fg,bg,second,id,countable)
  local landscape=w>h
  local margin=floor(w*.044)
  local digitHeight=math.min(footer*.45,(w-2*margin)*170/731)
  local dialY=floor(footer*(landscape and .235 or .29))
  solidDigits(g,prefix.." "..mmss(seconds),margin,dialY,w-2*margin,digitHeight,fg)
  local lampY=floor(dialY+digitHeight+math.max(18,floor(h*.061))+.5)
  local lampH=math.max(38,floor(h*.08))
  local lampW=math.max(92,floor(w*.15))
  local lampGap=math.max(10,floor(w*.018))
  local lampX=landscape and floor(w*.36) or floor((w-2*lampW-lampGap)/2)
  for i,title in ipairs({"WORK","REST"}) do
    local x=lampX+(i-1)*(lampW+lampGap)
    local active=phase==title
    if active then rect(g,x,lampY,lampW,lampH,fg)
    else outline(g,x,lampY,lampW,lampH,fg) end
    drawLegend(g,title,x,lampY,lampW,lampH,active and bg or fg)
  end
  local nameY=landscape and lampY or lampY+lampH+20
  local nameWidth=landscape and lampX-margin-12 or w-2*margin
  local size="large"
  if c.fonts.large:measure(name)>nameWidth then size="medium" end
  if c.fonts[size]:measure(name)>nameWidth then size="small" end
  local titleY=nameY+(lampH-(tonumber(c.fonts[size].line_height) or 25))/2
  if not drawLegend(g,name,margin,nameY,nameWidth,lampH,fg,true) then
    label(c,g,margin,titleY,name,size,fg)
    label(c,g,margin+1,titleY,name,size,fg)
  end

  local status
  if stage=="paused" then status=tr("Пауза","Paused")
  elseif phase~="WORK" and phase~="REST" then status=phaseName(phase) end
  if status then fitLabel(c,g,margin,18,status,"large",fg,nil,w-2*margin) end
  local hint,detail
  if mode==1 and stage=="finished" then
    hint=tr("Кругов  ","Rounds  ")..laps
  elseif mode==2 and plan.cap>0 then
    hint=tr("Лимит  ","Time cap  ")..mmss(plan.cap*60)
  elseif mode==5 then
    local round,station=stationAt(math.max(0,ms))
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
    hint=station==0 and tr("Раунд ","Round ")..round.."/"..plan.stationRounds
                     or station.."/"..plan.stations.."   "..stationName(station)
    detail=tr("Далее  ","Next  ")..nextName
  elseif mode==6 then
    hint=tr("Раунд ","Round ")..prefix.."/"..plan.splitRounds
    if #splits>0 then detail=tr("Последний раунд  ","Last round  ")..mmss(floor(splits[#splits]/1000)) end
  elseif mode==3 or mode==4 then
    hint=tr("Раундов  ","Rounds  ")..(mode==3 and plan.emomRounds or plan.tabRounds)
  end
  local hintY=nameY+lampH+5
  if hint then fitLabel(c,g,margin,hintY,hint,"medium",fg,nil,w-2*margin) end
  if detail then fitLabel(c,g,margin,hintY+28,detail,"medium",fg,nil,w-2*margin) end
  if countable then hit(0,0,w,footer,"count") end
end

local function start(c,now)
  if cfg.homeWod~=(wodIndex or 0) then
    cfg.homeWod=wodIndex or 0; pcall(save,c)
  end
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
    if page=="number" then page,editField=valueParent,nil
    elseif page=="card" then page,wodIndex=cardParent,nil
    elseif page=="setup" then page="home"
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
    if page=="number" then
      local digit=id:match("^value(%d)$")
      if digit then
        if replaceDraft then draft="" end
        replaceDraft=false
        if #draft<#tostring(fields[editField][2]) then draft=draft..digit end
      elseif id=="eraseValue" then
        draft=draft:sub(1,-2); replaceDraft=false
      elseif id=="applyValue" or id=="primary" then
        local v,spec=tonumber(draft),fields[editField]
        if v and v>=spec[1] and v<=spec[2] and (v-spec[1])%spec[3]==0 then
          cfg[editField]=v; page,editField=valueParent,nil; pcall(save,c)
          if id=="primary" and valueParent=="home" then wodIndex=nil; start(c,now) end
        end
      end
    elseif id=="primary" and page=="home" then
      wodIndex=cfg.homeWod>0 and cfg.homeWod or nil
      cardParent="home"; start(c,now)
    elseif id=="primary" and (page=="card" or page=="setup") then start(c,now)
    elseif id=="wods" or id=="settings" then page,wodIndex=id,nil
    elseif id=="editHome" then
      wodIndex=cfg.homeWod>0 and cfg.homeWod or nil
      page,cardParent=wodIndex and "card" or "setup","home"
    elseif id:match("^mode[1-6]$") then
      cfg.mode,cfg.homeWod,wodIndex=tonumber(id:sub(5)),0,nil; pcall(save,c)
    elseif id:match("^preset[1-3]$") then
      local p=presets[cfg.mode]; cfg[p.key]=p.values[tonumber(id:sub(7))]; pcall(save,c)
    elseif id:match("^runWod[1-6]$") then
      wodIndex,cardParent=tonumber(id:sub(7)),"wods"; start(c,now)
    elseif id:match("^wod[1-6]$") then
      wodIndex,page,cardParent=tonumber(id:sub(4)),"card","wods"
    elseif id=="customPreset" or id:match("^field%a+$") then
      editField=id=="customPreset" and presets[cfg.mode].key or id:sub(6)
      draft=tostring(cfg[editField]); replaceDraft=true
      valueParent,page=page,"number"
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
    if stage=="finished" then start(c,now)
    elseif stage=="running" then bank,stage=ms,"paused"
    else anchor,stage=now,"running" end
  elseif id=="secondary" then
    if stage=="finished" or (stage=="paused" and ms<0) then returnToSetup()
    elseif stage=="paused" or (stage=="running" and plan.mode==2 and ms>=0) then
      bank,stage,result=ms,"finished",plan.mode==2 and "FINISH" or "STOPPED"
    elseif stage=="running" then markRound(ms) end
  elseif (id=="count" or id=="lapKey") and stage=="running" then markRound(ms)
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
  local prefix,sec,rest,phase=face(ms)
  g:clear(rest and 0 or 15)
  board(c,g,w,h,ms,prefix,sec,rest,phase)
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
