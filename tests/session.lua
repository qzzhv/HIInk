-- Run from the project root with Lua 5.4+. Exercises public XTApp callbacks
-- on a virtual clock. Set SNAPSHOTS to a directory to record real draw commands.
package.path="app/?.lua;"..package.path
local source = "app/index.lua"
local function upvalue(fn, name)
  for i=1,100 do
    local key,value = debug.getupvalue(fn,i)
    if key == name then return value end
    if not key then break end
  end
  error("missing upvalue "..name)
end
local ms, timer, lease = 0,nil,0
local prefs = {}
local c = {screen={width=800,height=480},fonts={},device={},clock={},storage={}}
function c.screen:set_orientation(value)
  assert(value=="landscape" or value=="portrait")
  self.orientation=value
  self.width=value=="portrait" and 480 or 800
  self.height=value=="portrait" and 800 or 480
end
function c.clock:millis() return ms % 4294967296 end
function c.storage:read(key) return prefs[key] end
function c.storage:write(key,value) prefs[key]=value end
function c.device:keep_awake(value) lease=value end
local redraws=0
local pendingDeferral,frameDeferral
function c:defer_full_refresh(delay)
  assert(delay>=1 and delay<=60000 and delay%1==0)
  pendingDeferral=delay
end
function c:invalidate(waveform)
  assert(waveform==nil,"the app requested a full-screen flash")
  frameDeferral,pendingDeferral=pendingDeferral,nil
  redraws=redraws+1
end
function c:after(delay,fn)
  assert(not timer and delay>0 and delay<=1000)
  local entry={due=ms+delay,fn=fn}
  function entry:cancel() if self==timer then timer=nil end end
  timer=entry
  return entry
end
for name,height in pairs({small=17,medium=22,large=33}) do
  c.fonts[name]={name=name,line_height=height+4,measure=function(_,s)
    return math.floor(utf8.len(s)*height*0.58)
  end}
