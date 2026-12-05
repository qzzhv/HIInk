-- HIInk for XTEINK X4 Pro / XTOS Licorice.
local clockFont=require("clock_font")
local panelFont=require("panel_font")
local icons=require("ui_icons")
local wods=require("workouts")
local presetStore=require("saved_presets")
local History=require("history")
local Stats=require("statistics")
local statistics,historyFilter,filteredTotal,loadingHistory
local Summary=require("workout_summary")
local Result=require("workout_result")
local Blocks=require("workout_blocks").new()
local compound
local Repeat=require("workout_repeat")
local repeatSource,comparisonRecord,repeatParent
local modeFields = {
  {"minutes"}, {"cap","timeRounds"}, {"emomRounds","every"}, {"tabWork","tabRest","tabRounds"},
  {"stationRounds","stations","stationSecs","stationRest"}, {"splitRounds","splitRest"}
}
local history,activeRecord,pastRecord,resultDraft
local historyPage,summaryPages=1,1
local historyError,lastAttempt
local savedSlots,editor,saveError
local wodsPerPage=6
local wodPages=math.ceil(#wods/wodsPerPage)
local wodPage=1
local fields = {
  blockSeconds={0,86400,1,0},
  homeWod={0,#wods,1,0}, orientation={1,2,1,1}, days={7,30,23,7}, filtered={0,1,1,0},
  mode={1,6,1,1}, language={1,2,1,2}, prep={0,300,5,10}, minutes={1,1440,1,12},
  cap={0,1440,1,0}, timeRounds={0,99,1,0}, every={1,3600,15,60}, emomRounds={1,99,1,10},
  tabRounds={1,99,1,8}, tabWork={1,3600,1,20}, tabRest={0,3600,1,10},
  stations={1,32,1,5}, stationSecs={1,3600,15,60}, stationRounds={1,99,1,3},
  stationRest={0,3600,15,60}, splitRounds={1,99,1,5}, splitRest={0,3600,15,180}
}
-- 0 selects Custom. Older settings have no slot identity.
for mode=1,6 do fields["preset"..mode]={0,presetStore.perMode,1} end
local cfg = {}
for k,s in pairs(fields) do cfg[k]=s[4] end
local page, stage, wodIndex = "home","setup",nil
local cardParent="wods"
local editField,draft,replaceDraft,valueParent
local plan, splits, scores = {},{},{}
local resultPage, scoreRound, scoreDraft = 1,nil,""
local anchor,bank,roundStart = 0,0,0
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
  for line in data:gmatch("[^\r\n]+") do
    local k,raw=line:match("^(%a+%d*)=(%d+)$")
    local spec,v=fields[k],tonumber(raw)
    if spec and v>=spec[1] and v<=spec[2] then cfg[k]=v end
  end
  return true
end
local function since(now,start) return (now-0.0-start)%2147483648.0 end
local function elapsed(now) return bank+(stage=="running" and since(now,anchor) or 0) end
local function duration()
  return Blocks.duration(plan)
end
local function stationAt(ms)
  local sec=math.max(0,floor(ms/1000))
  local work=plan.stations*plan.stationSecs
  local cycle=work+plan.stationRest
  local offset=sec%cycle
  return math.min(plan.stationRounds,floor(sec/cycle)+1), offset<work and floor(offset/plan.stationSecs)+1 or 0
end
local roundFields={[2]="timeRounds",[3]="emomRounds",[4]="tabRounds",[5]="stationRounds",[6]="splitRounds"}
local function measuredRounds(ms)
  if plan.mode==5 then return stationAt(ms) end
  if plan.mode==3 or plan.mode==4 then
    local period=plan.mode==3 and plan.every or plan.tabWork+plan.tabRest
    return math.min(plan[roundFields[plan.mode]],floor(ms/(period*1000)))
  end
  return plan[roundFields[plan.mode]] or 0
end
local function blockResult(ms,status)
  local recordedScores={}
  for i,v in pairs(scores) do recordedScores[tostring(i)]=v end
  return {mode=plan.mode,ms=floor(ms),status=compound.early and "EARLY" or status,splits=splits,scores=recordedScores,
          rounds=measuredRounds(ms),target=plan[roundFields[plan.mode]] or 0}
end
local function sync(now)
  local ms=elapsed(now)
  if stage=="running" then bank,anchor=ms,now end
  while true do
    local limit=duration()
    if stage=="running" and limit and ms>=limit*1000.0 then
      bank,stage,result=limit*1000.0,"finished",plan.mode==2 and "TIME CAP" or "FINISH"
      scoreRound=nil
    end
    if stage~="finished" then break end
    if not compound or result=="STOPPED" or compound.index==#compound.program then return bank end
    -- Keep time spent after the scheduled boundary, even across several missed blocks.
    compound.blocks[compound.index]=blockResult(bank,result)
    compound.before=compound.before+bank
    compound.index,compound.dirty=compound.index+1,true
    ms=math.max(0,ms-bank)
    plan=compound.program[compound.index]
    bank,anchor,roundStart,stage=ms,now,0,compound.pauseNext and "paused" or "running"
    compound.early,compound.pauseNext=nil,nil
    splits,scores,scoreRound,result={},{},nil,nil
  end
  if scoreRound and stage=="running" then
    local round,station=stationAt(ms)
    if station~=0 or round~=scoreRound then scoreRound=nil end
  end
  return ms
end
local function face(ms)
  if stage=="finished" then return "En",floor(ms/1000),false,result end
  if ms<0 then return "Pr",ceil(-ms/1000),false,"GET READY" end
  local sec=floor(ms/1000)
  if Blocks.isInterval(plan.mode) then
    local rest=plan.mode==Blocks.rest
    return string.format("%02d",compound.index),plan.blockSeconds and plan.blockSeconds-sec or sec,rest,rest and "REST" or "WORK"
  end
  if plan.mode==0 then return string.format("%02d",compound.index),duration()-sec,true,"REST" end
  if plan.mode==1 then return string.format("%02d",#splits),duration()-sec,false,"WORK" end
  if plan.mode==2 then
    return plan.timeRounds>0 and string.format("%02d",#splits+1) or "UP",sec,false,"WORK"
  end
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
  local work=plan.mode==4 and plan.tabWork or plan.every
  local period=work+(plan.mode==4 and plan.tabRest or 0)
  local offset=sec%period
  local round=string.format("%02d",floor(sec/period)+1)
  if offset>=work then return round,period-offset,true,"REST" end
  return round,work-offset,false,"WORK"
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
-- Running records are already readable as interrupted after a power loss.
-- Save every mark immediately and checkpoint unmarked work twice a minute.
local function checkpoint(c,ms,now,force)
  if stage=="setup" or ms<0 then return end
  local status=stage=="finished" and result or "INTERRUPTED"
  local totalMs=ms+(compound and compound.before or 0)
  force=force or compound and compound.dirty
  if not activeRecord then
    local date,localDay=History.localStart(c.clock,totalMs)
    activeRecord={date=date,localDay=localDay,mode=compound and 7 or plan.mode,wod=wodIndex or 0,
      target=compound and #compound.program or plan[roundFields[plan.mode]] or 0}
    activeRecord.program=compound and compound.program
    activeRecord.setup=compound and {prep=compound.prep} or Repeat.snapshot(plan,wods[wodIndex],modeFields)
    activeRecord.repeatOf=comparisonRecord and comparisonRecord.id
    activeRecord.scoreKind=compound and compound.scoreKind or plan.scoreKind
  elseif activeRecord.status==status and not force then
    if status~="INTERRUPTED" then return end
    if lastAttempt and since(now,lastAttempt)<30000 then return end
  end
  activeRecord.ms,activeRecord.status=math.floor(totalMs),status
  if compound then
    activeRecord.splits,activeRecord.scores={},{}
    activeRecord.blocks={table.unpack(compound.blocks)}
    activeRecord.blocks[compound.index]=blockResult(ms,status)
    activeRecord.rounds=#compound.blocks+((status=="FINISH" or status=="TIME CAP") and 1 or 0)
  else
    activeRecord.splits,activeRecord.scores=splits,scores
    activeRecord.rounds=measuredRounds(ms)
  end
  lastAttempt=now
  historyError=not history:save(activeRecord)
  if compound and not historyError then compound.dirty=false end
  if not historyError and Stats.finished(activeRecord) then statistics:update(cfg.days,cfg.language) end
end

local function update(c,force)
  cancelAlarm()
  local now=c.clock:millis()
  local ms=sync(now)
  checkpoint(c,ms,now,force)
  wakeLock(c,now)
  if stage=="running" then
    local _,_,rest=face(ms)
    -- Let pending panel maintenance run during rest or once the timer stops.
    if not rest and c.defer_full_refresh then c:defer_full_refresh(1000) end
    local displayMs=plan.mode==6 and ms-roundStart or ms
    alarm=c:after(math.max(20,1000-floor(displayMs%1000)),function() alarm=nil; update(c) end)
  end
  c:invalidate()
end
local ink={[0]={fill=true,color=0},[15]={fill=true,color=15}}
local function rect(g,x,y,w,h,color)
  g:rect(floor(x),floor(y),floor(w),floor(h),ink[color])
end
local function drawRuns(g,x,y,runs,color)
  local brush=ink[color]
  for i=1,#runs,4 do
    g:rect(x+runs[i],y+runs[i+1],runs[i+2],runs[i+3],brush)
  end
end
local function drawIcon(g,icon,cx,cy,color)
  drawRuns(g,floor(cx-icon.width/2),floor(cy-icon.height/2),icon.rects,color)
end
local fallbackHeight={small=21,medium=26,large=37}
local function lineHeight(c,size)
  return tonumber(c.fonts[size].line_height) or fallbackHeight[size]
end
local function label(c,g,x,y,s,size,color,align)
  local font=c.fonts[size]
  if align=="center" then x=x-font:measure(s)/2 elseif align=="right" then x=x-font:measure(s) end
  g:text(floor(x),floor(y),s,{font=font,color=color})
end
local function fittedSize(c,s,size,maxWidth)
  if size=="large" and c.fonts.large:measure(s)>maxWidth then size="medium" end
  if size=="medium" and c.fonts.medium:measure(s)>maxWidth then size="small" end
  return size
end
local function fitLabel(c,g,x,y,s,size,color,align,maxWidth)
  label(c,g,x,y,s,fittedSize(c,s,size,maxWidth),color,align)
end
local function centeredLabel(c,g,x,y,w,h,s,size,color)
  size=fittedSize(c,s,size,w-8)
  label(c,g,x+w/2,y+(h-lineHeight(c,size))/2,s,size,color,"center")
end
local function hit(x,y,w,h,id)
  buttons[#buttons+1]={x=x,y=y,w=w,h=h,id=id}
end
local buttonIcons={["−"]=icons.remove, ["+"]=icons.add, ["<"]=icons.chevron_left, [">"]=icons.chevron_right}
local function button(c,g,x,y,w,h,title,id,fg,selected,secondLine)
  g:rect(floor(x),floor(y),floor(w),floor(h),{color=fg,line_width=selected and 3 or 1})
  local icon=buttonIcons[title]
  if icon then
    drawIcon(g,icon,x+w/2,y+h/2,fg)
  elseif secondLine then
    centeredLabel(c,g,x,y,w,h/2,title,"small",fg)
    centeredLabel(c,g,x,y+h/2,w,h/2,secondLine,"small",fg)
  else
    centeredLabel(c,g,x,y,w,h,title,"medium",fg)
  end
  hit(x,y,w,h,id)
end


local modes = {
  {"AMRAP", "AMRAP"}, {"На время", "For Time"}, {"EMOM", "EMOM"},
  {"Табата", "Tabata"}, {"Станции", "Stations"}, {"Раунды на время", "Each round for time"}
}
local function modeName(n)
  if n==0 or n==Blocks.rest then return tr("Отдых","Rest") end
  if n==Blocks.work then return tr("Работа","Work") end
  if n==7 then return tr("Блоки","Blocks") end
  return tr(modes[n][1], modes[n][2])
end


local fieldLabels = {
  minutes={"Длительность","Duration"}, cap={"Лимит времени","Time cap"}, timeRounds={"Круги","Rounds"},
  emomRounds={"Раунды","Rounds"}, every={"Интервал","Interval"},
  tabWork={"Работа","Work"}, tabRest={"Отдых","Rest"}, tabRounds={"Раунды","Rounds"}, stations={"Станции","Stations"},
  stationRounds={"Раунды","Rounds"}, stationSecs={"На станцию","Per station"},
  stationRest={"Отдых между раундами","Rest between rounds"}, splitRounds={"Раунды","Rounds"},
  splitRest={"Отдых между раундами","Rest between rounds"}, prep={"До старта","Countdown"}
}
local function fieldValue(key)
  local n = (editor or cfg)[key]
  if key == "cap" and n == 0 then return tr("Без лимита","No cap") end
  if key == "timeRounds" and n == 0 then return tr("Без цели","No goal") end
  if key == "minutes" or key == "cap" then return n..tr(" мин"," min") end
  if key == "prep" or key == "tabWork" or key == "tabRest" then return n..tr(" с"," s") end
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

-- Each cell keeps its segment polygons until the size or pixel origin changes.
local digitCells={}
local function snap(v,extent,pixels,scale)
  if v>extent/2 then return pixels-floor((extent-v)*scale+.5) end
  return floor(v*scale+.5)
end
local checkerBrush={[0]={kind="dot",density=50,color=0},[15]={kind="dot",density=50,color=15}}
local segmentEdge={[0]={color=0,line_width=1},[15]={color=15,line_width=1}}
local function maskCounter(g,x,y,w,h,bg)
  if g.pattern then
    g:pattern(x,y,w,h,checkerBrush[bg])
    return
  end
  -- On hosts without patterns, clear alternate diagonals on the same screen grid.
  for d=(x+y)%2,w+h-2,2 do
    local left,right=math.max(0,d-h+1),math.min(w-1,d)
    g:line(x+left,y+d-left,x+right,y+d-right,segmentEdge[bg])
  end
end
local function drawDigits(g,value,x,y,w,h,color,prefixLength)
  local units=-clockFont.tracking
  for ch in value:gmatch(".") do units=units+clockFont.glyphs[ch].advance end
  local scale=math.min(w/units,h/clockFont.height)
  x=x+(w-units*scale)/2
  local originY=floor(y+(h-clockFont.height*scale)/2+.5)
  local contours=clockFont.gap*scale<2 and clockFont.smallContours or clockFont.contours
  local cellW,cellH=floor(clockFont.width*scale+.5),floor(clockFont.height*scale+.5)
  for i=1,#value do
    local glyph=clockFont.glyphs[value:sub(i,i)]
    local originX=floor(x+.5)
    local cell=digitCells[i]
    if not cell or cell.x~=originX or cell.y~=originY or cell.scale~=scale then
      cell={x=originX,y=originY,scale=scale}
      digitCells[i]=cell
    end
    for _,id in ipairs(glyph.paths) do
      local path=cell[id]
      if not path then
        local vertices=contours[id]
        path={}
        for j=1,#vertices,2 do
          path[j]=originX+snap(vertices[j],clockFont.width,cellW,scale)
          path[j+1]=originY+snap(vertices[j+1],clockFont.height,cellH,scale)
        end
        cell[id]=path
      end
      g:polygon(path,ink[color])
    end
    if prefixLength and i<=prefixLength then
      maskCounter(g,originX,originY,cellW+1,cellH+1,15-color)
      for _,id in ipairs(glyph.paths) do g:polygon(cell[id],segmentEdge[color]) end
    end
    x=x+glyph.advance*scale
  end
end

-- Each quick button starts with the factory parameters and its own primary value.
local presets={
  {key="minutes",values={10,15,20}},
  {key="cap",values={0,10,20}},
  {key="emomRounds",values={10,15,20},label={"Раунды × интервал","Rounds × interval"}},
  {key="tabRounds",values={4,8,12},label={"Раунды × работа/отдых, с","Rounds × work/rest (s)"}},
  {key="stationRounds",values={3,4,5},label={"Раунды × станции · работа/отдых, с","Rounds × stations · work/rest (s)"}},
  {key="splitRounds",values={3,5,7},label={"Раунды · отдых","Rounds · rest"}}
}
local function preview(mode,v)
  if mode==1 then
    return v.minutes*60,cfg.prep>0 and tr("До старта","Countdown") or tr("Обратный отсчёт","Count down"),
      cfg.prep>0 and (cfg.prep..tr(" с"," s")) or ""
  elseif mode==2 then
    if v.timeRounds>0 then
      return v.cap*60,v.cap>0 and tr("Лимит времени","Time cap") or tr("Без лимита","No cap"),
        tr("Кругов  ","Rounds  ")..v.timeRounds
    end
    if v.cap>0 then return v.cap*60,tr("Лимит времени","Time cap"),tr("Прямой отсчёт","Count up") end
    return 0,tr("Прямой отсчёт","Count up"),tr("Без лимита","No cap")
  elseif mode==3 then
    return v.every,tr("Интервал","Interval"),tr("Раундов  ","Rounds  ")..v.emomRounds
  elseif mode==4 then
    return v.tabWork,tr("Работа / отдых","Work / rest"),
      v.tabRounds.." × "..v.tabWork.." / "..v.tabRest..tr(" с"," s")
  elseif mode==5 then
    return v.stationSecs,tr("На станцию","Per station"),v.stationRounds.." × "..v.stations..tr(" станц."," stations")
  end
  return v.splitRest,tr("Отдых","Rest"),tr("Раундов  ","Rounds  ")..v.splitRounds
end
local function startButton(c,g,x,y,w,h,id)
  rect(g,x,y,w,h,15)
  local name=tr("Старт","Start")
  local font=c.fonts.large
  local icon=icons.play_arrow
  local gap=12
  local left=x+(w-font:measure(name)-icon.width-gap)/2
  drawIcon(g,icon,left+icon.width/2,y+h/2,0)
  label(c,g,left+icon.width+gap,y+(h-lineHeight(c,"large"))/2,name,"large",0)
  hit(x,y,w,h,id)
end
local function presetValue(mode,slot,key)
  local saved=savedSlots[presetStore.index(mode,slot)]
  if saved then return saved[key] end
  local factory=presets[mode]
  return key==factory.key and factory.values[slot] or fields[key][4]
end
local function presetLabel(c,mode,slot,width)
  local function value(key) return presetValue(mode,slot,key) end
  local amount=value(presets[mode].key)
  if mode<=2 then
    local rounds=mode==2 and value("timeRounds") or 0
    local detail=rounds>0 and rounds..tr(" кр."," rds") or nil
    if amount==0 then
      local unlimited=tr("Без лимита","No cap")
      return c.fonts.small:measure(unlimited)<=width-8 and unlimited or tr("Без лим.","No cap"),detail
    end
    return amount..tr(" мин"," min"),detail
  end
  if mode==5 then
    return amount.."×"..value("stations"),value("stationSecs").."/"..value("stationRest")
  end
  local separator,timing="×",nil
  if mode==4 then
    timing=value("tabWork").."/"..value("tabRest")
  else
    local seconds=value(mode==3 and "every" or "splitRest")
    timing=string.format("%d:%02d",floor(seconds/60),seconds%60)
    if mode==6 then separator="·" end
  end
  local title=amount..separator..timing
  if c.fonts.small:measure(title)>width-8 then return tostring(amount),timing end
  return title
end
local function matchesPreset(mode,slot,values)
  for _,key in ipairs(modeFields[mode]) do
    if values[key]~=presetValue(mode,slot,key) then return false end
  end
  return true
end
local function selectPreset(mode,slot)
  cfg["preset"..mode]=slot
  for _,key in ipairs(modeFields[mode]) do cfg[key]=presetValue(mode,slot,key) end
end
local function openEditor()
  page,editor,saveError="setup",{},nil
  for _,key in ipairs(modeFields[cfg.mode]) do editor[key]=cfg[key] end
end

local function drawHome(c,g,w,h)
  local landscape=w>h
  local m,gap=24,10
  local settingsW=landscape and 142 or 124
  local historyW=landscape and 134 or 100
  local navX=w-m-settingsW-78-gap
  local historyX=navX-historyW-gap
  fitLabel(c,g,m,20,"HIInk","large",15,nil,historyX-m-gap)
  button(c,g,historyX,13,historyW,48,tr("История","History"),"history",15)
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
  drawDigits(g,mmss(sec),m+12,digitY,digitW,60,0)
  local metaX=m+digitW+26
  local metaW=panel-digitW-36
  fitLabel(c,g,metaX,digitY+3,caption,"medium",0,nil,metaW)
  if detail~="" then fitLabel(c,g,metaX,digitY+33,detail,"small",0,nil,metaW) end
  if not wod then
    local p=presets[mode]
    local names=p.label or fieldLabels[p.key]
    local chipY=landscape and 306 or 267
    label(c,g,m,chipY-31,tr(names[1],names[2]),"small",15)
    local cw=floor((panel-3*gap)/4)
    local selected=cfg["preset"..mode]
    for i=1,presetStore.perMode do
      local title,detailLine=presetLabel(c,mode,i,cw)
      button(c,g,m+(i-1)*(cw+gap),chipY,cw,48,title,"preset"..i,15,selected==i,detailLine)
    end
    button(c,g,m+3*(cw+gap),chipY,cw,48,tr("Своё","Custom"),"customPreset",15,selected==0)
  else
    for i=1,math.min(2,#wod.lines) do
      local line=wod.lines[i]
      fitLabel(c,g,m,bottom-143+(i-1)*30,tr(line[1],line[2]),"small",15,nil,panel)
    end
  end
  local actionY=bottom-64
  local editW=floor(panel*.41)
  button(c,g,m,actionY,editW,64,wod and tr("Карточка","Workout") or tr("Изменить","Adjust"),"editHome",15)
  startButton(c,g,m+editW+gap,actionY,panel-editW-gap,64,"primary")

  local listX=landscape and m+panel+42 or m
  local listW=w-listX-m
  local listY=landscape and 97 or bottom+28
  if landscape then rect(g,listX-21,97,1,bottom-97,15) end
  label(c,g,listX,listY+9,tr("Таймеры","Timers"),"medium",15)
  button(c,g,listX+listW-110,listY-2,110,44,tr("Блоки","Blocks"),"blocks",15)
  local first=listY+50
  local rh=math.min(67,floor((h-m-first-5*7)/6))
  for i=1,#modes do
    local selected=not wod and i==mode
    local by=first+(i-1)*(rh+7)
    if selected then
      g:rect(listX,by,listW,rh,{color=15,line_width=2})
      rect(g,listX,by,6,rh,15)
    else rect(g,listX,by+rh-1,listW,1,15) end
    fitLabel(c,g,listX+14,by+(rh-lineHeight(c,"medium"))/2,modeName(i),
             "medium",15,nil,listW-28)
    hit(listX,by,listW,rh,"mode"..i)
  end
end
local function numberValue()
  local spec=fields[editField]
  local value=tonumber(draft)
  if value and value>=spec[1] and value<=spec[2] then return value end
end
local function drawKeypad(c,g,w,h,bottom)
  local spec=fields[editField]
  local interval=editField=="blockSeconds"
  local unit=""
  if editField=="cap" or editField=="minutes" then unit=tr(" мин"," min")
  elseif editField=="prep" or editField=="every" or editField=="stationSecs" or
    editField=="stationRest" or editField=="splitRest" or editField=="tabWork" or editField=="tabRest" or editField=="blockSeconds" then unit=tr(" с"," s") end
  local m,gap=18,8
  local y=86
  local kw=w>h and floor(w*.45) or w-2*m
  local x=w-m-kw
  local keypadY=w>h and y or 211
  local bh=math.min(66,floor((bottom-gap-keypadY-3*gap)/4))
  local cw=floor((kw-2*gap)/3)
  local manual=tr("Вручную","Manual")
  local display=(draft=="" and "—" or draft)..unit
  if interval then
    label(c,g,m,y,tr("Длительность","Duration"),"medium",15)
    y=y+32
  end
  label(c,g,m,y+4,interval and draft=="0" and manual or display,"large",15)
  local hint=(interval and 1 or spec[1]).."–"..spec[2]..unit
  if spec[3]>1 then hint=hint..tr(" · кнопки ±"," · buttons ±")..spec[3] end
  fitLabel(c,g,m,y+61,hint,"medium",15,nil,w>h and x-2*m or kw)
  for i,title in ipairs({"1","2","3","4","5","6","7","8","9",tr("Стереть","Erase"),"0"}) do
    local col,row=(i-1)%3,floor((i-1)/3)
    local caption=title
    if interval and title=="0" and (replaceDraft or draft=="" or draft=="0") then caption=manual end
    button(c,g,x+col*(cw+gap),keypadY+row*(bh+gap),cw,bh,caption,i==10 and "eraseValue" or "value"..title,15)
  end
  return numberValue()
end
local function drawNumber(c,g,w,h)
  local m,gap=18,8
  local valid=drawKeypad(c,g,w,h,h-74)
  if valid and valueParent=="home" then
    local half=floor((w-2*m-gap)/2)
    button(c,g,m,h-74,half,56,tr("Готово","Done"),"applyValue",15)
    startButton(c,g,m+half+gap,h-74,w-2*m-gap-half,56,"primary")
  elseif valid then
    button(c,g,m,h-74,w-2*m,56,tr("Готово","Done"),"applyValue",15,true)
  else
    fitLabel(c,g,m,h-62,tr("Введите значение из диапазона","Enter a value in range"),"medium",15,nil,w-2*m)
  end
end

local blockUi={tr=tr,fields=fields,modeFields=modeFields,modeName=modeName,mmss=mmss,rect=rect,
  hit=hit,button=button,fitLabel=fitLabel,start=startButton,field=menuField,keypad=drawKeypad,preset=presetValue,presetLabel=presetLabel}
local function openBlockProgram(program)
  Blocks:open(program,repeatSource~=nil)
  page,editor,wodIndex="blocks",nil,nil
end
local function drawMenu(c,g,w,h)
  local m, gap, top = 18, 12, 88
  if page=="home" then drawHome(c,g,w,h); return end
  if page=="blocks" then Blocks:draw(blockUi,c,g,w,h); return end
  local wodTitle,settingsTitle="WOD",tr("Настройки","Settings")
  local title = "HIInk"
  if page=="number" then title=tr(fieldLabels[editField][1],fieldLabels[editField][2])
  elseif page == "wods" then title = wodTitle
  elseif page == "settings" then title = settingsTitle
  elseif page == "setup" then title = modeName(cfg.mode)
  elseif page == "repeatSetup" then title = wodIndex and wods[wodIndex].name or modeName(repeatSource.mode)
  elseif page == "card" then title = wods[wodIndex].name end
  fitLabel(c,g,m,19,title,"large",15,nil,w-2*m-132)
  rect(g,m,70,w-2*m,2,15)

  if page=="number" then
    drawNumber(c,g,w,h)
  elseif page=="wods" then
    local navY=h-m-48
    local rowGap=6
    local row=math.min(80,floor((navY-8-top-(wodsPerPage-1)*rowGap)/wodsPerPage))
    local launchW=math.min(160,floor(w*.25))
    local first=(wodPage-1)*wodsPerPage+1
    for i=first,math.min(first+wodsPerPage-1,#wods) do
      local y=top+(i-first)*(row+rowGap)
      button(c,g,m,y,w-2*m-launchW-8,row,wods[i].name,"wod"..i,15)
      button(c,g,w-m-launchW,y,launchW,row,tr("Старт","Start"),"runWod"..i,15)
    end
    if wodPage>1 then button(c,g,m,navY,96,48,"<","prev",15) end
    label(c,g,w/2,navY+(48-lineHeight(c,"medium"))/2,wodPage.." / "..wodPages,"medium",15,"center")
    if wodPage<wodPages then button(c,g,w-m-96,navY,96,48,">","next",15) end
  elseif page == "settings" then
    label(c,g,m,top,"Русский / English","medium",15)
    local bw = floor((w-2*m-gap)/2)
    button(c,g,m,top+42,bw,60,"Русский","ru",15,cfg.language==1)
    button(c,g,m+bw+gap,top+42,bw,60,"English","en",15,cfg.language==2)
    menuField(c,g,w,top+130,"prep")
    label(c,g,m,top+212,tr("Ориентация экрана","Screen orientation"),"medium",15)
    button(c,g,m,top+250,bw,60,tr("Альбомная","Landscape"),"landscape",15,cfg.orientation==1)
    button(c,g,m+bw+gap,top+250,bw,60,tr("Портретная","Portrait"),"portrait",15,cfg.orientation==2)
    if c.lockscreen then
      local assigned=c.lockscreen:is_default()
      local caption=assigned and tr("Вернуть прежнюю заставку","Restore previous lock screen")
        or tr("Статистика на экране блокировки","Use HIInk lock screen")
      button(c,g,m,top+326,w-2*m,52,caption,"lockscreen",15,assigned)
    end
  elseif page == "setup" then
    local slot=cfg["preset"..cfg.mode]
    local hint=slot==0 and tr("Свои параметры","Custom settings") or tr("Пресет ","Preset ")..slot
    fitLabel(c,g,m,top,saveError or hint,"medium",15,nil,w-2*m)
    local keys = modeFields[cfg.mode]
    local y0, footer = top+48, h-74
    local step = math.min(80,floor((footer-y0-6)/#keys))
    for i,key in ipairs(keys) do menuField(c,g,w,y0+(i-1)*step,key) end
    local half=floor((w-2*m-gap)/2)
    button(c,g,m,footer,half,56,slot==0 and tr("Готово","Done") or tr("Сохранить","Save"),"savePreset",15)
    startButton(c,g,m+half+gap,footer,w-2*m-gap-half,56,"primary")
  elseif page == "repeatSetup" then
    local keys=modeFields[repeatSource.mode]
    local about=repeatSource.date~="" and repeatSource.date or tr("Без даты","Undated")
    if wodIndex then about=about.." · "..modeName(repeatSource.mode) end
    local format=Result.formatName(repeatSource,wods[wodIndex],tr)
    if format then about=about.." · "..format end
    if not repeatSource.setup then about=tr("Проверьте параметры старой записи","Review settings for this older entry") end
    fitLabel(c,g,m,top,about,"medium",15,nil,w-2*m)
    local first,footer=top+44,h-74
    local step=math.min(74,floor((footer-first-4)/(#keys+1)))
    for i=1,#keys+1 do
      local key=keys[i] or "prep"
      menuField(c,g,w,first+(i-1)*step,key)
    end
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

-- Both windows use the same face, whole-pixel advances and baseline.
local function drawLegend(g,face,title,x,y,w,h,fg)
  local width=face.widths[title]
  local pen=floor(x+(w-width)/2)
  local top=floor(y+(h-face.height)/2)
  for ch in title:gmatch(".") do
    local glyph=face.glyphs[ch]
    drawRuns(g,pen,top,glyph.rects,fg)
    pen=pen+glyph.advance
  end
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
  local undoable=plan.mode==1 or plan.mode==2 and plan.timeRounds>0
  local bw=floor(w*(w>h and .27 or undoable and .30 or .38))
  local right=w-margin-bw
  local pause=stage=="running"
  local first=tr("ПАУЗА","PAUSE")
  if stage=="paused" then first=tr("Продолжить","Resume") end
  outline(g,right,y,bw,bh,bg)
  if pause then
    local icon=icons.pause
    local iconX=right+floor(bw*.13)
    drawIcon(g,icon,iconX+icon.width/2,y+bh/2,bg)
    local textX=iconX+icon.width+8
    centeredLabel(c,g,textX,y,bw-(textX-right)-9,bh,first,"large",bg)
  else centeredLabel(c,g,right,y,bw,bh,first,stage=="paused" and "medium" or "large",bg) end
  hit(right-8,top,w-right+8,band,"primary")
  local leftWidth=floor(w*(w>h and .30 or undoable and .30 or .42))
  if countable then
    local badge=floor(leftWidth*.38)
    outline(g,margin,y,leftWidth,bh,bg)
    rect(g,margin,y,badge,bh,bg)
    centeredLabel(c,g,margin,y,badge,bh,"+1","large",fg)
    centeredLabel(c,g,margin+badge,y,leftWidth-badge,bh,tr("КРУГ","ROUND"),"large",bg)
    hit(0,top,margin+leftWidth+6,band,"lapKey")
  elseif second then
    outline(g,margin,y,leftWidth,bh,bg)
    centeredLabel(c,g,margin,y,leftWidth,bh,second,"large",bg)
    hit(0,top,margin+leftWidth+6,band,id)
  end
  if #splits>0 and undoable and (stage=="running" or stage=="paused") then
    local left=margin+leftWidth+10
    local width=right-10-left
    outline(g,left,y,width,bh,bg)
    local title=tr("Отменить круг","Undo lap")
    if c.fonts.small:measure(title)>width-8 then
      centeredLabel(c,g,left,y,width,bh/2,tr("Отменить","Undo"),"small",bg)
      centeredLabel(c,g,left,y+bh/2,width,bh/2,tr("круг","lap"),"small",bg)
    else centeredLabel(c,g,left,y,width,bh,title,"medium",bg) end
    hit(left,top,width,band,"undo")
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
    drawDigits(g,scoreDraft,20,113,leftWidth-4,landscape and 150 or 112,fg)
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

local function progressCells(g,w,margin,total,current,fg)
  local slots=math.min(total,floor(w*.44/6))
  if slots<total then
    current=current>0 and math.max(1,floor(slots*current/total)) or 0
    total=slots
  end
  local gap=total>15 and 2 or 4
  local cell=math.min(23,floor((w*.44-(total-1)*gap)/total))
  local left=w-margin-(total*cell+(total-1)*gap)
  for i=1,total do
    local x=left+(i-1)*(cell+gap)
    if i<=current then rect(g,x,30,cell,12,fg)
    else outline(g,x,30,cell,12,fg) end
  end
end

local resultUi={tr=tr,button=button,fitLabel=fitLabel,lineHeight=lineHeight,mmss=mmss}
local entries,historyPages,repeatable={},1,{}
local function recordName(record)
  local wod=wods[record.wod]
  return wod and wod.name or modeName(record.mode)
end

local function restoreSettings(record)
  if record.mode==7 then
    local prep=type(record.setup)=="table" and record.setup.prep
    if type(prep)=="number" and prep%1==0 and prep>=fields.prep[1] and prep<=fields.prep[2]
      and Blocks.valid(record.program,modeFields,fields) then return record.program end
    return
  end
  if not record.setup and modeFields[record.mode] then
    -- Older entries have no parameter snapshot. Offer an editable starting point.
    local wod=wods[record.wod]
    if record.wod and record.wod~=0 and (not wod or wod.mode~=record.mode) then return end
    local values={prep=cfg.prep}
    for _,key in ipairs(modeFields[record.mode]) do values[key]=(wod and wod.overrides[key]) or cfg[key] end
    local key=roundFields[record.mode]
    if key and record.target and record.target>=fields[key][1] and record.target<=fields[key][2] then
      values[key]=record.target
    end
    return values,wod and record.wod
  end
  return Repeat.restore(record,wods,modeFields,fields)
end

local function loadHistory(pageNumber)
  statistics.listToken=nil
  repeatable={}
  loadingHistory=false
  if historyFilter then
    loadingHistory,historyError=true,false
    entries={}
    local period=historyFilter
    statistics:page(period,pageNumber,function(rows,current,pages,total)
      if page~="history" or historyFilter~=period then return end
      historyError,loadingHistory=not rows,false
      if rows then
        entries,historyPage,historyPages,filteredTotal=rows,current,pages,total
        for _,record in ipairs(rows) do repeatable[record.id]=restoreSettings(record)~=nil end
      end
      statistics.ctx:invalidate()
    end)
    return
  end
  local count=history:count()
  entries={}
  historyError=count==nil
  if not count then return end
  historyPages=math.max(1,ceil(count/4))
  historyPage=math.max(1,math.min(pageNumber,historyPages))
  local first=count-(historyPage-1)*4
  for i=first,math.max(1,first-3),-1 do
    local record=history:get(i)
    if not record then historyError=true; return end
    entries[#entries+1]=record
    repeatable[record.id]=restoreSettings(record)~=nil
  end
end

local function pagination(c,g,w,y,current,total)
  if total<=1 then return end
  if current>1 then button(c,g,18,y,86,46,"<","prev",15) end
  centeredLabel(c,g,110,y,w-220,46,current.." / "..total,"medium",15)
  if current<total then button(c,g,w-104,y,86,46,">","next",15) end
end

local function refreshPeriod(c)
  statistics.listToken=nil
  loadingHistory=true
  statistics:update(cfg.days,cfg.language,function(ok)
    if page=="history" and historyFilter then
      if ok then loadHistory(1)
      else loadingHistory,historyError=false,true; c:invalidate() end
    end
  end)
end

local function reviewRepeat(record,parent)
  local values,selectedWod=restoreSettings(record)
  if not values then return end
  repeatParent,repeatSource,pastRecord=parent,record,nil
  if record.mode==7 then openBlockProgram(values)
  else editor,wodIndex,page=values,selectedWod,"repeatSetup" end
end

local function drawHistory(c,g,w,h)
  local title=tr("История","History")
  if historyFilter and not loadingHistory and not historyError then title=title.." · "..(filteredTotal or 0) end
  fitLabel(c,g,18,16,title,"large",15,nil,w-170)
  button(c,g,w-134,11,116,48,tr("Назад","Back"),"back",15)
  rect(g,18,70,w-36,2,15)
  local third=floor((w-52)/3)
  for i,days in ipairs({7,30}) do
    button(c,g,18+(i-1)*(third+8),80,third,46,Stats.periodLabel(days,cfg.language==2),"days"..days,15,historyFilter==days)
  end
  button(c,g,18+2*(third+8),80,third,46,tr("Все","All"),"allHistory",15,not historyFilter)
  if loadingHistory then
    centeredLabel(c,g,18,140,w-36,80,tr("Загрузка…","Loading…"),"medium",15)
    return
  end
  if historyError then
    button(c,g,18,140,w-36,56,tr("Ошибка чтения · Повторить","Read failed · Retry"),"reloadHistory",15)
    return
  end
  if #entries==0 then
    local empty=historyFilter and tr("Нет завершённых тренировок","No completed workouts") or tr("История пока пуста","No workouts yet")
    centeredLabel(c,g,18,140,w-36,80,empty,"medium",15)
    return
  end
  local row=math.min(108,floor((h-202)/4))
  for i,record in ipairs(entries) do
    local y=134+(i-1)*row
    local quick=repeatable[record.id]
    local space=quick and 132 or 0
    local width=w-48-space
    local date=record.date~="" and record.date or tr("Без даты","Date unavailable")
    fitLabel(c,g,24,y+4,recordName(record),"medium",15,nil,w>h and width*.53 or width)
    if w>h then fitLabel(c,g,24+width,y+6,date,"small",15,"right",width*.45)
    else fitLabel(c,g,24,y+66,date,"small",15,nil,width) end
    fitLabel(c,g,24,y+35,Summary.brief(record,tr,mmss),"medium",15,nil,width)
    if quick then button(c,g,w-144,y+floor((row-44)/2),120,44,tr("Повторить","Repeat"),"repeatEntry"..record.id,15) end
    rect(g,18,y+row-3,w-36,1,15)
    hit(18,y,w-36-space,row,"entry"..record.id)
  end
  pagination(c,g,w,h-59,historyPage,historyPages)
end

local function drawSummary(c,g,w,h,record)
  local fromHistory=page=="past" and stage=="setup"
  local m=18
  fitLabel(c,g,m,12,recordName(record),"large",15,nil,w*.52-m)
  if record.status=="FINISH" and record.target>0 then
    progressCells(g,w,m,record.target,record.target,15)
  else
    fitLabel(c,g,w-m,17,record.date,"small",15,"right",w*.45-m)
  end
  rect(g,m,56,w-2*m,2,15)
  local portrait=h>w
  fitLabel(c,g,m,74,Summary.status(record,tr),"large",15,nil,portrait and w-2*m or w*.50-m)
  local dialX,dialY,dialW,dialH=w*.51,66,w*.49-m,56
  if portrait then
    dialX=floor(w*.044)
    dialY,dialW,dialH=118,w-2*dialX,ceil(h*.14)
  end
  drawDigits(g,"En "..mmss(record.ms/1000),dialX,dialY,dialW,dialH,15,2)
  local saved=Result.format(record,tr)
  local y=dialY+dialH+(portrait and 14 or 6)
  if saved~="" then
    fitLabel(c,g,m,y,saved,"medium",15,nil,w-2*m)
    y=y+34
  end
  local details=record.mode==7 and Blocks.details or Summary.details
  local headline,lines=details(record,tr,mmss,modeName)
  if record.repeatOf then
    table.insert(lines,1,headline)
    headline=tr("Сравнение попыток","Attempt comparison")
    local compared=comparisonRecord and Repeat.comparison(comparisonRecord,record,tr,mmss,c.fonts.small,w-2*m-12)
      or {tr("Исходная запись недоступна","Previous attempt unavailable")}
    for i=#compared,1,-1 do table.insert(lines,1,compared[i]) end
  end
  fitLabel(c,g,m,y,headline,"medium",15,nil,w-2*m)
  y=y+36
  local perPage=portrait and 8 or 3
  summaryPages=math.max(1,ceil(#lines/perPage))
  resultPage=math.min(resultPage,summaryPages)
  local rowHeight=math.min(58,floor((h-144-y)/perPage))
  for i=(resultPage-1)*perPage+1,math.min(resultPage*perPage,#lines) do
    fitLabel(c,g,m+6,y+(i-1)%perPage*rowHeight,lines[i],"small",15,nil,w-2*m-12)
  end
  pagination(c,g,w,h-127,resultPage,summaryPages)
  local gap,width=8,w-2*m
  local canRepeat=fromHistory and repeatable[record.id]
  local side=fromHistory and not canRepeat and floor(width*.30) or floor(width*.225)
  local right=(not fromHistory or canRepeat) and side+gap or 0
  local title=record.result and tr("Изменить результат","Edit result") or tr("Записать результат","Record result")
  local left=fromHistory and tr("Назад","Back") or (record.wod>0 and "WOD" or tr("Настройки","Settings"))
  button(c,g,m,h-70,side,54,left,fromHistory and "back" or "secondary",15)
  button(c,g,m+side+gap,h-70,width-side-gap-right,54,title,"editResult",15)
  if right>0 then
    button(c,g,w-m-side,h-70,side,54,tr("Повторить","Repeat"),fromHistory and "repeatHistory" or "primary",15)
  end
end

local function storageWarning(c,g,w,h)
  if historyError then
    local y=h-128
    rect(g,18,y,w-36,48,0)
    button(c,g,18,y,w-36,48,tr("Запись не сохранена · Повторить","Save failed · Retry"),"retrySave",15)
    -- This button overlays the pager, so give it hit priority as well.
    table.insert(buttons,1,table.remove(buttons))
  end
end

local function lastLapPace()
  local count=#splits
  if count==0 then return end
  local seconds=floor(splits[count]/1000)
  local text=tr("Круг ","Lap ")..count.." · "..mmss(seconds)
  if count==1 then return text end
  local delta=seconds-floor(splits[count-1]/1000)
  if delta==0 then return text..tr(" · тот же темп"," · same pace") end
  return text.." · "..tr("на ","")..math.abs(delta)..
    (delta<0 and tr(" с быстрее"," s faster") or tr(" с медленнее"," s slower"))
end

local function board(c,g,w,h,ms,prefix,seconds,rest,phase)
  local bg=(rest or stage=="paused") and 15 or 0
  local fg=15-bg
  g:clear(bg)
  if scoreRound then drawScore(c,g,w,h,seconds,phase,fg); return end
  local mode=plan.mode
  local wod=wodIndex and wods[wodIndex]
  local name=wod and wod.name or modeName(mode)
  if compound then
    local blockName=mode==6 and tr("Раунды","Timed rounds") or name
    name=compound.index.."/"..#compound.program.." · "..blockName
  end
  local second,id
  if stage=="paused" then
    second,id=ms<0 and tr("Отменить","Cancel") or tr("Стоп","Stop"),"secondary"
  elseif not compound and ms>=0 and mode==2 and plan.timeRounds==0 then second,id=tr("Финиш","Finish"),"secondary"
  elseif rest and mode==5 then
    local round=stationAt(ms)
    second,id=tr("Очки за раунд ","Score round ")..round,"score"..round
  end
  local countable=stage=="running" and phase=="WORK" and (mode==1 or mode==2 and plan.timeRounds>0 or mode==6)
  local footer=boardFooter(c,g,w,h,fg,bg,second,id,countable)
  local landscape=w>h
  local margin=floor(w*.044)
  local total=plan[roundFields[mode]]
  if total and total>0 then
    local current=tonumber(prefix) or 0
    if mode==6 and phase=="REST" then current=#splits end
    progressCells(g,w,margin,total,current,fg)
  end
  local digitHeight=math.min(footer*.45,(w-2*margin)*170/731)
  local dialY=floor(footer*(landscape and .235 or .29))
  drawDigits(g,prefix.." "..mmss(seconds),margin,dialY,w-2*margin,digitHeight,fg,#prefix)
  local lampY=floor(dialY+digitHeight+math.max(18,floor(h*.061))+.5)
  local lampH=math.max(38,floor(h*.08))
  local lampW=math.max(92,floor(w*.15))
  local lampGap=math.max(10,floor(w*.018))
  local lampX=landscape and floor(w*.36) or floor((w-2*lampW-lampGap)/2)
  local face=panelFont[1]
  if math.max(face.widths.WORK,face.widths.REST)>lampW-12 or face.height>lampH-6 then face=panelFont[2] end
  for i,title in ipairs({"WORK","REST"}) do
    local x=lampX+(i-1)*(lampW+lampGap)
    local active=phase==title
    if active then rect(g,x,lampY,lampW,lampH,fg)
    else outline(g,x,lampY,lampW,lampH,fg) end
    drawLegend(g,face,title,x,lampY,lampW,lampH,active and bg or fg)
  end
  local nameY=landscape and lampY or lampY+lampH+20
  local nameWidth=landscape and lampX-margin-12 or w-2*margin
  local size=fittedSize(c,name,"large",nameWidth)
  label(c,g,margin,nameY+(lampH-lineHeight(c,size))/2,name,size,fg)

  local status
  if stage=="paused" then status=tr("Пауза","Paused")
  elseif phase~="WORK" and phase~="REST" then status=phaseName(phase) end
  local canAdvance=compound and ms>=0
  if canAdvance then
    local title=compound.index==#compound.program and tr("Завершить план","Finish plan") or tr("Следующий блок","Next block")
    button(c,g,margin,8,math.min(232,floor(w*.44)),48,title,"nextBlock"..compound.index,fg)
  end
  if status then fitLabel(c,g,margin,canAdvance and 58 or 18,status,canAdvance and "medium" or "large",fg,nil,w*.49-margin) end
  local hint,detail,nextUp
  if (mode==0 or mode==Blocks.rest) and rest then
    nextUp=Blocks.nextName(tr,modeName) or phaseName("FINISH")
  elseif mode==2 then
    if plan.cap>0 then hint=tr("Лимит  ","Time cap  ")..mmss(plan.cap*60) end
    if plan.timeRounds>0 and ms>=0 then
      local cap=hint
      hint=tr("Текущий круг ","Current round ")..(#splits+1)..tr(" из "," of ")..plan.timeRounds
      if cap then hint=hint.." · "..cap end
    end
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
    else nextName=Blocks.nextName(tr,modeName) or phaseName("FINISH") end
    hint=station==0 and tr("Раунд ","Round ")..round.."/"..plan.stationRounds
                     or station.."/"..plan.stations.."   "..stationName(station)
    if rest then nextUp=nextName else detail=tr("Далее  ","Next  ")..nextName end
  elseif mode==6 then
    hint=tr("Раунд ","Round ")..prefix.."/"..plan.splitRounds
    if rest then nextUp=tr("Раунд ","Round ")..tonumber(prefix) end
  elseif mode==3 or mode==4 then
    hint=tr("Раундов  ","Rounds  ")..(mode==3 and plan.emomRounds or plan.tabRounds)
    if rest and mode==4 then
      local round=tonumber(prefix)
      if round<plan.tabRounds then nextUp=tr("Раунд ","Round ")..(round+1)
      else nextUp=Blocks.nextName(tr,modeName) or phaseName("FINISH") end
    end
  end
  if #splits>0 and (mode==1 or mode==2 or mode==6) then detail=lastLapPace() end
  local hintY=nameY+lampH+5
  local nextSize=detail and footer-hintY<lineHeight(c,"large")+lineHeight(c,"medium")+3 and "medium" or "large"
  if nextUp then
    fitLabel(c,g,margin,hintY,tr("Дальше · ","Next · ")..nextUp,nextSize,fg,nil,w-2*margin)
  elseif hint then fitLabel(c,g,margin,hintY,hint,"medium",fg,nil,w-2*margin) end
  if detail then
    local detailY=hintY+(nextUp and lineHeight(c,nextSize) or hint and 28 or 0)
    fitLabel(c,g,margin,detailY,detail,"medium",fg,nil,w-2*margin)
  end
  if countable then hit(0,0,w,footer,"count") end
end

local function start(c,now,program)
  if stage=="finished" and compound then program=compound.program end
  local previousPlan=stage=="finished" and plan
  if previousPlan then
    if not comparisonRecord and activeRecord and activeRecord.id then
      comparisonRecord,repeatParent=activeRecord,"home"
    end
  else comparisonRecord=(page=="repeatSetup" or page=="blocks") and repeatSource or nil end
  repeatSource=nil
  if stage=="setup" and not program and not comparisonRecord and cfg.homeWod~=(wodIndex or 0) then
    cfg.homeWod=wodIndex or 0; pcall(save,c)
  end
  plan={}
  for k,v in pairs(previousPlan or cfg) do plan[k]=v end
  if wodIndex and not previousPlan then
    local wod=wods[wodIndex]
    plan.mode=wod.mode
    for k,v in pairs(wod.overrides) do plan[k]=v end
  end
  if comparisonRecord then
    if not previousPlan and comparisonRecord.setup then plan.prep=comparisonRecord.setup.prep end
    if page=="repeatSetup" then
      plan.mode=comparisonRecord.mode
      plan.prep=editor.prep
      for _,key in ipairs(modeFields[plan.mode]) do plan[key]=editor[key] end
      editor=nil
      page="home"
    end
    plan.scoreKind=comparisonRecord.result and comparisonRecord.result.kind or comparisonRecord.scoreKind
    if plan.scoreKind=="cap" then plan.scoreKind="time" end
  end
  plan.scoreKind=wodIndex and wods[wodIndex].score or plan.scoreKind
  activeRecord,pastRecord,resultDraft,lastAttempt,historyError=nil,nil,nil,nil,false
  local prep=plan.prep or compound and compound.prep or cfg.prep
  compound=program and {program=program,index=1,before=0,blocks={},prep=prep,scoreKind=plan.scoreKind}
  Blocks.run=compound
  if compound then plan=program[1] end
  stage,anchor,bank,roundStart="running",now,-prep*1000,0
  splits,scores,resultPage,scoreRound,result={},{},1,nil,nil
end
local function markRound(ms)
  if ms<roundStart then return end
  local mode=plan.mode
  if mode==1 and #splits>=99 then return end
  if mode~=1 and mode~=6 and (mode~=2 or plan.timeRounds==0) then return end
  splits[#splits+1]=ms-roundStart
  roundStart=ms
  if mode~=1 and #splits==plan[roundFields[mode]] then
    bank,stage,result=ms,"finished","FINISH"
  elseif mode==6 then roundStart=ms+plan.splitRest*1000 end
end
local function undoRound()
  if (plan.mode==1 or plan.mode==2) and #splits>0 then
    roundStart=roundStart-splits[#splits]
    splits[#splits]=nil
  end
end
local function referenceFor(record)
  local id=record.repeatOf
  if type(id)=="number" and id>=1 and id<record.id and id%1==0 then return history:get(id) end
end
local function returnToSetup()
  stage,scoreRound="setup",nil
  if repeatParent=="home" then
    comparisonRecord,repeatParent=nil,nil
  elseif comparisonRecord then
    repeatSource,pastRecord=comparisonRecord,nil
    comparisonRecord=referenceFor(repeatSource)
  end
  if compound then
    openBlockProgram(compound.program)
    compound,Blocks.run=nil,nil
  elseif repeatSource then
    editor,page=Repeat.snapshot(plan,wods[wodIndex],modeFields),"repeatSetup"
  elseif wodIndex then page="card" else openEditor() end
end
local function back(now)
  if scoreRound then scoreRound=nil; return true end
  if stage=="setup" then
    if page=="home" then return false end
    if page=="past" then page,pastRecord="history",nil; loadHistory(historyPage)
    elseif (page=="repeatSetup" or page=="blocks" and Blocks.view=="plan") and repeatSource then
      page=repeatParent or "past"
      pastRecord,repeatSource,editor,wodIndex=page=="past" and repeatSource or nil,nil,nil,nil
      if page=="history" then loadHistory(historyPage) end
    elseif page=="number" then page,editField=valueParent,nil
    elseif page=="blocks" then
      if Blocks:back() then editor=Blocks.draft
      else page,editor="home",nil end
    elseif page=="card" then page,wodIndex=cardParent,nil
    else page,editor="home",nil end
  elseif stage=="running" then bank,stage=elapsed(now),"paused"
  elseif stage=="paused" and bank>=0 then stage,result="finished","STOPPED"
  else returnToSetup() end
  return true
end
local function applyOrientation(c)
  buttons={}
  c.screen:set_orientation(cfg.orientation==2 and "portrait" or "landscape")
end
local function acceptEditor(c,overwrite)
  local mode=cfg.mode
  local slot=cfg["preset"..mode]
  if slot>0 then
    if overwrite then
      if not presetStore.save(c.storage,savedSlots,modeFields,mode,slot,editor) then
        saveError=tr("Ошибка сохранения","Could not save preset")
        return
      end
    elseif not matchesPreset(mode,slot,editor) then
      cfg["preset"..mode]=0
    end
  end
  for _,key in ipairs(modeFields[mode]) do cfg[key]=editor[key] end
  pcall(save,c)
  page,editor="home",nil
end
local function action(c,id,now)
  local record=stage=="finished" and activeRecord or pastRecord
  if resultDraft then
    local choice=Result.action(resultDraft,id=="retrySave" and "result:save" or id)
    if choice=="save" then
      local old=record.result
      record.result=Result.value(resultDraft)
      historyError=not history:save(record)
      if historyError then record.result=old
      else
        if resultDraft.previousSaveError and Stats.finished(record) then statistics:update(cfg.days,cfg.language) end
        resultDraft=nil
      end
    elseif choice=="cancel" then
      historyError=resultDraft.previousSaveError
      resultDraft=nil
    end
    return
  end
  if id=="back" then back(now); return end
  if record then
    if id=="repeatHistory" and page=="past" then
      reviewRepeat(record,"past")
      return
    elseif id=="editResult" then
      resultDraft=Result.open(record,wods[record.wod])
      resultDraft.previousSaveError,historyError=historyError,false
      return
    elseif id=="retrySave" then
      historyError=not history:save(record)
      if not historyError and Stats.finished(record) then statistics:update(cfg.days,cfg.language) end
      return
    elseif id=="next" or id=="prev" then
      resultPage=math.max(1,math.min(summaryPages,resultPage+(id=="next" and 1 or -1)))
      return
    end
  end
  if scoreRound then
    local digit=id:match("^digit(%d)$")
    if digit and #scoreDraft<4 then scoreDraft=scoreDraft..digit
    elseif id=="erase" then scoreDraft=scoreDraft:sub(1,-2)
    elseif id=="saveScore" then scores[scoreRound]=tonumber(scoreDraft); scoreRound=nil
    elseif id=="cancelScore" then scoreRound=nil end
    return
  end
  if stage=="setup" then
    local interval=page=="blocks" and Blocks.view=="edit" and Blocks.isInterval(Blocks.draft.mode) and not Blocks.error
    if page=="number" or interval then
      local digit=id:match("^value(%d)$")
      if digit then
        if replaceDraft or interval and draft=="0" then draft="" end
        replaceDraft=false
        if #draft<#tostring(fields[editField][2]) then draft=draft..digit end
        return
      elseif id=="eraseValue" then
        draft=draft:sub(1,-2); replaceDraft=false
        return
      end
    end
    if page=="number" then
      if id=="applyValue" or id=="primary" then
        local v=numberValue()
        if v then
          local values=editor or cfg
          values[editField]=v
          page,editField=valueParent,nil
          if valueParent=="home" then cfg["preset"..cfg.mode]=0 end
          if not editor then pcall(save,c) end
          if id=="primary" and valueParent=="home" then wodIndex=nil; start(c,now) end
        end
      end
    elseif id=="blocks" then
      Blocks:load(c,modeFields,fields); page,wodIndex,editor,repeatSource="blocks",nil,nil,nil
    elseif page=="blocks" and id=="primary" and Blocks.view=="plan" then
      if not Blocks.error and Blocks.valid(Blocks.program,modeFields,fields) then start(c,now,Blocks.program) end
    elseif page=="blocks" and (id:match("^block") or interval and id=="primary") then
      if interval and (id=="primary" or id=="blockSave" or id=="blockEarlier" or id=="blockLater") then
        local seconds=numberValue()
        if not seconds then return end
        editor.blockSeconds=seconds>0 and seconds or nil
        if id=="primary" then id="blockSave" end
      end
      local previous=Blocks.draft
      Blocks:action(id,c,blockUi,cfg); editor=Blocks.draft
      if editor and editor~=previous and Blocks.isInterval(editor.mode) then
        editField,draft,replaceDraft="blockSeconds",tostring(editor.blockSeconds or 0),true
      end
    elseif id=="primary" and page=="repeatSetup" then start(c,now)
    elseif id=="primary" and page=="home" then
      wodIndex=cfg.homeWod>0 and cfg.homeWod or nil
      cardParent="home"; start(c,now)
    elseif page=="setup" and id=="savePreset" then acceptEditor(c,true)
    elseif id=="primary" and page=="setup" then acceptEditor(c,false); start(c,now)
    elseif id=="primary" and page=="card" then start(c,now)
    elseif id=="wods" then
      wodPage=cfg.homeWod>0 and ceil(cfg.homeWod/wodsPerPage) or 1
      page,wodIndex="wods",nil
    elseif id=="history" or id=="reloadHistory" then
      page,wodIndex,pastRecord="history",nil,nil
      if id=="history" then historyFilter=cfg.filtered==1 and cfg.days or nil end
      if historyFilter then refreshPeriod(c)
      else loadHistory(id=="history" and 1 or historyPage) end
    elseif page=="history" then
      if id=="allHistory" then
        historyFilter,cfg.filtered=nil,0; pcall(save,c); loadHistory(1)
      elseif id=="days7" or id=="days30" then
        cfg.days=id=="days30" and 30 or 7
        historyFilter,cfg.filtered=cfg.days,1
        pcall(save,c)
        refreshPeriod(c)
      elseif id=="prev" or id=="next" then loadHistory(historyPage+(id=="next" and 1 or -1))
      else
        local quick=tonumber(id:match("^repeatEntry(%d+)$"))
        local number=quick or tonumber(id:match("^entry(%d+)$"))
        for _,entry in ipairs(entries) do
          if entry.id==number then
            comparisonRecord=referenceFor(entry)
            if quick then reviewRepeat(entry,"history")
            else page,pastRecord,resultPage="past",entry,1 end
            break
          end
        end
      end
    elseif id=="settings" then page,wodIndex="settings",nil
    elseif page=="settings" and id=="lockscreen" and c.lockscreen then
      if c.lockscreen:is_default() then c.lockscreen:clear_default() else c.lockscreen:set_default() end
    elseif page=="wods" and (id=="next" or id=="prev") then
      wodPage=math.max(1,math.min(wodPages,wodPage+(id=="next" and 1 or -1)))
    elseif page=="settings" and (id=="portrait" or id=="landscape") then
      cfg.orientation=id=="portrait" and 2 or 1
      pcall(save,c); applyOrientation(c)
    elseif id=="editHome" then
      wodIndex=cfg.homeWod>0 and cfg.homeWod or nil
      if wodIndex then page,cardParent="card","home" else openEditor() end
    elseif id:match("^mode[1-6]$") then
      cfg.mode,cfg.homeWod,wodIndex=tonumber(id:sub(5)),0,nil; pcall(save,c)
    elseif id:match("^preset[1-3]$") then
      selectPreset(cfg.mode,tonumber(id:sub(7))); pcall(save,c)
    elseif page=="wods" then
      local launch=tonumber(id:match("^runWod(%d+)$"))
      local selection=launch or tonumber(id:match("^wod(%d+)$"))
      if wods[selection] then
        wodIndex,cardParent=selection,"wods"
        if launch then start(c,now) else page="card" end
      end
    elseif id=="customPreset" or id:match("^field%a+$") then
      editField=id=="customPreset" and presets[cfg.mode].key or id:sub(6)
      draft=tostring((editor or cfg)[editField] or fields[editField][4]); replaceDraft=true
      valueParent,page=page,"number"
    elseif id=="en" or id=="ru" then
      cfg.language=id=="en" and 2 or 1; pcall(save,c)
      statistics:update(cfg.days,cfg.language)
    else
      local sign,name=id:match("^([+-])(%a+)$")
      local spec=fields[name]
      if spec then
        local values=editor or cfg
        local position=values[name]/spec[3]
        local nextStep=sign=="+" and floor(position)+1 or ceil(position)-1
        values[name]=math.max(spec[1],math.min(spec[2],nextStep*spec[3]))
        if not editor then pcall(save,c) end
      end
    end
    return
  end
  local ms=elapsed(now)
  local score=tonumber(id:match("^score(%d+)$"))
  if compound and (stage=="running" or stage=="paused") and ms>=0
    and (id=="nextBlock"..compound.index or id=="secondary" and stage=="running" and Blocks.isInterval(plan.mode)) then
    compound.early=not (Blocks.isInterval(plan.mode) and not plan.blockSeconds or plan.mode==2 and plan.timeRounds==0)
    compound.pauseNext=stage=="paused"
    bank,stage,result=ms,"finished","FINISH"
  elseif score and plan.mode==5 then
    local round,station=stationAt(ms)
    if stage=="running" and ms>=0 and station==0 and score==round then
      scoreRound,scoreDraft=score,scores[score] and tostring(scores[score]) or ""
    end
  elseif id=="primary" then
    if stage=="finished" then start(c,now)
    elseif stage=="running" then bank,stage=ms,"paused"
    else anchor,stage=now,"running" end
  elseif id=="secondary" then
    if stage=="finished" or (stage=="paused" and ms<0) then returnToSetup()
    elseif stage=="paused" then bank,stage,result=ms,"finished","STOPPED"
    elseif stage=="running" and plan.mode==2 and plan.timeRounds==0 and ms>=0 then
      bank,stage,result=ms,"finished","FINISH"
    elseif stage=="running" then markRound(ms) end
  elseif (id=="count" or id=="lapKey") and stage=="running" then markRound(ms)
  elseif id=="undo" and (stage=="running" or stage=="paused") then undoRound() end
end
function on_draw(c,g)
  buttons={}
  local w,h=c.screen.width,c.screen.height
  if resultDraft then
    g:clear(0); Result.draw(resultDraft,resultUi,c,g,w,h)
    storageWarning(c,g,w,h)
    return
  end
  if stage=="setup" then
    g:clear(0)
    if page=="history" then drawHistory(c,g,w,h)
    elseif page=="past" then drawSummary(c,g,w,h,pastRecord); storageWarning(c,g,w,h)
    else drawMenu(c,g,w,h) end
    return
  end
  local now=c.clock:millis()
  local ms=sync(now)
  if stage=="finished" then
    if not activeRecord or activeRecord.status~=result then checkpoint(c,ms,now,true) end
    cancelAlarm(); wakeLock(c,now)
    g:clear(0); drawSummary(c,g,w,h,activeRecord); storageWarning(c,g,w,h)
    return
  end
  local prefix,sec,rest,phase=face(ms)
  board(c,g,w,h,ms,prefix,sec,rest,phase)
  if historyError then
    fitLabel(c,g,18,56,tr("Ошибка записи истории","History save failed"),"small",(rest or stage=="paused") and 0 or 15,nil,w-36)
  end
end
local pressedBlock
function on_input(c,ev)
  if ev.type=="pointer" and ev.phase=="down" then
    pressedBlock=compound and (stage=="running" or stage=="paused") and compound.index
  end
  if ev.phase~="up" then return true end
  local now=c.clock:millis()
  local previous,editing,block=stage,scoreRound,compound and compound.index
  sync(now)
  if ev.type=="pointer" then
    local stale=pressedBlock and (not compound or pressedBlock~=compound.index)
    pressedBlock=nil
    if stale then update(c); return true end
  end
  if previous~=stage or editing~=scoreRound or block~=(compound and compound.index) then update(c); return true end
  local id
  if ev.type=="key" then
    if ev.key=="back" then
      if stage=="setup" and page=="home" and not resultDraft then return false end
      id="back"
    elseif ev.key=="up" or ev.key=="ok" then id="primary"
    elseif ev.key=="down" and (stage~="setup" or resultDraft) then id="secondary" end
  elseif ev.type=="pointer" and not (ev.gesture and ev.gesture:match("^swipe")) then
    for _,b in ipairs(buttons) do
      if ev.x>=b.x and ev.x<b.x+b.w and ev.y>=b.y and ev.y<b.y+b.h then
        id=b.id; break
      end
    end
  end
  if id then
    local timing=stage=="running" or stage=="paused"
    local previousMarks=#splits
    action(c,id,now)
    update(c,timing and (previous~=stage or previousMarks~=#splits or id=="saveScore"))
  end
  return true
end
function on_load(c)
  history=History.open(c)
  statistics=Stats.open(c,history)
  local hasSettings=loadSettings(c)
  cfg.days=cfg.days==30 and 30 or 7
  savedSlots=presetStore.load(c.storage,modeFields,fields)
  if not hasSettings then selectPreset(1,1) end
  for mode=1,#presets do
    local slot=cfg["preset"..mode]
    if slot==nil then
      slot=0
      for i=1,presetStore.perMode do
        if matchesPreset(mode,i,cfg) then slot=i; break end
      end
    end
    if slot>0 then selectPreset(mode,slot) else cfg["preset"..mode]=0 end
  end
  local launch=c.launch
  if launch and launch.source=="widget" and launch.open and launch.open.page=="history" then
    local period=launch.open.period
    page,historyFilter="history",(period==7 or period==30) and period or cfg.days
    refreshPeriod(c)
  else statistics:update(cfg.days,cfg.language) end
  applyOrientation(c); update(c)
end
function on_resume(c)
  applyOrientation(c); update(c)
end
function on_leave(c)
  if stage=="running" or stage=="paused" then
    local now=c.clock:millis()
    checkpoint(c,sync(now),now,true)
  end
  digitCells={}
  cancelAlarm()
  if awakeAt and c and c.device then c.device:keep_awake(0) end
  awakeAt=nil
end
