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
local c = {screen={width=800,height=480},fonts={},device={},clock={},storage={},json={}}
function c.screen:set_orientation(value)
  assert(value=="landscape" or value=="portrait")
  self.orientation=value
  self.width=value=="portrait" and 480 or 800
  self.height=value=="portrait" and 800 or 480
end
function c.clock:millis() return ms % 4294967296 end
function c.clock:now()
  return {valid=true,year=2026,month=12,day=1,hour=10,minute=(ms//60000)%60,second=(ms//1000)%60}
end
function c.storage:read(key)
  if prefs[key]==nil then return nil,"not_found" end
  return prefs[key]
end
function c.storage:write(key,value)
  assert(type(value)=="string")
  prefs[key]=value
  return true
end
function c.storage:list()
  local names={}
  for k in pairs(prefs) do names[#names+1]=k end
  return names
end
-- XTApp JSON accepts string-keyed objects and dense arrays. Each decode returns
-- fresh tables, like a device reading the serialized value after relaunch.
local encoded={}
local function jsonCopy(value)
  local kind=type(value)
  if kind~="table" then
    assert(kind=="string" or kind=="boolean" or kind=="number" and math.abs(value)<math.huge)
    return value
  end
  local copy,count,maxIndex,object={},0,0,false
  for k,v in pairs(value) do
    if type(k)=="number" then
      assert(k>=1 and k%1==0,"invalid JSON array index")
      maxIndex=math.max(maxIndex,k)
    else
      assert(type(k)=="string","invalid JSON key")
      object=true
    end
    copy[k]=jsonCopy(v)
    count=count+1
  end
  assert(maxIndex==0 or not object and maxIndex==count,"mixed or sparse JSON array")
  return copy
end
function c.json:encode(value)
  encoded[#encoded+1]=jsonCopy(value)
  return tostring(#encoded)
end
function c.json:decode(token)
  local stored=encoded[tonumber(token)]
  if stored==nil then return nil,"invalid JSON" end
  return jsonCopy(stored)
end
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
function g:pattern(x,y,w,h,o)
  assert(o.kind=="dot" and o.density==50)
  frame[#frame+1]={"checker",o.color,x,y,w,h}
end
function g:line(x1,y1,x2,y2,o)
  assert(x1+y1==x2+y2 and (x1+y1)%2==0,"checker mask must clear alternate diagonals")
  frame[#frame+1]={"line",o.color,x1,y1,x2,y2}
end
function g:polygon(points,o)
  assert(#points>=6 and #points<=256 and #points%2==0)
  for i=1,#points,2 do
    assert(points[i]>=0 and points[i]<=c.screen.width and points[i+1]>=0 and points[i+1]<=c.screen.height)
  end
  if o.fill then
    frame[#frame+1]={"polygon",o.color,table.unpack(points)}
  else
    assert(o.line_width>=1 and o.line_width%1==0)
    frame[#frame+1]={"outlinePolygon",o.color,o.line_width,table.unpack(points)}
  end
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
  -- The prefix and time share a baseline and cap height in either polarity.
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
    if row[1]=="polygon" or row[1]=="outlinePolygon" then
      local first=row[1]=="polygon" and 3 or 4
      local group=row[first]<260 and 1 or 2
      if row[1]=="outlinePolygon" then
        assert(group==1 and row[3]==1,"only the counter has a one-pixel outline")
      end
      assert(row[2]==ink)
      for i=first+1,#row,2 do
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
    local lit={}
    for _,id in ipairs(font.glyphs[ch].paths) do
      assert(parts[id],"unexpected segment in "..ch)
      lit[id]=true
    end
    -- Plate order is NW N NE, UL UR, ML M MR, LL LR, SW S SE.
    local middle=lit[plate[7]]
    assert(lit[plate[6]]==(middle or (lit[plate[4]] and lit[plate[9]])),"left joint "..ch)
    assert(lit[plate[8]]==(middle or (lit[plate[5]] and lit[plate[10]])),"right joint "..ch)
    if ("017U"):find(ch,1,true) then assert(not middle,"unexpected crossbar "..ch) end
  end
  local drawDigits=upvalue(upvalue(on_draw,"board"),"drawDigits")
  -- The fallback covers the same screen-aligned checkerboard at odd and even origins.
  local maskCounter=upvalue(drawDigits,"maskCounter")
  for _,x in ipairs({10,11}) do
    local y,w,h=7,6,5
    g:clear(15)
    maskCounter({line=g.line},x,y,w,h,0)
    local pixels={}
    for i=2,#frame do
      local tag,color,left,bottom,right,top=table.unpack(frame[i])
      assert(tag=="line" and color==0 and left>=x and right<x+w and top>=y and bottom<y+h)
      for px=left,right do
        local py=bottom-(px-left)
        pixels[(py-y)*w+(px-x)]=true
      end
    end
    for py=y,y+h-1 do
      for px=x,x+w-1 do
        assert((pixels[(py-y)*w+(px-x)]==true)==((px+py)%2==0))
      end
    end
  end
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
  local time=" 08:42"
  local timePaths=0
  for ch in time:gmatch(".") do timePaths=timePaths+#font.glyphs[ch].paths end
  -- Exercise the full board, portrait board and small finish display.
  for _,size in ipairs({{730,170},{438,102},{216,56}}) do
    for _,prefix in ipairs({"03","UP","Pr","En"}) do
      for _,fg in ipairs({0,15}) do
        g:clear(15-fg)
        drawDigits(g,prefix..time,20,30,size[1],size[2],fg,#prefix)
        local i=2
        for ch in prefix:gmatch(".") do
          local count=#font.glyphs[ch].paths
          for j=i,i+count-1 do
            assert(frame[j][1]=="polygon" and frame[j][2]==fg,"counter segment fill")
          end
          local mask=frame[i+count]
          assert(mask[1]=="checker" and mask[2]==15-fg,"checker mask in background ink")
          for j=i,i+count-1 do
            local fill,edge=frame[j],frame[j+count+1]
            assert(edge[1]=="outlinePolygon" and edge[2]==fg and edge[3]==1,"counter outline")
            for k=3,#fill do assert(fill[k]==edge[k+1],"outline follows the filled segment") end
          end
          i=i+2*count+1
        end
        assert(#frame-i+1==timePaths,"one solid polygon per time segment")
        for j=i,#frame do
          local row=frame[j]
          assert(row[1]=="polygon" and row[2]==fg,"solid time and colon")
        end
      end
    end
  end
  draw()
end
local function loadApp(saved,abrupt)
  if on_leave and not abrupt then on_leave(c) end
  timer,lease=nil,0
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
local function setResultNumber(field,digits)
  tap("result:field:"..field)
  for d in digits:gmatch(".") do tap("result:key:"..d) end
  tap("result:key:ok")
end
local function summaryText()
  local pages={}
  repeat
    local lines={}
    for _,row in ipairs(frame) do
      if row[1]=="text" then lines[#lines+1]=row[4] end
    end
    pages[#pages+1]=table.concat(lines,"\n")
    if not button("next") then break end
    assert(#pages<40,"summary next button did not reach the last page")
    tap("next")
  until false
  while button("prev") do tap("prev") end
  return table.concat(pages,"\n")
end
local function contains(text,...)
  for _,expected in ipairs({...}) do
    assert(text:find(expected,1,true),"Missing '"..expected.."' in:\n"..text)
  end
end
local function displayedDigits()
  local polygons={}
  for _,row in ipairs(frame) do
    if row[1]=="polygon" or row[1]=="outlinePolygon" then polygons[#polygons+1]=table.concat(row,",") end
  end
  assert(#polygons>0,"summary timer digits missing")
  return table.concat(polygons,"\n")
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
  assert(visible(id==4 and "Next · Wall-ball" or "Next · Burpees"))
  tap("score1"); tap("digit5"); tap("saveScore")
  tap("score1"); tap("digit5")
  advance(60000); check("02",60,false,"WORK")
  assert(not button("saveScore"),"unfinished entry blocked the next station")
  advance(360000); check("03",60,false,"WORK"); checkRail(3,3)
  advance(300000); check("En",1020,false,"FINISH")
  contains(summaryText(),"Round 1     5","Round 2     —")
  tap("editResult"); setResultNumber("round1","55")
  if id==4 then draw("score") end
  tap("result:save"); contains(summaryText(),id==4 and "55 points" or "55 reps","Round 1     55 · timer: 5")
  tap("editResult"); tap("result:roundNext"); setResultNumber("round2","80"); tap("result:cancel")
  local afterCancel=summaryText()
  contains(afterCancel,"55"); assert(not afterCancel:find("80",1,true),"cancel changed the saved score")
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
    assert(visible("Next · Round "..(round+1)))
    advance(180000)
  end
end
check("En",735,false,"FINISH")
assert(visible("00:01") and visible("00:02"))
tap("next"); assert(visible("00:03") and visible("00:05"))
tap("prev"); assert(visible("00:02"))
returnHome()

quick(5); tap("+stationRounds"); tap("primary"); advance(1380000); check("En",1380,false,"FINISH")
tap("editResult")
for i=1,3 do tap("result:roundNext") end
setResultNumber("round4","5"); tap("result:save")
contains(summaryText(),"5 points","Rounds scored  1/4","Round 4     5 · timer: —"); returnHome()
quick(6); tap("primary"); advance(1234); tap("count"); check("02",180,true,"REST")
-- Each new split starts its own second at the tap, including the rest countdown.
assert(timer.due==ms+1000,"rest tick must use the split clock")
advance(179000); check("02",1,true,"REST")
assert(timer.due==ms+1000,"switch to work when the full rest expires")
advance(1000); check("02",0,false,"WORK")
advance(375); tap("primary"); advance(2000); tap("primary")
assert(timer.due==ms+625,"resume on the next second of this split")
advance(625); check("02",1,false,"WORK")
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
tap("value0"); assert(not button("applyValue")); key("ok")
assert(button("eraseValue"),"invalid interval must keep the editor open")
tap("eraseValue"); assert(not button("applyValue"))
tap("value4"); tap("value5"); tap("applyValue"); assert(visible("00:45"))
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
    if name=="Helen" then
      check("01",0,false,"WORK"); checkRail(3,1)
      advance(1000); tap("count"); check("02",1,false,"WORK")
    elseif name=="Mary" then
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
    tap("history")
    assert(visible(language==1 and "История пока пуста" or "No workouts yet") and not button("entry1"))
    back()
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

-- Exact values survive editing, saving a preset, and loading the app again.
loadApp({["settings.txt"]="mode=3\nprep=0\nlanguage=2"})
tap("preset2"); tap("editHome"); tap("fieldevery")
assert(visible("1–3600 s") and visible("buttons ±15"))
tap("value2"); tap("value3"); tap("applyValue"); tap("savePreset")
assert(prefs["settings.txt"]:match("every=23\n") or prefs["settings.txt"]:match("every=23$"))
loadApp(); tap("preset1"); tap("preset2"); tap("editHome")
assert(visible("00:23"))
tap("-every"); assert(visible("00:15")); tap("-every"); assert(visible("00:01")); back()
tap("editHome"); tap("+every"); assert(visible("00:30"))
tap("+every"); assert(visible("00:45")); tap("-every"); assert(visible("00:30")); back()
tap("primary"); check("01",23,false,"WORK"); advance(23000); check("02",23,false,"WORK")

-- A cap-only saved slot gains the default round goal. Editing the slot preserves both fields.
loadApp({["settings.txt"]="mode=2\nprep=5\nlanguage=2",["presets.txt"]="4=15"})
tap("preset1"); tap("editHome"); assert(visible("15 min") and visible("No goal"))
tap("fieldtimeRounds"); tap("value5"); tap("applyValue"); tap("savePreset")
loadApp(); tap("preset1"); tap("primary"); check("Pr",5,false,"GET READY"); checkRail(5,0)
advance(5000); check("01",0,false,"WORK"); checkRail(5,1)
assert(visible("Current round 1 of 5") and not button("undo"))
advance(100000); key("down"); check("02",100,false,"WORK")
advance(20000); tap("lapKey"); tap("primary"); advance(50000)
tap("undo"); check("02",120,false,"WORK"); checkRail(5,2)
assert(visible("Current round 2 of 5")); tap("primary")
advance(100000); tap("count"); advance(200000); key("down"); advance(200000); tap("count")
checkRail(5,5); check("05",620,false,"WORK"); assert(visible("Current round 5 of 5"))
advance(202000); tap("lapKey"); check("En",822,false,"FINISH")
local function checkSplits(expected)
  local splits=upvalue(upvalue(on_draw,"face"),"splits")
  assert(#splits==#expected)
  for i,t in ipairs(expected) do assert(splits[i]==t,"incorrect split "..i) end
end
checkSplits({100000,120000,200000,200000,202000})
assert(not button("count") and not button("undo"))
tap("primary"); advance(5000)
for i=1,4 do advance(150000); tap("count") end
advance(300000); check("En",900,false,"TIME CAP"); checkSplits({150000,150000,150000,150000})
local capDigits=displayedDigits()
tap("editResult"); setResultNumber("rounds","3"); setResultNumber("extra","8"); tap("result:save")
local capped=summaryText()
contains(capped,"TIME CAP","3 rounds + 8 reps","Marks: 4","Recorded rounds: 3","Interval 4","02:30")
assert(displayedDigits()==capDigits)
loadApp(); tap("history"); tap("entry2")
contains(summaryText(),"TIME CAP","3 rounds + 8 reps","Marks: 4","Recorded rounds: 3","02:30")
assert(displayedDigits()==capDigits)

-- Removing a mark in AMRAP restores the beginning of that round for the next split.
for orientation=1,2 do
  for language=1,2 do
    local ru=language==1
    loadApp({["settings.txt"]="mode=1\nprep=0\norientation="..orientation.."\nlanguage="..language})
    tap("primary"); assert(not button("undo"))
    advance(80000); key("down")
    assert(visible(ru and "Круг 1 · 01:20" or "Lap 1 · 01:20"))
    assert(visible(ru and "Отменить" or "Undo"))
    local undo=assert(button("undo"))
    assert(undo.w>=44 and undo.h>=44 and undo.x>=button("lapKey").x+button("lapKey").w)
    assert(undo.x+undo.w<=button("primary").x)
    tap("primary"); advance(35000); tap("primary")
    advance(75000); tap("count")
    assert(visible(ru and "на 5 с быстрее" or "5 s faster"))
    draw("pace-"..orientation.."-"..language)
    advance(75000); tap("lapKey"); assert(visible(ru and "тот же темп" or "same pace"))
    tap("undo"); assert(visible(ru and "на 5 с быстрее" or "5 s faster"))
    advance(6000); tap("count"); assert(visible(ru and "на 6 с медленнее" or "6 s slower"))
    tap("primary"); tap("undo"); tap("undo"); tap("undo")
    assert(not button("undo") and not visible("01:20"))
    loadApp({["settings.txt"]="mode=4\nprep=0\ntabRounds=2\norientation="..orientation.."\nlanguage="..language})
    tap("primary"); advance(20000)
    assert(visible(ru and "Дальше · Раунд 2" or "Next · Round 2"))
    advance(30000)
    assert(visible(ru and "Дальше · Финиш" or "Next · Finish"))
    advance(10000); check("En",60,false,"FINISH")
    loadApp({["settings.txt"]="mode=5\nprep=0\nstations=2\nstationSecs=1\nstationRest=4\nstationRounds=2\norientation="..orientation.."\nlanguage="..language})
    tap("primary"); advance(2000)
    local nextStation=ru and "Дальше · Станция 1" or "Next · Station 1"
    assert(visible(nextStation) and button("score1"))
    advance(3999); assert(visible(nextStation)); advance(1); check("02",1,false,"WORK")
    loadApp({["settings.txt"]="mode=6\nprep=0\nsplitRounds=3\nsplitRest=10\norientation="..orientation.."\nlanguage="..language})
    tap("primary"); advance(80000); key("down"); advance(10000)
    advance(75000); tap("count")
    assert(visible(ru and "на 5 с быстрее" or "5 s faster"))
    assert(visible(ru and "Дальше · Раунд 3" or "Next · Round 3"))
  end
end
loadApp({["settings.txt"]="mode=1\nprep=0"})
tap("primary"); advance(12000); tap("count"); advance(16000); tap("lapKey")
tap("undo"); advance(3000); key("down"); checkSplits({12000,19000})
for i=3,99 do tap("count") end
check("99",689,false,"WORK")
local lastMark=prefs["history-000001.json"]
tap("count")
assert(prefs["history-000001.json"]==lastMark,"the hundredth tap must not rewrite workout history")
tap("undo"); check("98",689,false,"WORK")
tap("lapKey"); check("99",689,false,"WORK")

-- Every mode can replace a factory button and start from the saved value after restart.
for m,field in ipairs({"minutes","cap","every","tabWork","stationSecs","splitRest"}) do
  loadApp({["settings.txt"]="mode="..m.."\nprep=0"})
  tap("preset3"); tap("editHome"); tap("+"..field); tap("savePreset")
  local stored=assert(prefs["presets.txt"])
  assert(stored:match("^"..(3*m).."=") and not stored:find("\n"))
  tap("preset1"); loadApp(); tap("preset3"); tap("editHome"); assert(visible("Preset 3"))
  tap("primary"); assert(timer)
end

-- Canceling during preparation leaves no workout on disk. A spontaneous exit
-- during preparation has the same effect even when the host never calls on_leave.
loadApp({["settings.txt"]="mode=1\nprep=10"})
tap("primary"); advance(3000); key("up"); tap("secondary")
loadApp(); tap("history"); assert(visible("No workouts yet")); back()
tap("primary"); advance(4000); loadApp(nil,true)
tap("history"); assert(visible("No workouts yet")); back()

-- AMRAP statistics refer only to completed, measured intervals. The second
-- mark is undone before the pause, so both operations affect the expected pace.
loadApp({["settings.txt"]="mode=1\nminutes=5\nprep=5"})
tap("primary"); advance(5000); advance(70000); tap("count")
advance(20000); tap("lapKey"); tap("undo"); tap("primary"); advance(31000); tap("primary")
advance(55000); key("down"); advance(80000); tap("lapKey"); advance(75000)
check("En",300,false,"FINISH")
local function checkAmrapSummary()
  local view=summaryText()
  contains(view,"2026/12/01","Rounds: 3","01:15 / 01:10","Round 1     01:10","Round 2     01:15",
    "Round 3     01:20","Unfinished round  01:15")
  assert(not view:find("Round 4",1,true))
end
checkAmrapSummary()
loadApp(); tap("history"); tap("entry1"); checkAmrapSummary()
assert(visible("Record result"))
tap("editResult"); setResultNumber("rounds","0"); setResultNumber("extra","4")
tap("result:save")
contains(summaryText(),"0 rounds + 4 reps","Marks: 3","Recorded rounds: 0","Interval 3     01:20")
back(); assert(button("entry1") and not button("entry2")); back()

-- No marks is a valid result. Stopping a session and losing power during one
-- retain different statuses, even across a second launch.
do
  loadApp({["settings.txt"]="mode=1\nminutes=1\nprep=0\norientation=2"})
  tap("primary")
  local function counterCell()
    for _,row in ipairs(frame) do if row[1]=="checker" then return row end end
    error("missing segmented counter")
  end
  local live=counterCell()
  advance(60000)
  local finish=counterCell()
  assert(finish[3]==live[3] and finish[5]==live[5] and finish[6]==live[6],
    "portrait En must use the live dial's segment size and left margin")
  assert(finish[4]>=74+c.fonts.large.line_height,"finish dial overlaps status")
  local finishedDigits=displayedDigits()
  tap("editResult"); back(); assert(displayedDigits()==finishedDigits)
  loadApp(); tap("history"); tap("entry1"); assert(displayedDigits()==finishedDigits)
end
loadApp({["settings.txt"]="mode=1\nminutes=1\nprep=0"})
tap("primary"); advance(60000); contains(summaryText(),"Rounds: 0")
tap("primary"); advance(13000); tap("primary"); tap("secondary")
contains(summaryText(),"Stopped","00:13")
tap("primary"); advance(10000); tap("count"); advance(10000); loadApp(nil,true)
tap("history"); assert(button("entry1") and button("entry2") and button("entry3"))
assert(button("entry3").y<button("entry2").y and button("entry2").y<button("entry1").y)
tap("entry3"); contains(summaryText(),"Interrupted","Rounds: 1","00:10"); back()
tap("entry2"); contains(summaryText(),"Stopped","00:13"); back()
loadApp(); tap("history"); assert(button("entry3") and not button("entry4")); back()
-- A graceful exit records the last elapsed time at the moment of leaving.
tap("primary"); advance(18000); loadApp(); tap("history"); tap("entry4")
contains(summaryText(),"Interrupted","00:18"); back(); back()
-- All entries are reachable after the first page fills. A repeat creates a
-- distinct workout even when its date and settings match the previous one.
for i=5,14 do
  tap("primary"); advance(60000)
  if i<14 then returnHome() end
end
loadApp(); tap("history"); assert(button("entry14") and button("next") and not button("prev"))
while not button("entry1") do tap("next") end
assert(not button("next")); tap("entry1"); contains(summaryText(),"Rounds: 0")
tap("editResult"); setResultNumber("rounds","3"); tap("result:save")
back(); while button("prev") do tap("prev") end; assert(button("entry14"))

-- Back from pause stops a free For Time; its usual in-workout Finish keeps
-- a separate completion status for the same elapsed time.
loadApp({["settings.txt"]="mode=2\nprep=0"})
tap("primary"); advance(17000); back(); back()
loadApp(); tap("history"); tap("entry1"); contains(summaryText(),"Stopped","00:17"); back(); back()
tap("primary"); advance(17000); key("down"); contains(summaryText(),"Finish","00:17")

-- The same WOD-specific form opens from the finish and from history. Changing
-- the athlete's score never changes the seven original timer marks.
loadApp({["settings.txt"]="language=2\nprep=0"})
wod(1); tap("primary")
for i=1,7 do advance(70000); tap("count") end
advance(710000); check("En",1200,false,"FINISH")
tap("editResult"); setResultNumber("rounds","8")
tap("result:movement"); tap("result:move:2"); setResultNumber("movementReps","7")
assert(visible("8 rounds + 12 reps")); tap("result:save")
local function checkCindy()
  local view=summaryText()
  contains(view,"Cindy","8 rounds + 12 reps","Marks: 7","Recorded rounds: 8","01:10","Interval 7")
  assert(not view:find("Interval 8",1,true))
end
checkCindy(); loadApp(); tap("history"); tap("entry1"); checkCindy()
tap("editResult"); assert(visible("8 rounds + 12 reps"))
setResultNumber("rounds","0"); tap("result:cancel"); checkCindy()
tap("editResult"); tap("result:movement"); tap("result:move:2"); setResultNumber("movementReps","0")
assert(visible("8 rounds + 5 reps")); tap("result:save")
loadApp(); tap("history"); tap("entry1"); contains(summaryText(),"8 rounds + 5 reps","Marks: 7","Interval 7")

-- A free EMOM can be scored by weight. A saved zero, a fractional value and
-- a blank field remain distinct when the history form is reopened.
loadApp({["settings.txt"]="mode=3\nprep=0\nemomRounds=1\nevery=15"})
tap("primary"); advance(15000); loadApp(); tap("history"); tap("entry1"); tap("editResult")
tap("result:kind:kg"); setResultNumber("amount","0"); tap("result:save")
assert(visible("0 kg"))
tap("editResult"); setResultNumber("amount","82.5"); assert(visible("82.5 kg")); tap("result:save")
loadApp(); tap("history"); tap("entry1"); assert(visible("82.5 kg"))
tap("editResult"); tap("result:field:amount"); tap("result:key:clear"); tap("result:key:ok")
tap("result:save"); loadApp(); tap("history"); tap("entry1"); tap("editResult")
assert(visible("Weight (kg)   —") and not visible("0 kg"))

-- A failed write must leave the saved result intact, keep the draft, and retry once.
loadApp({["settings.txt"]="mode=1\nminutes=1\nprep=0"})
tap("primary"); advance(60000); tap("editResult"); setResultNumber("rounds","2"); tap("result:save")
tap("editResult"); setResultNumber("rounds","4")
local writeHistory=c.storage.write
c.storage.write=function() return nil,"io_error" end
tap("result:save"); assert(button("retrySave") and visible("Save failed"))
c.storage.write=writeHistory
tap("retrySave"); contains(summaryText(),"4 rounds")
loadApp(); tap("history"); assert(button("entry1") and not button("entry2"))
tap("entry1"); contains(summaryText(),"4 rounds")

-- A canceled result edit must leave a failed finish checkpoint available for retry.
loadApp({["settings.txt"]="mode=1\nminutes=1\nprep=0"})
tap("primary")
c.storage.write=function() return nil,"limit_exceeded" end
advance(60000)
assert(button("retrySave"))
tap("editResult")
tap("result:cancel")
assert(button("retrySave"),"Cancel hid a pending finish checkpoint")
c.storage.write=writeHistory
tap("retrySave")
loadApp(nil,true); tap("history")
assert(button("entry1") and not button("entry2"))
tap("entry1"); contains(summaryText(),"Finish","Rounds: 0")

-- Repeat the selected older attempt, independently of both the latest record
-- and the timer currently selected on the home screen.
do
  loadApp({["settings.txt"]="mode=2\ncap=15\ntimeRounds=0\nprep=0\nlanguage=1"})
  tap("primary"); advance(822000); tap("secondary")
  tap("primary"); advance(810000); tap("secondary")
  loadApp(); tap("mode3"); tap("history"); tap("entry1")
  tap("repeatHistory"); assert(not timer and visible("15 мин"))
  back(); assert(button("repeatHistory")); tap("repeatHistory"); tap("primary")
  advance(798000); tap("secondary")
  contains(summaryText(),"13:42","13:18","Быстрее на 24 с")
  loadApp(); tap("history"); tap("entry3")
  contains(summaryText(),"13:42","13:18","Быстрее на 24 с")
  local store=require("history").open(c)
  local original,latest=store:get(1),store:get(3)
  assert(store:count()==3 and latest.repeatOf==1 and original.ms==822000 and #original.splits==0)
  back(); tap("entry1"); tap("repeatHistory"); tap("+cap"); tap("primary")
  advance(798000); tap("secondary")
  local view=summaryText()
  contains(view,"13:42","13:18"); assert(not view:find("Быстрее",1,true))
  loadApp(); tap("history"); tap("entry1"); tap("repeatHistory"); tap("primary")
  advance(900000); tap("editResult")
  setResultNumber("rounds","3"); setResultNumber("extra","8"); tap("result:save")
  view=summaryText(); contains(view,"TIME CAP","3 круга + 8 повторов","13:42")
  assert(not view:find("Быстрее",1,true))
  store=require("history").open(c)
  latest=store:get(1); latest.setup=nil; assert(store:save(latest))
  loadApp(); tap("history"); tap("next"); tap("entry1")
  assert(visible("Финиш") and button("repeatHistory"))
  tap("repeatHistory"); assert(visible("Проверьте параметры") and not timer)
  tap("primary"); advance(17000); tap("secondary")
  local legacyView=summaryText()
  contains(legacyView,"13:42","00:17")
  assert(not legacyView:find("Быстрее",1,true))
end

-- A named WOD keeps its identity and format when today's home selection changes.
do
  for i,recipe in ipairs(require("workouts")) do
    loadApp({["settings.txt"]="prep=0\nlanguage=2"})
    wod(i); tap("primary"); advance(1000); loadApp(); tap("history"); tap("entry1")
    tap("repeatHistory"); assert(visible(recipe.name) and not timer)
  end
  loadApp({["settings.txt"]="prep=0\nlanguage=2"})
  wod(1); tap("primary"); advance(1200000)
  loadApp(); tap("mode4"); tap("history"); tap("entry1"); tap("repeatHistory")
  assert(visible("Cindy") and not timer)
  tap("primary"); advance(1200000)
  tap("editResult"); assert(button("result:field:rounds") and not button("result:formats"))
  tap("result:cancel")
  local store=require("history").open(c)
  assert(store:get(2).wod==1 and store:get(2).repeatOf==1)
end

-- Repeating again from the finish screen preserves the home selection in
-- both directions: from a free timer to a named WOD, and from a WOD to a timer.
do
  loadApp({["settings.txt"]="mode=2\nprep=0\nlanguage=2"})
  tap("primary"); advance(17000); tap("secondary")
  loadApp(); wod(1); tap("primary"); advance(1000); loadApp()
  tap("history"); tap("entry1"); tap("repeatHistory"); tap("primary")
  advance(1000); tap("secondary"); tap("primary"); loadApp()
  assert(visible("Cindy"),"repeating a historical timer replaced the WOD selected at home")
  tap("mode3"); tap("history"); tap("entry2"); tap("repeatHistory"); tap("primary")
  advance(1200000); tap("primary"); loadApp(); tap("editHome")
  assert(button("fieldevery"),"repeating a historical WOD replaced the timer selected at home")
end

-- Returning to settings after a history repeat reopens that attempt's actual
-- parameters and keeps its comparison with the selected source.
do
  loadApp({["settings.txt"]="mode=2\nprep=0\nlanguage=2"})
  tap("primary"); advance(17000); tap("secondary")
  loadApp(); tap("mode3"); tap("history"); tap("entry1"); tap("repeatHistory")
  tap("+cap"); tap("primary"); advance(1000); tap("secondary"); tap("secondary")
  assert(button("fieldcap") and visible("1 min") and not timer,
    "returning from a repeat opened the wrong timer settings")
  tap("primary"); advance(60000); contains(summaryText(),"TIME CAP","Previous:","00:17")
  tap("primary"); advance(60000)
  local store=require("history").open(c)
  for i=2,4 do
    local record=assert(store:get(i))
    assert(record.repeatOf==1 and record.setup.cap==1,"repeat lost its source or edited time cap")
  end
  tap("secondary"); back(); assert(button("repeatHistory"))
  contains(summaryText(),"Elapsed  00:17")
  back(); back(); tap("editHome"); assert(button("fieldevery"))
end

-- The repeat inherits the selected scoring format without copying a prior
-- quantity. A blank entry, a real zero and a new unit stay distinct.
do
  loadApp({["settings.txt"]="mode=3\nprep=0\nemomRounds=1\nevery=15\nlanguage=2"})
  tap("primary"); advance(15000); tap("editResult"); tap("result:kind:kg")
  setResultNumber("amount","0"); tap("result:save"); loadApp()
  tap("history"); tap("entry1"); tap("repeatHistory"); tap("primary"); advance(15000)
  local view=summaryText(); contains(view,"0 kg","No score")
  assert(not view:find("No change",1,true))
  tap("editResult"); assert(visible("Weight (kg)   —"))
  setResultNumber("amount","2.125"); tap("result:save")
  contains(summaryText(),"0 kg","2.125 kg","More by 2.125 kg")
  tap("editResult"); tap("result:formats"); tap("result:kind:m")
  setResultNumber("amount","2.5"); tap("result:save")
  view=summaryText(); contains(view,"0 kg","2.5 m")
  assert(not view:find("More by",1,true))
end

-- Build a mixed workout through the same controls used on an X4 Pro.
do
  local function value(field,n)
    if field~="blockSeconds" then tap("field"..field) end
    for digit in tostring(n):gmatch(".") do tap("value"..digit) end
    if field~="blockSeconds" then tap("applyValue") end
  end
  for _,orientation in ipairs({1,2}) do
    loadApp({["settings.txt"]="language=2\nprep=0\norientation="..orientation})
    tap("blocks"); assert(visible("Add the first timer") and not button("primary"))
    tap("blockAdd"); tap("blockMode3"); tap("blockPreset1"); value("emomRounds",6); value("every",60); tap("blockSave")
    tap("blockAdd"); tap("blockMode1"); value("minutes",8); tap("blockSave")
    tap("blockAdd"); tap("blockMode9"); value("blockSeconds",90); tap("blockSave")
    tap("blockRow3"); tap("blockEarlier"); assert(visible("2 · Rest") and visible("Total 15:30"))
    tap("blockRow1"); tap("blockDelete"); back(); back()
    loadApp(); tap("blocks"); assert(visible("Total 15:30") and visible("3 · AMRAP"))
    tap("primary"); check("01",60,false,"WORK")
    advance(370000); check("02",80,true,"REST")
    tap("primary"); advance(39000); check("02",80,true,"REST")
    tap("primary"); advance(80000); check("00",480,false,"WORK")
    advance(70000); tap("lapKey"); advance(410000)
    contains(summaryText(),"Blocks completed: 3/3","06:00","01:30","08:00","1 rds")
    loadApp(); tap("history"); assert(button("entry1") and not button("entry2"))
    tap("entry1"); contains(summaryText(),"Blocks completed: 3/3","AMRAP")
    tap("repeatHistory"); assert(visible("Total 15:30"))
    tap("primary"); advance(930000); contains(summaryText(),"Attempt comparison","Previous","Current","15:30")
    local attempts=c.json:decode(prefs["history-000001.json"])
    assert(#attempts==2 and attempts[2].repeatOf==attempts[1].id and attempts[1].blocks[3].splits[1]==70000)
    loadApp(); tap("history"); tap("entry2"); contains(summaryText(),"Attempt comparison","Previous","Current")
    back(); back(); tap("blocks"); tap("primary"); advance(16000); tap("primary"); tap("secondary")
    contains(summaryText(),"Stopped","Blocks completed: 0/3","00:16")
    tap("secondary"); tap("blockRow1"); tap("blockDelete"); tap("blockDeleteYes"); assert(visible("1 · Rest"))
  end
  -- Manual finish starts the next block immediately; a delayed callback may span multiple timed blocks.
  loadApp({["settings.txt"]="prep=0\nlanguage=2"})
  tap("blocks"); tap("blockAdd"); tap("blockMode2"); tap("blockSave")
  tap("blockAdd"); tap("blockMode9"); value("blockSeconds",2); tap("blockSave")
  tap("blockAdd"); tap("blockMode3"); value("every",15); value("emomRounds",1); tap("blockSave")
  tap("primary"); advance(13000); tap("nextBlock1"); check("02",2,true,"REST")
  advance(33000); contains(summaryText(),"Blocks completed: 3/3","00:13","00:02","00:15")
  -- A capped block ends at its cap and an interrupted plan keeps measured work from both blocks.
  loadApp({["settings.txt"]="prep=0\nlanguage=1\norientation=2"})
  tap("blocks"); tap("blockAdd"); tap("blockMode2"); value("cap",1); tap("blockSave")
  tap("blockAdd"); tap("blockMode1"); value("minutes",1); tap("blockSave")
  assert(visible("До 02:00")); tap("primary"); advance(65000); tap("lapKey")
  loadApp(nil,true); tap("history"); tap("entry1")
  contains(summaryText(),"Прервана","1/2","TIME CAP","00:05","1 кр.")
  tap("repeatHistory"); tap("primary"); advance(120000)
  contains(summaryText(),"Сравнение попыток","2/2","TIME CAP")

  -- The remaining modes keep their native phase clocks, station scores and manual lap controls.
  loadApp({["settings.txt"]="prep=0\nlanguage=2"})
  tap("blocks"); tap("blockAdd"); tap("blockMode4")
  value("tabRounds",1); value("tabWork",2); value("tabRest",1); tap("blockSave")
  tap("blockAdd"); tap("blockMode5")
  value("stationRounds",3); value("stations",1); value("stationSecs",15); value("stationRest",2); tap("blockSave")
  tap("blockAdd"); tap("blockMode6"); value("splitRounds",1); tap("blockSave")
  tap("primary"); advance(2000); check("01",1,true,"REST")
  advance(33000); check("02",2,true,"REST"); tap("score2"); tap("digit5"); tap("saveScore")
  advance(17000); check("01",0,false,"WORK"); advance(4500); tap("lapKey")
  contains(summaryText(),"Blocks completed: 3/3","00:03","00:49","5 pts","00:04")
  loadApp(); tap("history"); tap("entry1"); contains(summaryText(),"5 pts")

  -- Timed, manual work and manual rest share one plan and keep their actual durations.
  for _,orientation in ipairs({1,2}) do
    loadApp({["settings.txt"]="prep=5\nlanguage=2\norientation="..orientation})
    tap("blocks")
    for _,mode in ipairs({9,8,3,9}) do
      tap("blockAdd"); tap("blockMode"..mode)
      if mode==3 then value("every",15); value("emomRounds",2) end
      tap("blockSave")
      if mode==9 and visible("1 · Rest") and not visible("2 · Work") then assert(not button("primary")) end
    end
    loadApp(); tap("blocks"); assert(visible("Manual"))
    tap("primary"); assert(not button("nextBlock1")); advance(5000)
    advance(95000); check("01",95,true,"REST"); tap("nextBlock1")
    advance(12345); check("02",12,false,"WORK")
    tap("primary"); advance(60000); tap("nextBlock2")
    check("01",15,false,"WORK"); assert(visible("Paused"))
    tap("primary"); advance(4200); tap("nextBlock3"); check("04",0,true,"REST")
    advance(72000); key("down")
    local record=c.json:decode(prefs["history-000001.json"])[1]
    assert(record.status=="FINISH" and record.ms==183545 and #record.blocks==4)
    assert(record.blocks[2].ms==12345 and record.blocks[3].ms==4200 and record.blocks[3].status=="EARLY")
    assert(record.blocks[1].status=="FINISH" and record.blocks[4].status=="FINISH")
    contains(summaryText(),"ended early","01:12")
    loadApp(); tap("history"); tap("entry1"); tap("repeatHistory")
    assert(visible("2 · Work") and visible("Manual")); tap("primary"); advance(5000)
    tap("nextBlock1"); tap("nextBlock2"); advance(30000); check("04",0,true,"REST")
    advance(1000); tap("nextBlock4")
    local repeated=c.json:decode(prefs["history-000001.json"])[2]
    assert(repeated.repeatOf==record.id and repeated.ms==31000 and repeated.blocks[3].status=="FINISH")
  end

  -- A tap spanning the automatic boundary must not also end the following block.
  loadApp({["settings.txt"]="prep=0\nlanguage=1"})
  tap("blocks"); tap("blockAdd"); tap("blockMode9"); value("blockSeconds",2); tap("blockSave")
  tap("blockAdd"); tap("blockMode1"); tap("blockSave"); tap("primary"); advance(1900)
  local nextTarget=assert(button("nextBlock1"))
  local x,y=nextTarget.x+12,nextTarget.y+12
  on_input(c,{type="pointer",phase="down",x=x,y=y}); advance(200)
  on_input(c,{type="pointer",phase="up",x=x,y=y}); draw()
  assert(visible("Завершить план") and button("nextBlock2"))
  advance(3400); tap("lapKey"); tap("nextBlock2")
  local final=c.json:decode(prefs["history-000001.json"])[1]
  assert(final.status=="FINISH" and final.ms==5500 and final.blocks[1].status=="FINISH")
  assert(final.blocks[2].status=="EARLY" and final.blocks[2].splits[1]==3500)
  contains(summaryText(),"досрочно")
end
-- Block presets reuse the home captions and the saved values, in both languages and sizes.
for orientation=1,2 do
  for language=1,2 do
    loadApp({["settings.txt"]="orientation="..orientation.."\nlanguage="..language,
      ["presets.txt"]="1=120\n4=180,45\n7=55,7\n10=35,13,48\n13=11,12,240,600\n16=45,400"})
    for mode=1,6 do
      tap("mode"..mode)
      local titles={}
      for i=1,3 do titles[i]=chipText("preset"..i):gsub("|","") end
      tap("blocks"); tap("blockAdd"); tap("blockMode"..mode)
      for i=1,3 do
        local title=chipText("blockPreset"..i):gsub("|","")
        -- Narrow chips can wrap round counts onto their own line.
        local function plain(s) return (s:gsub("×",""):gsub("·",""):gsub("Без лимита","Без лим.")) end
        assert(plain(title)==plain(titles[i]),"block and home preset captions differ")
      end
      tap("blockPreset1"); tap("blockSave"); back()
    end
  end
end

do
  local function value(field,n)
    if field~="blockSeconds" then tap("field"..field) end
    for d in tostring(n):gmatch(".") do tap("value"..d) end
    if field~="blockSeconds" then tap("applyValue") end
  end
  -- Both interval types open directly on the duration keypad, including old plans.
  for _,language in ipairs({1,2}) do
    for _,orientation in ipairs({1,2}) do
      loadApp({["settings.txt"]="language="..language.."\norientation="..orientation})
      tap("blocks"); tap("blockAdd"); tap("blockMode8")
      assert(button("blockSave") and visible(language==1 and "Вручную" or "Manual"))
      tap("value3"); tap("value0"); key("ok")
      assert(visible("00:30"))
      tap("blockAdd"); tap("blockMode9"); key("ok"); tap("blockRow2")
      local bottomKey=assert(button("value0"))
      assert(bottomKey.h>=44 and bottomKey.y+bottomKey.h<button("blockEarlier").y)
      tap("value0"); key("ok")
      local plan=c.json:decode(prefs["blocks.json"])
      assert(plan[1].blockSeconds==30 and plan[2].mode==9 and plan[2].blockSeconds==nil)
    end
  end
  local old={{mode=0,restSeconds=90},{mode=8},{mode=9}}
  loadApp({["settings.txt"]="prep=0\nlanguage=2",["blocks.json"]=c.json:encode(old)})
  tap("blocks"); assert(visible("01:30") and visible("Manual"))
  tap("blockAdd"); assert(button("blockMode8") and button("blockMode9") and not button("blockMode0")); back()
  tap("blockRow1"); assert(button("value0") and not button("fieldblockSeconds") and visible("90 s"))
  value("blockSeconds",10); assert(visible("10 s")); back()
  assert(visible("01:30"),"Back changed the saved duration")
  tap("blockRow1"); tap("value0"); assert(visible("Manual"))
  for _,row in ipairs(frame) do assert(row[1]~="text" or row[4]~="0 s") end
  tap("blockSave")
  tap("blockRow2"); value("blockSeconds",86401); assert(not button("blockSave")); key("ok")
  assert(button("eraseValue")); back()
  tap("blockRow2"); tap("eraseValue"); assert(not button("blockSave"))
  tap("value0"); tap("value1"); tap("value0"); assert(visible("10 s")); back()
  tap("blockRow2"); value("blockSeconds",86400); tap("blockSave"); assert(visible("1440:00"))
  tap("blockRow2"); value("blockSeconds",4); tap("blockSave")
  tap("blockRow3"); value("blockSeconds",3); tap("blockSave")
  loadApp(); tap("blocks"); tap("primary"); advance(17000); check("01",17,true,"REST")
  tap("nextBlock1"); check("02",4,false,"WORK"); advance(4500); check("03",3,true,"REST")
  advance(2500); local result=c.json:decode(prefs["history-000001.json"])[1]
  assert(result.status=="FINISH" and result.ms==24000 and result.program[2].blockSeconds==4)
  loadApp(); tap("history")
  assert(button("days7").x<button("days30").x and button("days30").x<button("allHistory").x)
  tap("repeatEntry1"); assert(visible("00:04") and not timer); back()
  assert(button("entry1") and not button("editResult")); tap("repeatEntry1")
  local savedPlan=prefs["blocks.json"]
  tap("blockRow2"); value("blockSeconds",4); tap("blockSave")
  assert(prefs["blocks.json"]==savedPlan,"editing a historical attempt replaced the home plan")
  tap("primary")
  tap("nextBlock1"); advance(7000)
  assert(c.json:decode(prefs["history-000001.json"])[2].repeatOf==1)
  -- A portrait rail can represent 99 rounds and the 99th interval still finishes exactly.
  loadApp({["settings.txt"]="prep=0\nlanguage=2\norientation=2"}); tap("mode3"); tap("editHome")
  value("every",1); value("emomRounds",99); tap("primary"); advance(98000)
  check("99",1,false,"WORK"); advance(1000); check("En",99,false,"FINISH")
  tap("primary"); advance(99000)
  local repeatRun=c.json:decode(prefs["history-000001.json"])[2]
  assert(repeatRun.repeatOf==1 and repeatRun.setup.every==1 and repeatRun.setup.emomRounds==99)
  -- Every ordinary timer reopens from the history list in two taps, with its own parameters.
  for mode=1,6 do
    loadApp({["settings.txt"]="mode="..mode.."\nprep=0\nlanguage=2"})
    tap("primary"); advance(1000); tap("primary"); tap("secondary")
    loadApp(); tap("history"); tap("repeatEntry1"); assert(not timer); tap("primary")
    advance(1000); tap("primary"); tap("secondary")
    local attempts=c.json:decode(prefs["history-000001.json"])
    assert(attempts[2].repeatOf==1 and attempts[2].mode==mode)
    for k,v in pairs(attempts[1].setup) do assert(attempts[2].setup[k]==v) end
  end
  for _,case in ipairs({{1,"minutes",1440},{2,"cap",1440},{2,"timeRounds",99},{3,"every",3600},
    {4,"tabWork",3600},{4,"tabRest",3600},{5,"stations",32},{5,"stationRounds",99},
    {5,"stationSecs",1},{5,"stationRest",3600},{6,"splitRounds",99},{6,"splitRest",3600}}) do
    loadApp({["settings.txt"]="prep=0\nlanguage=2\norientation=2"})
    tap("mode"..case[1]); tap("preset1"); tap("editHome"); value(case[2],case[3]); tap("savePreset")
    loadApp(); tap("primary"); tap("primary"); tap("secondary")
    local record=c.json:decode(prefs["history-000001.json"])[1]
    assert(record.setup[case[2]]==case[3],"parameter lost at its new limit: "..case[2])
  end
end
-- A full private directory still permits editing old workouts. Reading one
-- page uses one group even with all 510 history files present.
do
  local History=require("history")
  local previousPrefs=prefs
  prefs={["settings.txt"]="",["presets.txt"]=""}
  local record={mode=1,status="FINISH",ms=60000,date="",wod=0,target=0,rounds=0,splits={},scores={}}
  local reads,lists=0,0
  for group=1,510 do
    local rows={}
    for slot=1,12 do
      rows[slot]=jsonCopy(record)
      rows[slot].id=(group-1)*12+slot
    end
    prefs[string.format("history-%06d.json",group)]=c.json:encode(rows)
  end
  local storage={}
  function storage:list()
    lists=lists+1
    return c.storage:list()
  end
  function storage:read(k)
    reads=reads+1
    return c.storage:read(k)
  end
  function storage:write(k,v)
    if not prefs[k] then return nil,"limit_exceeded" end
    return c.storage:write(k,v)
  end
  local store=History.open({storage=storage,json=c.json})
  assert(store:count()==6120)
  for id=6120,6117,-1 do assert(store:get(id).id==id) end
  assert(lists==1 and reads==1)
  assert(not store:save(record) and not record.id and store:count()==6120)
  local first=store:get(1)
  first.result={kind="rounds",rounds=0}
  assert(store:save(first))
  store=History.open({storage=storage,json=c.json})
  assert(store:count()==6120 and store:get(6120).id==6120 and store:get(1).result.rounds==0)
  prefs=previousPrefs
end

-- The public launch route, history picker and system confirmation share the same statistics.
do
  c.state={}
  c.widget={publish=function(self,id,snapshot)
    assert(id=="history"); self.snapshot=snapshot; return true
  end}
  local assigned,requests=false,0
  c.lockscreen={
    is_default=function() return assigned end,
    set_default=function() requests=requests+1 end,
    clear_default=function() assigned=false end
  }
  loadApp({["settings.txt"]="language=2\nmode=1\nminutes=1\nprep=0"})
  assert(c.widget.snapshot.count.text=="0" and c.widget.snapshot.open.period==7)
  tap("primary"); advance(60000)
  assert(c.widget.snapshot.count.text=="1")
  tap("primary"); advance(5000); tap("primary"); tap("secondary")
  loadApp(); tap("history")
  assert(button("entry1") and button("entry2"))
  tap("days30")
  assert(visible("History · 1") and button("entry1") and not button("entry2"))
  assert(c.widget.snapshot.open.period==30)
  loadApp(); tap("history")
  assert(visible("History · 1") and button("entry1") and not button("entry2"))
  c.launch={source="widget",open=c.widget.snapshot.open}
  loadApp()
  assert(visible("History · 1") and button("entry1") and not button("entry2"))
  c.launch=nil
  tap("entry1"); back(); assert(visible("History · 1"))
  tap("allHistory"); assert(button("entry2")); back(); tap("settings")
  tap("ru"); assert(c.widget.snapshot.period=="За 30 дней")
  tap("lockscreen"); assert(requests==1 and not assigned)
  on_resume(c); draw(); assert(visible("Статистика на экране блокировки"))
  tap("lockscreen"); assigned=true; on_resume(c); draw()
  assert(visible("Вернуть прежнюю заставку"))
  tap("lockscreen"); assert(not assigned and requests==2)
  assert(require("history").open(c):get(1).localDay=="2026-12-01")
  -- The desk can launch an older published card after the app's preference changed.
  local realNow=c.clock.now
  c.clock.now=function(self)
    local old=realNow(self); old.month,old.day=11,16; return old
  end
  c.state={}
  loadApp({["settings.txt"]="language=2\nmode=1\nminutes=1\nprep=0"})
  tap("primary"); advance(60000)
  c.clock.now=realNow
  loadApp(); tap("history"); tap("days30")
  local monthCard=c.widget.snapshot.open
  assert(visible("History · 1"))
  tap("days7"); local weekCard=c.widget.snapshot.open
  assert(visible("History · 0"))
  c.launch={source="widget",open=monthCard}; loadApp()
  assert(visible("History · 1") and button("entry1"))
  c.launch={source="widget",open=weekCard}; loadApp()
  assert(visible("History · 0") and not button("entry1"))
  c.launch=nil
  c.widget,c.lockscreen,c.state=nil,nil,nil
end
print("PASS: timers, WODs, presets, history, pace statistics, result editing, languages and orientations.")