end
local frame,g={},{}
function g:clear(color) frame={{"clear",color}} end
function g:rect(x,y,w,h,o)
  assert(x>=0 and y>=0 and w>0 and h>0 and x+w<=c.screen.width and y+h<=c.screen.height)
  frame[#frame+1]={"rect",x,y,w,h,o.color,o.fill and 0 or o.line_width}
end
function g:polygon(points,o)
  assert(o.fill and #points>=6 and #points<=256 and #points%2==0)
  for i=1,#points,2 do
    assert(points[i]>=0 and points[i]<=c.screen.width and points[i+1]>=0 and points[i+1]<=c.screen.height)
  end
  frame[#frame+1]={"polygon",o.color,table.unpack(points)}
end
function g:text(x,y,s,o)
  assert(x>=0 and y>=0 and x<c.screen.width and y<c.screen.height)
  frame[#frame+1]={"text",x,y,s,o.font.name,o.color}
end
function g:circle(x,y,r,o)
  assert(x-r>=0 and y-r>=0 and x+r<c.screen.width and y+r<c.screen.height)
  frame[#frame+1]={"circle",x-r,y-r,2*r+1,2*r+1,o.color}
end
local function draw(name)
  on_draw(c,g)
  assert(#frame < 900)
  if name and os.getenv("SNAPSHOTS") then
    local f=assert(io.open(os.getenv("SNAPSHOTS").."/"..name..".tsv","w"))
    for _,row in ipairs(frame) do f:write(table.concat(row,"\t"),"\n") end
    f:close()
  end
end
local function advance(delta)
  -- One callback after a stall, as can happen when a display refresh is slow.
  ms=ms+delta
  if timer and timer.due<=ms then local fn=timer.fn; timer=nil; fn() end
  draw()
end
local function key(k)
  on_input(c,{type="key",key=k,phase="down"})
  local handled=on_input(c,{type="key",key=k,phase="up"})
  draw()
  return handled
end
local function button(id)
  for _,b in ipairs(upvalue(on_draw,"buttons")) do
    if b.id==id then return b end
  end
end
local function tap(id,gesture)
  local b=assert(button(id),"No touch target "..id)
  local x,y=b.x+b.w//2,b.y+b.h//2
  on_input(c,{type="pointer",x=x,y=y,phase="down"})
  on_input(c,{type="pointer",x=x,y=y,phase="up",gesture=gesture})
  draw()
end
local function visible(needle)
  for _,row in ipairs(frame) do
    if row[1]=="text" and row[4]:find(needle,1,true) then return true end
  end
  return false
end
local function check(prefix,sec,rest,phase)
  local ms=upvalue(on_draw,"sync")(c.clock:millis())
  local p,s,r,f=upvalue(on_draw,"face")(ms)
  assert((not prefix or p==prefix) and s==sec and r==rest and f==phase,
    string.format("%s %d %s %s, expected %s %d %s %s",p,s,tostring(r),f,tostring(prefix),sec,tostring(rest),phase))
  local inverted=rest or upvalue(on_draw,"stage")=="paused"
  assert(frame[1][1]=="clear" and frame[1][2]==(inverted and 15 or 0))
end
local function checkRail(total,filled)
  local cells=0
  for _,r in ipairs(frame) do
    if r[1]=="rect" and r[3]==30 and r[5]==12 and r[2]>c.screen.width/2 then
      cells=cells+1
      assert(r[6]==15-frame[1][2] and (r[7]==0)==(cells<=filled),"round progress ink")
    end
  end
  assert(cells==total,"wrong round progress length")
end
local function checkSegments(rest)
  -- At reader resolution both fields share the same ink, baseline and cap height.
  local top,bottom={},{}
  local lamps=0
  local ink=(rest or upvalue(on_draw,"stage")=="paused") and 0 or 15
  for _,row in ipairs(frame) do
    if row[1]=="rect" and row[3]>=90 and row[3]<270 then
      assert(row[6]==ink,"digit lost contrast")
      local group=row[2]<260 and 1 or 2
      top[group]=math.min(top[group] or 480,row[3])
      bottom[group]=math.max(bottom[group] or 0,row[3]+row[5])
    end
    if row[1]=="polygon" and row[4]>=90 and row[4]<270 then
      local group=row[3]<260 and 1 or 2
      assert(row[2]==ink)
      for i=4,#row,2 do
        top[group]=math.min(top[group] or 480,row[i])
        bottom[group]=math.max(bottom[group] or 0,row[i])
      end
    end
    if row[1]=="rect" and row[3]==292 and row[4]==120 then
      lamps=lamps+1
      local active=(row[2]==288)~=rest
      assert((row[7]==0)==active,"incorrect phase lamp")
    end
  end
  assert(top[1]==top[2] and bottom[1]==bottom[2] and bottom[1]-top[1]>=169)
  assert(lamps==2,"both phase windows must be drawn")
end
-- Compare the actual emitted R in both phase windows, ignoring only its ink polarity.
local function checkLampType()
  local w,h=c.screen.width,c.screen.height
  local lw,lh=math.max(92,math.floor(w*.15)),math.max(38,math.floor(h*.08))
  local lamps={}
  for _,row in ipairs(frame) do
    if row[1]=="rect" and row[4]==lw and row[5]==lh then lamps[#lamps+1]=row end
  end
  assert(#lamps==2)
  local faces=require("panel_font")
  local face=w>h and faces[1] or faces[2]
  local function letter(lamp,word,offset)
    local left=lamp[2]+math.floor((lw-face.widths[word])/2)+offset
    local runs={}
    for _,r in ipairs(frame) do
      if r[1]=="rect" and r[2]>=left and r[2]+r[4]<=left+face.glyphs.R.advance and
        r[3]>lamp[3] and r[3]+r[5]<lamp[3]+lh then
        assert(r[6]==(lamp[7]==0 and 15-lamp[6] or lamp[6]))
        runs[#runs+1]=table.concat({r[2]-left,r[3]-lamp[3],r[4],r[5]},",")
      end
    end
    assert(#runs>0)
    return table.concat(runs,";")
  end
  assert(letter(lamps[1],"WORK",face.glyphs.W.advance+face.glyphs.O.advance)==
         letter(lamps[2],"REST",0),"WORK and REST must share an identical R")
end

local function checkDigitPlate()
  local font=require("clock_font")
  local plate=font.glyphs["8"].paths
  assert(#plate==13)
  local parts={}
  for _,id in ipairs(plate) do parts[id]=true end
  for ch in ("0123456789PrUPEn"):gmatch(".") do
    for _,id in ipairs(font.glyphs[ch].paths) do assert(parts[id],"unexpected segment in "..ch) end
  end
  local drawDigits=upvalue(upvalue(on_draw,"board"),"solidDigits")
  for _,height in ipairs({60,102,170}) do
    g:clear(15)
    drawDigits(g,"88",24.3,20,340,height,0)
    assert(#frame==1+2*#plate)
    local dx=frame[2+#plate][3]-frame[2][3]
    for i=2,#plate+1 do
      local a,b=frame[i],frame[i+#plate]
      for j=3,#a,2 do assert(b[j]-a[j]==dx and b[j+1]==a[j+1],"glyph drift on pixel grid") end
    end
  end
  draw()
end
local function loadApp(saved)
  if on_leave then on_leave(c) end
  if saved then prefs=saved end
  dofile(source)
  on_load(c)
  draw()
end
local function back()
  assert(key("back"),"back left the app unexpectedly")
end
local function pick(id)
  if not button(id) and button("next") then tap("next") end
  tap(id)
end
local function quick(id)
  pick("mode"..id)
  if button("editHome") then tap("editHome") end
end
local function wod(id)
  tap("wods")
  pick("wod"..id)
end
local function returnHome()
  tap("secondary") -- finished board to setup or WOD card
  back() -- timer editor returns home, a WOD card can return to its list
  if button("wod1") then back() end
  assert(button("mode1") and button("wods") and button("settings"))
end

loadApp({})
assert(visible("Settings") and c.screen.orientation=="landscape","first launch must be English and landscape")
tap("editHome"); assert(visible("Preset 1") and visible("10 min") and visible("Save")); back()
tap("settings"); tap("ru"); tap("portrait"); back(); loadApp()
assert(visible("Настройки") and c.screen.orientation=="portrait","saved preferences lost on reload")
tap("settings"); tap("landscape"); back()
checkDigitPlate()
assert(not timer and key("back")==false and visible("Настройки") and visible("HIInk"))
draw("home")
tap("settings")
draw("settings")
local function checkStepper(id,plus)
  local target=assert(button(id))
  local cx,cy=target.x+target.w//2,target.y+target.h//2
  local function hasInk(x,y)
    for _,row in ipairs(frame) do
      if row[1]=="rect" and row[6]==15 and row[7]==0 and
        x>=row[2] and x<row[2]+row[4] and y>=row[3] and y<row[3]+row[5] then return true end
    end
    return false
  end
  assert(hasInk(cx,cy) and hasInk(cx-8,cy) and hasInk(cx+8,cy))
  assert(hasInk(cx,cy-8)==plus and hasInk(cx,cy+8)==plus)
  assert(not hasInk(cx-8,cy-8) and not hasInk(cx+8,cy+8))
end
checkStepper("-prep",false)
checkStepper("+prep",true)
assert(visible("10 с"))
tap("-prep"); assert(visible("5 с")); tap("+prep"); assert(visible("10 с"))
tap("en")
back()
assert(visible("Settings"))
loadApp()
assert(visible("Settings"),"language did not survive reload")
tap("settings")
tap("ru")
back()
wod(4)
draw("wod")
back()
back()

quick(4)
draw("setup")
tap("primary")
check("Pr",10,false,"GET READY"); checkRail(8,0)
tap("primary"); check("Pr",10,false,"GET READY"); tap("primary")
advance(9999); check("Pr",1,false,"GET READY")
advance(1); check("01",20,false,"WORK")
advance(13000); check("01",7,false,"WORK"); checkSegments(false); checkLampType(); checkRail(8,1); draw("work")
tap("primary"); check("01",7,false,"WORK"); checkSegments(false); checkRail(8,1); draw("paused-work")
tap("primary"); check("01",7,false,"WORK"); checkSegments(false)
advance(7000); check("01",10,true,"REST")
advance(3000); check("01",7,true,"REST"); checkSegments(true); checkLampType(); checkRail(8,1); draw("rest")
key("up"); assert(not timer and lease==0); checkSegments(true); draw("paused-rest")
advance(20000); check("01",7,true,"REST")
key("up"); advance(7000); check("02",20,false,"WORK"); checkRail(8,2)
advance(209999); check("08",1,true,"REST")
advance(1); check("En",240,false,"FINISH"); checkRail(8,8); assert(not timer and lease==0)
returnHome()
quick(3); tap("+every"); tap("primary")
advance(10000); check("01",75,false,"WORK")
advance(150000); check("03",75,false,"WORK"); checkRail(10,3)
advance(600000); check("En",750,false,"FINISH")
returnHome()
tap("settings"); tap("-prep"); tap("-prep"); back()
quick(2); tap("primary"); check("UP",0,false,"WORK"); checkRail(0,0)
advance(12123); key("up"); advance(360000)
check("UP",12,false,"WORK"); tap("primary"); advance(900)
tap("secondary"); check("En",13,false,"FINISH")
tap("secondary"); tap("+cap"); tap("primary"); advance(62000); check("En",60,false,"TIME CAP")
returnHome()
quick(1); tap("primary"); tap("count","swipe_left"); check("00",600,false,"WORK"); checkRail(0,0)
key("down"); tap("count"); check("02",600,false,"WORK")
assert(button("count").w==800 and button("count").h>=390)
tap("undo"); check("01",600,false,"WORK")
tap("undo"); check("00",600,false,"WORK")
if button("undo") then tap("undo"); check("00",600,false,"WORK") end
key("down"); advance(2500); check("01",598,false,"WORK")
key("back"); assert(not timer); tap("secondary"); check("En",2,false,"STOPPED")
tap("primary"); check("00",600,false,"WORK"); advance(605000); check("En",600,false,"FINISH")
returnHome()
tap("settings"); tap("+prep"); back()
quick(1); tap("primary"); key("up"); tap("secondary")
assert(upvalue(on_draw,"stage")=="setup" and not timer)

-- Saved interval and preparation survive reload across a wrapping clock.
loadApp(); quick(3); ms=4294967296-1500
tap("primary"); advance(5500); check("01",75,false,"WORK")
on_resume(c); advance(74500); check("02",75,false,"WORK")
on_leave(c); assert(not timer and lease==0)

-- Load a settings file written before languages and the WOD library existed.
loadApp({["settings.txt"]="mode=3\nprep=0\nminutes=9\ncap=3\nevery=45\nemomRounds=4\ntabRounds=1"})
assert(visible("Settings") and c.screen.orientation=="landscape")
tap("settings"); tap("en"); back()
wod(1); assert(visible("Cindy")); tap("primary")
check("00",1200,false,"WORK")
tap("count"); advance(1200000); check("En",1200,false,"FINISH")
returnHome()
wod(2); assert(visible("Fran")); tap("primary"); advance(181000)
check("UP",181,false,"WORK")
key("down"); check("En",181,false,"FINISH"); returnHome()
wod(3); assert(visible("Chelsea")); tap("primary")
check("01",60,false,"WORK"); advance(60000); check("02",60,false,"WORK")
advance(1740000); check("En",1800,false,"FINISH"); returnHome()
quick(1); tap("primary"); check("00",540,false,"WORK")
advance(540000); returnHome()
quick(2); tap("primary"); advance(180000); check("En",180,false,"TIME CAP"); returnHome()
quick(3); tap("primary"); check("01",45,false,"WORK")
advance(180000); check("En",180,false,"FINISH"); returnHome()

-- Both station workouts have five contiguous work minutes, one rest minute
-- between rounds and no trailing rest after the final station.
for id=4,5 do
  wod(id)
  assert(visible(id==4 and "Fight Gone Bad" or "Hope"))
  tap("primary")
  check("01",60,false,"WORK")
  assert(visible(id==4 and "Wall-ball" or "Burpees"))
  assert(visible(id==4 and "Sumo deadlift" or "Power snatches"))
  advance(60000); check("01",60,false,"WORK")
  advance(239999); check("01",1,false,"WORK")
  advance(1); check("01",60,true,"REST"); checkRail(3,1)
  tap("score1"); tap("digit5"); tap("saveScore")
  tap("score1"); tap("digit5")
  advance(60000); check("02",60,false,"WORK")
  assert(not button("saveScore"),"unfinished entry blocked the next station")
  advance(360000); check("03",60,false,"WORK"); checkRail(3,3)
  advance(300000); check("En",1020,false,"FINISH")
  assert(visible("Points  5"))
  tap("score1"); tap("digit5"); tap("erase"); tap("digit5")
  if id==4 then draw("score") end
  tap("saveScore"); assert(visible("Points  55"))
  tap("score2"); tap("digit5"); tap("cancelScore")
  assert(visible("Points  55") and visible("1/3"),"cancel changed the saved score")
  returnHome()
end

-- Each Barbara work split ends on input. Pausing or finishing a split must
-- not allow the workout to count time spent paused or to add a sixth round.
wod(6); assert(visible("Barbara")); tap("primary")
for round=1,5 do
  local prefix=string.format("%02d",round)
  check(prefix,0,false,"WORK"); checkRail(5,round)
  advance(round*1000)
  check(prefix,round,false,"WORK")
  if round==1 then
    tap("primary"); advance(16000); tap("primary"); check(prefix,1,false,"WORK")
    key("down")
  else
    tap("count")
  end
  if round<5 then
    check(string.format("%02d",round+1),180,true,"REST"); checkRail(5,round)
    advance(180000)
  end
end
check("En",735,false,"FINISH")
assert(visible("00:01") and visible("00:03"))
tap("next"); assert(visible("00:04") and visible("00:05"))
tap("prev"); assert(visible("00:02"))
returnHome()

quick(5); tap("+stationRounds"); tap("primary"); advance(1380000); check("En",1380,false,"FINISH")
tap("next"); tap("score4"); tap("digit5"); tap("saveScore")
tap("prev"); assert(visible("Points  5") and visible("1/4")); returnHome()
quick(6); tap("primary"); advance(1000); tap("count"); check("02",180,true,"REST")
back(); tap("secondary"); returnHome()

-- Match the approved AMRAP frame through the same taps and clock as the reader.
loadApp({["settings.txt"]="prep=0\nlanguage=1"})
quick(1); tap("primary")
tap("lapKey"); tap("count"); key("down"); advance(198000)
check("03",522,false,"WORK"); checkSegments(false); draw("amrap")
assert(button("primary").h>=80 and button("lapKey").h>=80)
tap("primary"); assert(not button("count") and not button("lapKey"))
tap("primary"); tap("undo"); check("02",522,false,"WORK")
back(); tap("secondary"); returnHome()

-- Count the actual pointer releases from home, including a restarted app and a benchmark.
loadApp({["settings.txt"]="prep=0\nlanguage=1"})
tap("primary"); check("00",720,false,"WORK")
back(); tap("secondary"); returnHome()
tap("mode3"); tap("primary"); check("01",60,false,"WORK")
back(); tap("secondary"); returnHome()
tap("mode1"); tap("preset2"); tap("primary"); check("00",900,false,"WORK")
assert(visible("КРУГ") and visible("ПАУЗА") and visible("+1"),"round and pause controls must retain their labels")
loadApp(); key("up"); check("00",900,false,"WORK")
loadApp(); tap("wods"); tap("runWod4"); check("01",60,false,"WORK")
assert(visible("Fight Gone Bad"))
loadApp(); assert(visible("Fight Gone Bad")); tap("primary"); check("01",60,false,"WORK")
loadApp(); tap("mode3"); tap("editHome"); tap("fieldevery")
tap("value4"); tap("value7"); assert(not button("applyValue")); key("ok")
assert(button("eraseValue"),"invalid interval must keep the editor open")
tap("eraseValue"); tap("value5"); tap("applyValue"); assert(visible("00:45"))
tap("fieldevery"); tap("value3"); tap("value0"); back(); assert(visible("00:45"))
tap("primary"); check("01",45,false,"WORK")
loadApp(); tap("settings"); tap("fieldprep"); tap("value0"); tap("applyValue"); back()
tap("mode1"); tap("customPreset"); tap("value3"); tap("value7")
draw("number"); tap("primary"); check("00",2220,false,"WORK")
loadApp(); tap("settings"); tap("en"); back(); draw("home-en")
tap("primary"); assert(visible("ROUND") and visible("PAUSE"))

loadApp(); tap("mode2"); tap("customPreset"); tap("value1"); tap("value5"); tap("applyValue")
assert(button("wods") and not timer); tap("primary"); advance(900000); check("En",900,false,"TIME CAP")

-- Legacy settings gain classic intervals. Editing uses the same controls as other timers.
loadApp({["settings.txt"]="mode=4\nprep=0\ntabRounds=2\nlanguage=1"})
assert(visible("2 × 20 / 10 с"))
tap("editHome"); tap("+tabWork"); tap("fieldtabWork"); tap("value3"); tap("value5"); tap("applyValue")
tap("-tabRest"); tap("savePreset"); loadApp(); assert(visible("2 × 35 / 9 с"))
tap("primary"); check("01",35,false,"WORK")
advance(35000); check("01",9,true,"REST"); tap("primary"); advance(8000)
tap("primary"); check("01",9,true,"REST"); advance(9000); check("02",35,false,"WORK")
advance(35000); check("02",9,true,"REST"); advance(9000); check("En",88,false,"FINISH")
returnHome(); tap("editHome"); tap("fieldtabRest"); tap("value0"); tap("applyValue")
tap("fieldtabWork"); tap("value0"); assert(not button("applyValue")); back()
tap("primary"); advance(35000); check("02",35,false,"WORK"); advance(35000); check("En",70,false,"FINISH")
loadApp({["settings.txt"]="mode=4\norientation=2\nlanguage=2"})
assert(visible("Adjust") and visible("8 × 20 / 10 s"))
tap("editHome"); assert(visible("Work") and visible("Rest") and visible("Rounds")); draw("portrait-tabata-adjust")

local names={"Cindy","Fran","Chelsea","Fight Gone Bad","Hope","Barbara",
  "Helen","Grace","Isabel","Annie","Angie","Mary"}
for id,name in ipairs(names) do
  loadApp({["settings.txt"]="prep=0\nlanguage=1"})
  wod(id); assert(visible(name) and not timer)
  back(); assert(button("runWod"..id)); tap("runWod"..id); assert(visible(name) and timer)
  if id>=7 then
    if name=="Mary" then
      check("00",1200,false,"WORK"); tap("count"); check("01",1200,false,"WORK")
    else
      check("UP",0,false,"WORK"); advance(1000); check("UP",1,false,"WORK")
    end
  end
  loadApp(); assert(visible(name)); key("up"); assert(visible(name) and timer)
end

loadApp({["settings.txt"]="prep=0\nlanguage=1"})
assert(c.screen.orientation=="landscape")
tap("settings"); tap("portrait")
assert(visible("Портретная") and c.screen.width==480)
draw("portrait-settings")
back(); loadApp(); assert(c.screen.orientation=="portrait")
c.screen:set_orientation("landscape"); on_resume(c); draw()
assert(c.screen.orientation=="portrait")
draw("portrait-home")
quick(4); tap("primary"); advance(20000)
check("01",10,true,"REST"); checkLampType(); checkRail(8,1); draw("portrait-rest")
on_leave(c); assert(not timer and lease==0)
loadApp(); tap("settings"); tap("landscape"); assert(c.screen.width==800)
back(); loadApp(); assert(c.screen.orientation=="landscape")
loadApp({["settings.txt"]="orientation=9\nlanguage=9"}); assert(c.screen.orientation=="landscape" and visible("Settings"))

loadApp({["settings.txt"]="orientation=2\nprep=0\ntabRounds=30"})
quick(4); tap("primary"); checkRail(30,1)
advance(29*30000); checkRail(30,30)
tap("primary"); tap("secondary"); checkRail(0,0)

for orientation=1,2 do
  for language=1,2 do
    loadApp({["settings.txt"]="language="..language.."\norientation="..orientation})
    for mode=1,6 do
      tap("mode"..mode)
      if button("editHome") then tap("editHome"); back() end
      tap("customPreset"); back()
    end
    tap("settings"); assert(button("-prep") and button("portrait")); back()
    tap("wods"); assert(not button("prev") and visible("1 / 2"))
    for i,name in ipairs(names) do
      if i==7 then
        tap("next"); assert(visible("2 / 2") and not button("next"))
        draw(orientation==2 and "portrait-library" or "library")
      end
      tap("wod"..i); assert(visible(name)); back()
    end
    tap("prev"); assert(button("wod1")); back()
  end
end
-- All board titles go through the same native text call, including the original AMRAP mockup.
for _,sample in ipairs({{1,"AMRAP"},{3,"EMOM"},{4,"Tabata"}}) do
  loadApp({["settings.txt"]="prep=0"})
  tap("mode"..sample[1]); tap("primary")
  local matches=0
  for _,row in ipairs(frame) do
    if row[1]=="text" and row[4]==sample[2] then
      assert(row[5]=="large"); matches=matches+1
    end
  end
  assert(matches==1,"board title must be a single native label")
end
for _,face in ipairs(require("panel_font")) do
  for name in pairs(face.widths) do assert(name=="WORK" or name=="REST") end
end
-- Follow the same Tabata through the phases, checking each request before presentation.
loadApp({["settings.txt"]="mode=4\nprep=5"})
assert(not frameDeferral)
tap("primary"); assert(frameDeferral)
advance(5000); check("01",20,false,"WORK"); assert(frameDeferral)
tap("primary"); assert(not frameDeferral and not timer)
tap("primary"); assert(frameDeferral)
advance(19000); check("01",1,false,"WORK"); assert(frameDeferral)
advance(1000); check("01",10,true,"REST"); assert(not frameDeferral)
advance(10000); check("02",20,false,"WORK"); assert(frameDeferral)
advance(210000); check("En",240,false,"FINISH"); assert(not frameDeferral and not timer)

-- A host without deferral support still advances the board normally.
local deferFullRefresh=c.defer_full_refresh
c.defer_full_refresh=nil
tap("primary"); advance(5000); check("01",20,false,"WORK")
c.defer_full_refresh=deferFullRefresh

-- Ignored input must not wake the e-ink panel or reschedule the next tick.
loadApp({["settings.txt"]="prep=0"})
tap("primary")
local previousAlarm,previousRedraws=timer,redraws
tap("count","swipe_left")
on_input(c,{type="key",key="unknown",phase="up"})
assert(timer==previousAlarm and redraws==previousRedraws)
tap("count"); assert(redraws==previousRedraws+1)
check("01",720,false,"WORK")
-- Read only the text inside the actual touch target and check its margins.
local function chipText(id)
  local b=assert(button(id))
  local lines={}
  for _,row in ipairs(frame) do
    if row[1]=="text" and row[3]>=b.y and row[3]<b.y+b.h then
      local width=c.fonts[row[5]]:measure(row[4])
      if math.abs(row[2]+width/2-b.x-b.w/2)<2 then
        assert(row[2]>=b.x+3 and row[2]+width<=b.x+b.w-3)
        assert(row[3]+c.fonts[row[5]].line_height<=b.y+b.h)
        lines[#lines+1]=row[4]
      end
    end
  end
  return table.concat(lines,"|")
end
for orientation=1,2 do
  for language=1,2 do
    loadApp({["settings.txt"]="orientation="..orientation.."\nlanguage="..language,
             ["presets.txt"]="1=90\n7=30,180\n10=300,300,30\n13=9,9,180,300\n16=15,300"})
    local expected=language==1 and "90 мин" or "90 min"
    assert(chipText("preset1")==expected)
    tap("mode2"); assert(chipText("preset1"):match(language==1 and "^Без лим" or "^No cap"))
    tap("mode3"); assert(chipText("preset1")=="30×3:00")
    tap("mode4"); local title=chipText("preset1")
    assert(title=="30×300/300" or title=="30|300/300")
    assert(chipText("preset2")=="8×20/10")
    tap("mode5"); assert(chipText("preset1")=="9×9|180/300")
    tap("mode6"); assert(chipText("preset1")=="15·5:00")
  end
end

-- Three quick buttons restore complete presets. Equal round counts stay distinct.
loadApp({["settings.txt"]="mode=4\nprep=0"})
assert(not button("savedPresets"))
tap("preset1"); tap("editHome"); assert(visible("Preset 1") and visible("Save"))
tap("fieldtabRounds"); tap("value8"); tap("applyValue")
tap("+tabWork"); tap("-tabRest"); tap("savePreset")
assert(button("mode4") and visible("8 × 21 / 9 s"))
assert(chipText("preset1")=="8×21/9" and chipText("preset2")=="8×20/10")
tap("preset2"); assert(visible("8 × 20 / 10 s"))
tap("preset1"); loadApp(); tap("editHome"); assert(visible("Preset 1"))
tap("+tabWork"); back(); assert(visible("8 × 21 / 9 s"))
tap("editHome"); tap("+tabWork"); loadApp(); assert(visible("8 × 21 / 9 s"))
tap("preset3"); assert(visible("12 × 20 / 10 s"))

-- Starting a draft or choosing Custom changes the current workout only.
tap("editHome"); tap("+tabWork"); tap("primary"); check("01",21,false,"WORK")
loadApp(); tap("editHome"); assert(visible("Custom settings")); back()
tap("preset3"); assert(visible("12 × 20 / 10 s"))
tap("customPreset"); tap("value6"); tap("applyValue")
tap("editHome"); assert(visible("Done") and not visible("Save")); tap("+tabWork"); tap("savePreset")
loadApp(); assert(visible("6 × 21 / 10 s"))
tap("preset1"); assert(visible("8 × 21 / 9 s"))

-- Old saved slots appear on their corresponding buttons. Bad records fall back to factory values.
loadApp({["settings.txt"]="language=1\norientation=2",["presets.txt"]="1=25\n2=0\n3=8,9\n10=20,10\n19=9"})
assert(visible("25 мин") and visible("15 мин") and visible("20 мин"))
tap("preset1"); tap("editHome"); tap("+minutes")
local write=c.storage.write
c.storage.write=function() return nil,"full" end
tap("savePreset"); assert(visible("Ошибка сохранения") and button("savePreset"))
c.storage.write=write
back(); tap("primary"); advance(10000); check("00",1500,false,"WORK")
loadApp(); tap("editHome"); tap("+minutes"); tap("savePreset")
loadApp(); assert(visible("26 мин")); tap("mode4"); tap("preset1"); assert(visible("4 × 20 / 10 с"))

-- Identical migrated snapshots retain the selected slot across a restart.
loadApp({["settings.txt"]="prep=0",["presets.txt"]="1=15\n2=15"})
tap("preset2"); loadApp(); tap("editHome"); assert(visible("Preset 2"))
tap("+minutes"); tap("savePreset")
tap("preset1"); tap("primary"); check("00",900,false,"WORK")
loadApp(); tap("preset2"); tap("primary"); check("00",960,false,"WORK")

-- Every mode can replace a factory button and start from the saved value after restart.
for m,field in ipairs({"minutes","cap","every","tabWork","stationSecs","splitRest"}) do
  loadApp({["settings.txt"]="mode="..m.."\nprep=0"})
  tap("preset3"); tap("editHome"); tap("+"..field); tap("savePreset")
  local stored=assert(prefs["presets.txt"])
  assert(stored:match("^"..(3*m).."=") and not stored:find("\n"))
  tap("preset1"); loadApp(); tap("preset3"); tap("editHome"); assert(visible("Preset 3"))
  tap("primary"); assert(timer)
end
print("PASS: six timers, twelve WODs, native titles, preset storage, controls, languages and orientations.")
