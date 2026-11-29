-- Run from the CrossFitClock directory with Lua 5.4+. Exercises public XTApp callbacks
-- on a virtual clock. Set SNAPSHOTS to a directory to record real draw commands.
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
function c.screen:set_orientation(value) assert(value=="landscape") end
function c.clock:millis() return ms % 4294967296 end
function c.storage:read(key) return prefs[key] end
function c.storage:write(key,value) prefs[key]=value end
function c.device:keep_awake(value) lease=value end
function c:invalidate() end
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
local function tap(id)
  local matches=upvalue(on_draw,"buttons")
  for _,b in ipairs(matches) do
    if b.id==id then
      local x,y=b.x+b.w//2,b.y+b.h//2
      on_input(c,{type="pointer",x=x,y=y,phase="down"})
      on_input(c,{type="pointer",x=x,y=y,phase="up"})
      draw()
      return
    end
  end
  error("No touch target "..id)
end
local function check(prefix,sec,rest,phase)
  local actualMs=upvalue(on_draw,"sync")(c.clock:millis())
  local p,s,r,f=upvalue(on_draw,"face")(actualMs)
  assert(p==prefix and s==sec and r==rest and f==phase,
    string.format("%s %s %s %s, expected %s %d %s %s",p,s,tostring(r),f,prefix,sec,tostring(rest),phase))
  assert(frame[1][2]==(rest and 15 or 0))
  -- All visible elements switch polarity along with the background.
  for i=2,#frame do
    local row=frame[i]
    local color=row[6]
    assert(color==(rest and 0 or 15))
  end
end
local function loadApp()
  dofile(source)
  on_load(c)
  draw()
end
loadApp()
assert(not timer and key("back")==false)
tap("mode4")
draw("setup")
tap("primary")
check("Pr",10,false,"GET READY")
advance(9999); check("Pr",1,false,"GET READY")
advance(1); check("01",20,false,"WORK")
advance(13000); check("01",7,false,"WORK"); draw("work")
advance(7000); check("01",10,true,"REST")
advance(3000); check("01",7,true,"REST"); draw("rest")
key("up"); assert(not timer and lease==0)
advance(20000); check("01",7,true,"REST")
key("up"); advance(7000); check("02",20,false,"WORK")
advance(209999); check("08",1,true,"REST")
advance(1); check("En",240,false,"FINISH"); assert(not timer and lease==0)
tap("secondary"); tap("mode3"); tap("+every"); key("up")
advance(10000); check("01",75,false,"WORK")
advance(150000); check("03",75,false,"WORK")
advance(600000); check("En",750,false,"FINISH")
tap("secondary"); tap("mode2"); tap("-prep"); tap("-prep")
key("up"); check("UP",0,false,"WORK")
advance(12123); key("up"); advance(360000)
check("UP",12,false,"WORK"); tap("primary"); advance(900)
tap("secondary"); check("En",13,false,"FINISH")
tap("secondary"); tap("+cap"); tap("primary"); advance(62000); check("En",60,false,"TIME CAP")
tap("secondary"); tap("mode1"); tap("primary"); key("down"); tap("secondary")
advance(2500); check("02",718,false,"WORK")
key("back"); assert(not timer); tap("secondary"); check("En",2,false,"STOPPED")
tap("secondary"); key("up"); advance(725000); check("En",720,false,"FINISH")
tap("secondary"); tap("+prep"); tap("primary"); key("up"); tap("secondary")
assert(upvalue(on_draw,"stage")=="setup" and not timer)
-- Settings survive reload; running over a 32-bit clock rollover advances normally.
loadApp(); tap("mode3"); ms=4294967296-1500
tap("primary"); advance(5500); check("01",75,false,"WORK")
on_resume(c); advance(74500); check("02",75,false,"WORK")
on_leave(c); assert(not timer and lease==0)
-- Verify the fallback layout in the orientation reported by the actual host.
c.screen.width,c.screen.height=480,800
loadApp(); draw(); tap("primary"); advance(5000); draw()
on_leave(c)
print("PASS: all modes, countdown, work/rest polarity, round boundaries, pause/resume, both input routes, cap, finish, settings, clock wrap and layouts.")
