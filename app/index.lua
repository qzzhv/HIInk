-- CrossFit Clock for XTEINK X4 Pro / XTOS Licorice.
local modes = {"AMRAP", "FOR TIME", "EMOM", "TABATA"}
local fields = {
  mode = {1, 4, 1, 1}, prep = {0, 30, 5, 10}, minutes = {1, 90, 1, 12},
  cap = {0, 90, 1, 0}, every = {15, 180, 15, 60}, emomRounds = {1, 30, 1, 10},
  tabRounds = {1, 30, 1, 8}
}
local cfg = {}
for name, spec in pairs(fields) do cfg[name] = spec[4] end
local stage = "setup" -- setup, running, paused, finished
local anchor, bank, laps = 0, 0, 0
local result, alarm, awakeAt
local buttons = {}
local floor, ceil = math.floor, math.ceil
local function mmss(seconds)
  return string.format("%02d:%02d", floor(seconds / 60), seconds % 60)
end

local function save(c)
  local rows = {}
  for name in pairs(fields) do rows[#rows+1] = name .. "=" .. cfg[name] end
  c.storage:write("settings.txt", table.concat(rows, "\n"))
end
local function loadSettings(c)
  local ok, data = pcall(function() return c.storage:read("settings.txt") end)
  if not ok or type(data) ~= "string" then return end
  for name, raw in data:gmatch("(%a+)=(%d+)") do
    local s, value = fields[name], tonumber(raw)
    if s and value >= s[1] and value <= s[2] and (value - s[1]) % s[3] == 0 then
      cfg[name] = value
    end
  end
end
local function duration()
  if cfg.mode == 1 then return cfg.minutes * 60 end
  if cfg.mode == 2 then return cfg.cap > 0 and cfg.cap * 60 or nil end
  if cfg.mode == 3 then return cfg.every * cfg.emomRounds end
  return 30 * cfg.tabRounds -- the last 10 s of rest belongs to the last cycle
end
local function since(now, start)
  -- millis() can wrap while the reader is on. Use floating-point modulo on 32-bit Lua.
  return (now - 0.0 - start) % 4294967296.0
end
local function elapsed(now)
  return bank + (stage == "running" and since(now, anchor) or 0)
end
local function sync(now)
  local ms = elapsed(now)
  local limit = duration()
  if stage == "running" and limit and ms >= limit * 1000 then
    stage, bank = "finished", limit * 1000
    result = cfg.mode == 2 and "TIME CAP" or "FINISH"
    return bank
  end
  return ms
end
local function face(ms)
  if stage == "finished" then return "En", floor(ms / 1000), false, result end
  if ms < 0 then return "Pr", ceil(-ms / 1000), false, "GET READY" end
  local sec = floor(ms / 1000)
  if cfg.mode == 1 then return string.format("%02d", laps), duration() - sec, false, "WORK" end
  if cfg.mode == 2 then return "UP", sec, false, "WORK" end
  local period = cfg.mode == 3 and cfg.every or 30
  local round = string.format("%02d", floor(sec / period) + 1)
  local within = sec % period
  if cfg.mode == 4 and within >= 20 then return round, 30 - within, true, "REST" end
  return round, (cfg.mode == 4 and 20 or period) - within, false, "WORK"
end

local function start(now)
  stage, anchor, bank, laps, result = "running", now, -cfg.prep * 1000, 0, nil
end
local function pause(now)
  bank = elapsed(now)
  stage = "paused"
end
local function primary(now)
  if stage == "setup" or stage == "finished" then start(now)
  elseif stage == "running" then pause(now)
  else anchor, stage = now, "running" end
end
local function secondary(now)
  local ms = elapsed(now)
  if stage == "finished" then stage = "setup"
  elseif stage == "paused" then
    if ms < 0 then stage = "setup"
    else
      bank, stage = ms, "finished"
      result = cfg.mode == 2 and "FINISH" or "STOPPED"
    end
  elseif stage == "running" and ms >= 0 then
    if cfg.mode == 1 then laps = math.min(99, laps + 1)
    elseif cfg.mode == 2 then bank, stage, result = ms, "finished", "FINISH" end
  end
end
local function cancelAlarm()
  if alarm then alarm:cancel(); alarm = nil end
end
local function wakeLock(c, now)
  if not c.device or not c.device.keep_awake then return end
  if stage == "running" then
    if not awakeAt or since(now, awakeAt) >= 30000 then
      c.device:keep_awake(90000)
      awakeAt = now
    end
  elseif awakeAt then c.device:keep_awake(0); awakeAt = nil end
end
local function update(c)
  cancelAlarm()
  local now = c.clock:millis()
  local ms = sync(now)
  wakeLock(c, now)
  c:invalidate()
  if stage == "running" then
    -- Do not accumulate callback or e-paper refresh latency.
    alarm = c:after(math.max(20, 1000 - floor(ms % 1000)), function()
      alarm = nil
      update(c)
    end)
  end
end

-- Each glyph is a 7 x 13 LED grid. Gaps stay visible at arm's length.
-- Zero bits are background, so precisely the same face works in both polarities.
local masks = {
  a={62,127}, g={62,127}, d={127,62}, b={3,3,3,3,3,3}, c={3,3,3,3,3,3,3},
  e={96,96,96,96,96,96,96}, f={96,96,96,96,96,96}
}
local offsets = {a=1, f=1, b=1, g=7, e=7, c=7, d=12}
local segments = {["0"]="abcdef",["1"]="bc",["2"]="abged",["3"]="abgcd",
  ["4"]="fgbc",["5"]="afgcd",["6"]="afgecd",["7"]="abc",["8"]="abcdefg",
  ["9"]="abfgcd", U="fbcde",P="abfge",r="ge",E="afged",n="gec",d="bgcde"}
local glyphs = {}
for char, strokes in pairs(segments) do
  local rows = {}
  for stroke in strokes:gmatch(".") do
    for i, bits in ipairs(masks[stroke]) do
      local row = offsets[stroke] + i - 1
      rows[row] = (rows[row] or 0) | bits
    end
  end
  if strokes:find("a",1,true) then rows[1] = 62 end
  if strokes:find("d",1,true) then rows[13] = 62 end
  -- The narrow numeral has the short angled head of an LED clock's "1".
  if char == "1" then rows={6,14,30,22,6,6,6,6,6,6,6,6,6} end
  local dots = {}
  for y=0,12 do
    for x=0,6 do
      if ((rows[y+1] or 0) & (64 >> x)) ~= 0 then dots[#dots+1] = {x,y} end
    end
  end
  glyphs[char] = dots
end
local ink = {[0]={fill=true,color=0}, [15]={fill=true,color=15}}
local function rect(g, x, y, w, h, color)
  g:rect(floor(x), floor(y), floor(w), floor(h), ink[color])
end
local function cells(str)
  local n = -1
  for ch in str:gmatch(".") do n = n + (ch == ":" and 3 or 8) end
  return n
end
local function digits(g, str, x, y, pitch, color)
  local side = math.max(2, pitch - math.max(1, floor(pitch / 6)))
  local radius = math.max(1,floor((side-1)/2))
  for ch in str:gmatch(".") do
    if ch == ":" then
      g:circle(x+radius,y+4*pitch+radius,radius,ink[color])
      g:circle(x+radius,y+9*pitch+radius,radius,ink[color])
      x = x + 3*pitch
    else
      for _, dot in ipairs(glyphs[ch]) do
        local dx, dy = x+dot[1]*pitch, y+dot[2]*pitch
        g:circle(dx+radius,dy+radius,radius,ink[color])
      end
      x = x + 8*pitch
    end
  end
end
local function label(c, g, x, y, s, size, color, align)
  local f = c.fonts[size]
  if align == "center" then x = x - f:measure(s)/2
  elseif align == "right" then x = x - f:measure(s) end
  g:text(floor(x),floor(y),s,{font=f,color=color})
end
local function button(c,g,x,y,w,h,title,id,fg,selected)
  g:rect(x,y,w,h,{color=fg,line_width=selected and 3 or 1})
  local font = c.fonts.medium
  local line = tonumber(font.line_height) or 24
  label(c,g,x+w/2,y+(h-line)/2,title,"medium",fg,"center")
  buttons[#buttons+1]={x=x,y=y,w=w,h=h,id=id}
end
local function setup(c,g,w,h)
  local m, gap = 18, 8
  label(c,g,m,10,"CROSSFIT CLOCK","large",15)
  local tabsY, tabsH = 59, 53
  local tabW = floor((w-2*m-3*gap)/4)
  for i,title in ipairs(modes) do
    local x = m+(i-1)*(tabW+gap)
    button(c,g,x,tabsY,tabW,tabsH,title,"mode"..i,15,i==cfg.mode)
    if i==cfg.mode then rect(g,x+3,tabsY+tabsH-6,tabW-6,4,15) end
  end
  local rows = {}
  if cfg.mode == 1 then rows = {{"minutes","Длительность",cfg.minutes.." мин"}}
  elseif cfg.mode == 2 then rows = {{"cap","Лимит времени",cfg.cap == 0 and "Без лимита" or cfg.cap.." мин"}}
  elseif cfg.mode == 3 then rows = {{"emomRounds","Раунды",tostring(cfg.emomRounds)},{"every","Интервал",mmss(cfg.every)}}
  else rows = {{"tabRounds","Раунды  20 / 10",tostring(cfg.tabRounds)}} end
  rows[#rows+1] = {"prep","До старта",cfg.prep.." с"}
  local rowH = math.min(75,floor((h-210)/#rows))
  for i,row in ipairs(rows) do
    local y = tabsY+tabsH+20+(i-1)*rowH
    label(c,g,m+2,y+12,row[2],"medium",15)
    local cx = w-m-117
    label(c,g,cx,y+12,row[3],"medium",15,"center")
    button(c,g,cx-117,y,50,50,"−","-"..row[1],15)
    button(c,g,w-m-50,y,50,50,"+","+"..row[1],15)
  end
  button(c,g,m,h-78,w-2*m,60,"СТАРТ","primary",15,true)
end
local function board(c,g,w,h,ms,prefix,seconds,dark,phase)
  local fg = dark and 0 or 15
  local landscape = w > h
  local m = 18
  label(c,g,m,12,modes[cfg.mode],"medium",fg)
  local meta
  if cfg.mode == 1 then meta = string.format("Кругов: %d",laps)
  elseif cfg.mode == 2 then meta = cfg.cap>0 and "Лимит "..mmss(cfg.cap*60) or "Без лимита"
  else meta = string.format("%d раундов",cfg.mode == 3 and cfg.emomRounds or cfg.tabRounds) end
  label(c,g,w-m,12,meta,"medium",fg,"right")
  rect(g,m,47,w-2*m,2,fg)
  local bottom = h-80
  local time = mmss(seconds)
  local faceBottom = bottom-48
  if landscape then
    local cols = cells(prefix)+4+cells(time)
    local p = math.max(2, math.min(floor((w-2*m)/cols),floor((faceBottom-58)/13)))
    local x = floor((w-cols*p)/2)
    local y = floor((58+faceBottom-13*p)/2)
    digits(g,prefix,x,y,p,fg)
    digits(g,time,x+(cells(prefix)+4)*p,y,p,fg)
  else
    local p = math.max(2,floor((w-2*m)/cells(time)))
    local small = math.max(2,floor(p*0.75))
    local y = floor((58+faceBottom-(small+p)*13-24)/2)
    digits(g,prefix,floor((w-cells(prefix)*small)/2),y,small,fg)
    digits(g,time,floor((w-cells(time)*p)/2),y+13*small+24,p,fg)
  end
  if stage == "running" and (phase=="WORK" or phase=="REST") then
    -- Two pilot lights occupy the same positions in both phases.
    local function lamp(x,name,on)
      g:rect(x,bottom-37,20,12,{color=fg,fill=on,line_width=2})
      label(c,g,x+30,bottom-44,name,"medium",fg)
    end
    lamp(m+5,"WORK",not dark)
    lamp(w-m-97,"REST",dark)
  else
    local status = stage == "paused" and ("PAUSE  /  "..phase) or phase
    label(c,g,w/2,bottom-48,status,"large",fg,"center")
  end
  local primaryText = stage=="finished" and "Повторить" or (stage=="paused" and "Продолжить" or "Пауза")
  local second
  if stage == "finished" then second = "Настройки"
  elseif stage == "paused" then second = ms<0 and "Отменить" or "Завершить"
  elseif ms>=0 and cfg.mode == 1 then second = "+ Круг"
  elseif ms>=0 and cfg.mode == 2 then second = "Финиш" end
  local buttonW = second and floor((w-2*m-10)/2) or w-2*m
  button(c,g,m,bottom+2,buttonW,60,primaryText,"primary",fg)
  if second then button(c,g,m+buttonW+10,bottom+2,buttonW,60,second,"secondary",fg) end
end
function on_draw(c,g)
  buttons = {}
  local w,h = c.screen.width,c.screen.height
  if stage == "setup" then
    g:clear(0)
    setup(c,g,w,h)
  else
    local now = c.clock:millis()
    local ms = sync(now)
    if stage == "finished" then cancelAlarm(); wakeLock(c,now) end
    local prefix,sec,dark,phase = face(ms)
    g:clear(dark and 15 or 0)
    board(c,g,w,h,ms,prefix,sec,dark,phase)
  end
end
local function action(c,id,now)
  if id == "primary" then primary(now)
  elseif id == "secondary" then secondary(now)
  elseif stage == "setup" then
    local mode = id:match("^mode(%d)$")
    if mode then cfg.mode = tonumber(mode)
    else
      local sign,name = id:match("^([+-])(%a+)$")
      local spec = fields[name]
      if not spec then return end
      local step = sign == "+" and spec[3] or -spec[3]
      cfg[name]=math.max(spec[1],math.min(spec[2],cfg[name]+step))
    end
    pcall(save,c)
  end
end
function on_input(c,ev)
  if ev.phase ~= "up" then return true end
  local now = c.clock:millis()
  local previous = stage
  sync(now)
  if previous ~= stage then update(c); return true end
  if ev.type == "key" then
    if ev.key == "back" then
      if stage == "setup" then return false end
      if stage == "running" then pause(now) else stage = "setup" end
    elseif ev.key == "up" or ev.key == "ok" then primary(now)
    elseif ev.key == "down" then
      if stage == "setup" then action(c,"mode"..(cfg.mode%#modes+1),now) else secondary(now) end
    end
  elseif ev.type == "pointer" then
    if ev.gesture == "swipe_left" or ev.gesture == "swipe_right" then return true end
    for _,b in ipairs(buttons) do
      if ev.x>=b.x and ev.x<b.x+b.w and ev.y>=b.y and ev.y<b.y+b.h then
        action(c,b.id,now)
        break
      end
    end
  end
  update(c)
  return true
end
function on_load(c)
  loadSettings(c)
  c.screen:set_orientation("landscape")
  update(c)
end
function on_resume(c)
  c.screen:set_orientation("landscape")
  update(c)
end
function on_leave(c)
  cancelAlarm()
  if awakeAt and c and c.device then c.device:keep_awake(0) end
  awakeAt = nil
end
