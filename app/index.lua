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


-- A 96 x 170 cell. Separate corner caps, stems and centre wedges reproduce
-- the gaps in the gym clock face even on a one-bit display.
local segmentMap = {
  ["0"]="abcdef", ["1"]="bc", ["2"]="abged", ["3"]="abgcd", ["4"]="fgbc",
  ["5"]="afgcd", ["6"]="afgecd", ["7"]="abc", ["8"]="abcdefg", ["9"]="abfgcd",
  U="fbcde", P="abfge", r="ge", E="afged", n="gec"
}
local cellWidth,cellHeight=96,170
local function digitAdvance(ch)
  if ch==" " then return 34 end
  if ch==":" then return 31 end
  return 114
end
local function solidDigits(g,value,x,y,w,h,color)
  local units=-18
  for ch in value:gmatch(".") do units=units+digitAdvance(ch) end
  local scale=math.min(w/units,h/cellHeight)
  x,y=x+(w-units*scale)/2,y+(h-cellHeight*scale)/2
  local function block(bx,by,bw,bh)
    local left,top=floor(x+bx*scale+.5),floor(y+by*scale+.5)
    local right,bottom=floor(x+(bx+bw)*scale+.5),floor(y+(by+bh)*scale+.5)
    if right>left and bottom>top then rect(g,left,top,right-left,bottom-top,color) end
  end
  -- Coordinates describe one corner of a cell. The other three are mirrors.
  local function part(points,right,lower)
    local path={}
    for i=1,#points,2 do
      local px,py=points[i],points[i+1]
      path[i]=floor(x+(right and cellWidth-px or px)*scale+.5)
      path[i+1]=floor(y+(lower and cellHeight-py or py)*scale+.5)
    end
    g:polygon(path,ink[color])
  end
  local corner={0,22, 0,15, 2,10, 5,6, 9,3, 15,0, 22,0, 22,22}
  local plainStem={0,26, 22,26, 22,78, 17,83, 4,83, 0,79}
  local jointStem={0,26, 22,26, 22,71, 6,83, 3,83, 0,79}
  local function side(stem,cap,middle,right,lower)
    if cap then part(corner,right,lower) end
    if stem then part(middle and jointStem or plainStem,right,lower) end
  end
  for ch in value:gmatch(".") do
    local strokes=segmentMap[ch]
    if strokes then
      local function lit(s) return strokes:find(s,1,true)~=nil end
      local a,b,c,d,e,f,m=lit("a"),lit("b"),lit("c"),lit("d"),lit("e"),lit("f"),lit("g")
      side(f,a or f,m,false,false); side(b,a or b,m,true,false)
      side(e,d or e,m,false,true); side(c,d or c,m,true,true)
      if a then block(25,0,46,22) end
      if d then block(25,148,46,22) end
      if m then
        block(25,74,46,21)
        local leftTip=f and e and 8 or 3
        local rightTip=b and c and 8 or 3
        part({22,74, 22,95, leftTip,84},false,false)
        part({22,74, 22,95, rightTip,84},true,false)
      end
    elseif ch==":" then
      block(-2,40,19,19); block(-2,109,19,19)
    end
    x=x+digitAdvance(ch)*scale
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
  ["+1"]={width=45,height=30,
    ink={{33,0, 39,0, 39,24, 45,24, 44,30, 27,30, 26,29, 26,24, 33,24, 33,8, 27,10, 25,6, 27,4, 29,4, 30,2, 32,2},
      {7,5, 13,5, 13,12, 14,13, 21,13, 21,18, 14,18, 13,19, 13,27, 7,26, 7,18, 0,18, 0,13, 7,13}},
    holes={},
  },
  ["КРУГ"]={width=84,height=28,
    ink={{0,0, 7,0, 7,10, 8,10, 13,0, 20,0, 13,13, 14,13, 21,28, 13,28, 9,17, 7,17, 7,28, 0,28},
      {24,0, 38,0, 41,2, 42,7, 43,7, 43,11, 42,11, 42,14, 40,17, 31,18, 31,28, 24,28},
      {44,0, 51,0, 53,7, 54,7, 54,10, 55,10, 58,0, 65,0, 63,7, 62,7, 62,10, 60,12, 60,15, 59,15, 57,24, 53,28, 47,28, 47,23, 51,22, 51,17, 50,17, 50,14, 48,12, 48,9, 46,7},
      {68,0, 84,0, 83,6, 75,6, 75,28, 68,28}},
    holes={{32,5, 31,5, 31,13, 34,13, 36,11, 36,7, 34,5}},
  },
  ["ПАУЗА"]={width=114,height=29,
    ink={{77,0, 82,0, 82,1, 86,2, 88,5, 88,12, 85,15, 88,16, 89,23, 88,23, 88,26, 84,29, 74,29, 70,25, 70,20, 76,20, 76,22, 78,24, 80,24, 82,22, 82,19, 80,17, 76,17, 76,12, 81,11, 81,6, 77,6, 76,10, 70,10, 71,3, 74,1, 77,1},
      {0,1, 19,1, 19,29, 13,29, 13,7, 7,7, 7,29, 0,29},
      {30,1, 38,1, 39,2, 39,6, 41,9, 44,25, 45,25, 45,29, 39,29, 38,24, 31,24, 30,29, 23,29},
      {46,1, 54,1, 55,8, 57,11, 60,1, 67,1, 65,9, 64,9, 62,17, 61,17, 61,20, 60,20, 60,23, 59,23, 58,27, 55,29, 49,29, 49,24, 52,24, 54,20, 52,18, 50,9, 49,9},
      {99,1, 107,1, 114,29, 107,29, 106,24, 99,24, 98,29, 91,29}},
    holes={{103,9, 102,9, 102,13, 101,13, 101,18, 105,18},
      {35,10, 33,11, 32,18, 36,18}},
  },
  ["ROUND"]={width=104,height=29,
    ink={{1,0, 12,1, 15,4, 15,12, 12,16, 15,19, 17,29, 12,28, 10,20, 8,18, 5,18, 5,29, 0,28, 0,1},
      {26,0, 34,1, 37,4, 38,9, 39,9, 38,23, 32,29, 24,28, 20,22, 19,13, 20,13, 20,7, 21,7, 22,3},
      {43,0, 48,1, 48,22, 53,23, 54,22, 54,1, 59,0, 59,23, 58,23, 58,26, 54,29, 46,28, 43,23},
      {64,0, 70,1, 75,18, 76,18, 76,1, 80,0, 81,1, 81,28, 80,29, 75,28, 73,20, 70,15, 70,12, 68,11, 69,15, 68,15, 68,27, 69,28, 64,29},
      {86,0, 98,1, 103,7, 104,18, 103,18, 102,24, 98,28, 86,29}},
    holes={{29,5, 26,6, 26,8, 25,8, 25,21, 28,24, 31,24, 34,19, 34,10, 31,5},
      {6,6, 5,6, 5,13, 9,13, 10,6},
      {92,6, 91,6, 91,23, 95,23, 98,20, 99,12, 95,6}},
  },
  ["PAUSE"]={width=109,height=29,
    ink={{1,0, 15,1, 19,5, 18,16, 13,19, 6,19, 6,29, 0,28, 0,1},
      {27,0, 34,1, 36,11, 37,11, 38,17, 39,17, 39,20, 40,20, 40,24, 42,27, 41,29, 36,29, 34,23, 26,23, 23,29, 18,29, 20,20, 21,20, 21,16, 22,16, 23,10, 24,10, 24,7, 25,7, 25,3},
      {45,0, 50,0, 50,21, 52,23, 57,23, 57,21, 58,21, 58,1, 63,0, 64,1, 64,22, 63,22, 63,25, 58,29, 50,29, 45,24, 45,21, 44,21, 44,1},
      {74,0, 86,1, 86,7, 82,6, 82,5, 75,6, 75,10, 85,13, 87,16, 87,25, 82,29, 74,29, 74,28, 69,27, 69,21, 72,23, 75,23, 75,24, 80,24, 82,22, 81,18, 71,15, 70,11, 69,11, 70,3},
      {93,0, 108,0, 109,1, 109,6, 99,6, 98,7, 99,11, 108,11, 108,16, 99,16, 98,22, 99,23, 109,23, 108,29, 93,29}},
    holes={{7,6, 6,6, 6,14, 11,14, 13,12, 13,7},
      {30,8, 29,8, 27,18, 33,18}},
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
  if drawLegend(g,title,x,y,w,h,fg) then return end
  local size=suggested or "large"
  if c.fonts[size]:measure(title)>w-8 then size="medium" end
  if c.fonts[size]:measure(title)>w-8 then size="small" end
  local font=c.fonts[size]
  local left=x+(w-font:measure(title))/2
  local top=y+(h-(tonumber(font.line_height) or 25))/2
  label(c,g,left,top,title,size,fg)
  label(c,g,left+1,top,title,size,fg)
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
    boardLabel(c,g,x,lampY,lampW,lampH,title,active and bg or fg)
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
