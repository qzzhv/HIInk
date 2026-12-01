package.path="app/?.lua;"..package.path
local Stats=require("statistics")
local function clock(day,epoch)
  return {valid=true,year=2026,month=12,day=day,hour=11,minute=15,second=30,
    date_order="dmy",epoch_sec=epoch}
end
local now=clock(1,1796112930)
local tomorrow=clock(2,now.epoch_sec+86400)
local rows={}
local function add(mode,date,status)
  rows[#rows+1]={id=#rows+1,mode=mode,date=date.." 10:00",status=status or "FINISH"}
end
add(4,"01.12.2026")
add(4,"25.11.2026")
add(3,"24.11.2026")
add(6,"02.11.2026")
add(2,"01.12.2026","TIME CAP")
add(1,"01.11.2026")
add(3,"01.12.2026","STOPPED")
add(1,"01.12.2026","INTERRUPTED")
local function harness(records)
  local tasks={}
  local c={state={},clock={now=function() return now end},widget={}}
  function c.widget:publish(id,snapshot) assert(id=="history"); self.snapshot=snapshot; return true end
  function c:save_state() self.saves=(self.saves or 0)+1; return true end
  function c:after(ms,fn) assert(ms==1); tasks[#tasks+1]=fn; return {cancel=function() end} end
  local h={count=function() return #records end,get=function(_,id) return records[id] end}
  local function drain()
    while #tasks>0 do table.remove(tasks,1)() end
  end
  return c,h,drain
end
local c,h,drain=harness(rows)
local stats=Stats.open(c,h)
local function check(period,en,count,nextCount)
  stats:update(period,en and 2 or 1)
  drain()
  local s=c.widget.snapshot
  assert(s.period==(en and ("Last "..period.." days") or ("За "..period.." дней")))
  assert(s.count.text==tostring(count) and s.open.period==period and s.open.page=="history")
  local countAtMidnight=s.count.text
  local midnight=now.epoch_sec-(11*3600+15*60+30)+86400
  for _,event in ipairs(s.count.timeline or {}) do
    if event.at<=midnight then countAtMidnight=event.text end
  end
  assert(countAtMidnight==tostring(nextCount))
  assert(Stats.totals(stats.data,Stats.today(tomorrow),period)==nextCount)
end
check(7,true,3,2)
check(30,false,5,4)
for _,period in ipairs({7,30}) do
  local ids={}
  for p=1,(period==7 and 1 or 2) do
    stats:page(period,p,function(records,page,pages,total)
      assert(page==p and pages==(period==7 and 1 or 2) and total==(period==7 and 3 or 5))
      for _,r in ipairs(records) do ids[#ids+1]=r.id end
    end)
    drain()
  end
  assert(table.concat(ids,",")==(period==7 and "5,2,1" or "5,4,3,2,1"))
end
-- Updating a previously interrupted checkpoint and then editing its result counts once.
rows[8].status="FINISH"; rows[8].mode=7
stats:update(7,2); stats:update(7,2)
local total,modes=Stats.totals(stats.data,Stats.today(now),7)
assert(total==4 and modes[7]==1 and modes[2]==1 and modes[4]==2)
rows[8].result={weight=5}
check(7,true,4,3)
Stats.open(c,h):update(7,2)
assert(c.widget.snapshot.count.text=="4")
-- Older state files can have lost a completed session while keeping the last
-- history id. The app must repair the cache once, before publishing it again.
do
  local day=Stats.today(now)
  local seeded,history,flush=harness(rows)
  seeded.state.statistics={period=30,language=2,through=#rows,today=day,
    days={[day]={0,1,0,0,0,0,0,5}}}
  local migrated=Stats.open(seeded,history)
  migrated:update(30,2); flush()
  local count,byMode=Stats.totals(migrated.data,day,30)
  assert(count==6 and byMode[7]==1 and seeded.widget.snapshot.count.text=="6")
  for key in pairs(migrated.data.days) do assert(type(key)=="string" and not tonumber(key)) end
  history.get=function() error("a current cache should not reread completed history") end
  Stats.open(seeded,history):update(30,2)
  assert(seeded.widget.snapshot.count.text=="6")
end
-- The lock-screen refreshes independently after the next local midnight.
local texts={}
local g={size=function() return 480,800 end,clear=function() end,rect=function() end,
  text=function(_,x,y,s,o) texts[#texts+1]={y=y,s=s,align=o.align} end}
c.fonts={small={line_height=20},medium={line_height=27},large={line_height=40}}
c.clock.now=function() return tomorrow end
dofile("app/lock.lua")
on_draw(c,g)
local function row(label,value)
  for _,l in ipairs(texts) do
    if l.s==label and l.align=="left" then
      for _,r in ipairs(texts) do if r.align=="right" and r.y==l.y and r.s==value then return true end end
    end
  end
end
assert(row("Last 7 days","3") and row("Tabata","1") and row("For Time","1") and row("Blocks","1"))
local empty,emptyHistory=harness({})
Stats.open(empty,emptyHistory):update(7,1)
assert(empty.widget.snapshot.period=="За 7 дней" and empty.widget.snapshot.count.text=="0")
texts={}
empty.fonts=c.fonts
on_draw(empty,g)
assert(row("За 7 дней","0") and row("Табата","0") and row("AMRAP","0") and not row("Блоки","0"))
local many={}
for i=1,45 do many[i]={id=i,mode=2,date="2026/12/01 10:00",status="FINISH"} end
local cm,hm,finish=harness(many)
local sm=Stats.open(cm,hm)
sm:update(7,1); sm:update(30,2); finish()
assert(cm.widget.snapshot.period=="Last 30 days" and cm.widget.snapshot.count.text=="45")
assert(#cm.widget.snapshot.count.timeline==1 and cm.widget.snapshot.count.timeline[1].text=="0")
local last
sm:page(30,11,function(records) last=records end); finish()
assert(#last==4 and last[1].id==5 and last[4].id==2)
-- The second file decodes, but contains a malformed row. Retry after repairing
-- it in storage must reread that group, without counting the first file again.
do
  local ctx,_,drainRetry=harness({})
  local store={}
  for i=1,18 do
    local file=("history-%06d.json"):format(math.ceil(i/12))
    store[file]=store[file] or {}
    table.insert(store[file],{id=i,mode=4,date="2026/12/01 10:00",status="FINISH",
      ms=45000,splits={},scores={},target=0,rounds=0,wod=0})
  end
  local second="history-000002.json"
  ctx.storage={list=function() return {"history-000001.json",second} end,
    read=function(_,file) return file end}
  ctx.json={decode=function(_,file)
    local copy={}
    for i,r in ipairs(store[file]) do
      copy[i]={}
      for k,v in pairs(r) do copy[i][k]=v end
    end
    return copy
  end}
  store[second][3].mode="bad"
  local history=require("history").open(ctx)
  local repairing=Stats.open(ctx,history)
  local success
  repairing:update(7,2,function(ok) success=ok end); drainRetry()
  assert(success==false and repairing.data.through==14 and not ctx.widget.snapshot)
  store[second][3].mode=4
  repairing:update(7,2,function(ok) success=ok end); drainRetry()
  assert(success and ctx.widget.snapshot.count.text=="18")
  repairing:page(7,1,function(records) assert(#records==4 and records[1].id==18) end)
end
local day=Stats.today(now)
assert(Stats.recordDay({localDay="2026-12-01",date="12/01/2026 10:00"},"dmy")==day)
assert(Stats.recordDay({date="12/01/2026 10:00"},"mdy")==day)
assert(Stats.recordDay({date="12/31/2026 10:00"},"dmy")==day+30)
assert(Stats.recordDay({date=""},"ymd")==nil)
assert(Stats.recordDay({date="2025/02/29 09:00"})==nil)
print("PASS: rolling local-day counts, widget timeline, filtered history, lock screen and migration.")
