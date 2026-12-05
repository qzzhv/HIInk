-- Local-day totals shared by the app, Dynamic Desk and the lock screen.
local Stats={}
Stats.__index=Stats

local DAY=86400
local function dayNumber(y,m,d)
  if not y or not m or not d or m<1 or m>12 or d<1 then return nil end
  local leap=y%4==0 and (y%100~=0 or y%400==0)
  local days={31,leap and 29 or 28,31,30,31,30,31,31,30,31,30,31}
  if d>days[m] then return nil end
  -- Count from March so leap days fall at the end of the year.
  if m<=2 then y,m=y-1,m+12 end
  return 365*y+y//4-y//100+y//400+(153*(m-3)+2)//5+d-1
end

function Stats.today(now)
  if now.valid then return dayNumber(now.year,now.month,now.day) end
end

function Stats.recordDay(record,order)
  if type(record.localDay)=="string" then
    local y,m,d=record.localDay:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    return dayNumber(tonumber(y),tonumber(m),tonumber(d))
  end
  -- Older HIInk releases kept only the formatted local start date.
  local a,b,c=record.date:match("^(%d+)[%p](%d+)[%p](%d+) ")
  if not a then return nil end
  if #a==4 then return dayNumber(tonumber(a),tonumber(b),tonumber(c)) end
  if #c~=4 then return nil end
  a,b,c=tonumber(a),tonumber(b),tonumber(c)
  if a>12 or (b<=12 and order~="mdy") then return dayNumber(c,b,a) end
  return dayNumber(c,a,b)
end

function Stats.finished(record)
  return record.status=="FINISH" or record.status=="TIME CAP"
end

function Stats.periodLabel(days,en)
  return en and ("Last "..days.." days") or ("За "..days.." дней")
end

-- A bucket has seven mode counts and the first matching history id.
-- Firmware may decode numeric JSON property names as Lua numbers.
local function dayKey(day) return "d"..day end
local function storedDay(key)
  return tonumber(key) or tonumber(tostring(key):match("^d(%d+)$"))
end

function Stats.totals(data,today,period)
  local modes={0,0,0,0,0,0,0}
  local count,first=0,nil
  for key,bucket in pairs(data.days or {}) do
    local day=storedDay(key)
    if today and day and day>today-period and day<=today then
      for mode=1,#modes do
        modes[mode]=modes[mode]+bucket[mode]
        count=count+bucket[mode]
      end
      first=math.min(first or bucket[8],bucket[8])
    end
  end
  return count,modes,first
end

function Stats.snapshot(data,now)
  local period,en=data.period,data.language==2
  local today=Stats.today(now)
  local count=Stats.totals(data,today,period)
  local value={text=tostring(count)}
  if today and now.epoch_sec then
    local midnight=now.epoch_sec-(now.hour*3600+now.minute*60+now.second)
    local changes={}
    for offset=1,period do
      local bucket=data.days[dayKey(today-period+offset)]
      if bucket then
        for mode=1,7 do count=count-bucket[mode] end
        changes[#changes+1]={at=midnight+offset*DAY,text=tostring(count)}
      end
    end
    if #changes>0 then value.timeline=changes end
  end
  return {period=Stats.periodLabel(period,en),count=value,unit=en and "Workouts" or "Тренировки",
    open={page="history",period=period}}
end

function Stats.open(ctx,history)
  local state=ctx.state or {}
  local data=state.statistics or {}
  if data.schema~=2 then
    -- Replay history once: old caches could already have dropped a mode on save.
    data.schema,data.days,data.through=2,{},0
  end
  state.statistics=data
  return setmetatable({ctx=ctx,history=history,data=data},Stats)
end

local function readRecord(history,id)
  local record=history:get(id)
  if not record then
    -- A decoded group may contain a damaged row. Retry from storage after repair.
    history.cachedGroup,history.rows,history.total=nil,nil,nil
  end
  return record
end

function Stats:update(period,language,ready)
  local c,data=self.ctx,self.data
  data.period,data.language=period==30 and 30 or 7,language
  self.ready=ready or self.ready
  if self.pending then return end
  local now=c.clock:now()
  local today=Stats.today(now)
  local total=self.history:count()
  local function complete(ok)
    if self.ready then
      local callback=self.ready
      self.ready=nil
      callback(ok)
    end
  end
  if not total then complete(false); return end
  if today then
    if (data.today and today<data.today) or data.through>total then
      data.days,data.through={},0
    end
    data.today=today
    for key in pairs(data.days) do
      if storedDay(key)<=today-30 then data.days[key]=nil end
    end
    -- Migrate old histories in small batches to stay within the callback budget.
    local limit=math.min(total,data.through+12)
    if limit-data.through>1 and c.budget then c.budget:extend() end
    for id=data.through+1,limit do
      local record=readRecord(self.history,id)
      if not record then complete(false); return end
      -- The newest interrupted checkpoint can still become a finish in place.
      if id==total and record.status=="INTERRUPTED" then break end
      local day=Stats.recordDay(record,now.date_order)
      if Stats.finished(record) and day and day>today-30 and day<=today then
        local key=dayKey(day)
        local bucket=data.days[key] or {0,0,0,0,0,0,0,id}
        data.days[key]=bucket
        bucket[record.mode]=bucket[record.mode]+1
      end
      data.through=id
    end
    if limit<total then
      self.pending=c:after(1,function()
        self.pending=nil
        self:update(data.period,data.language)
      end)
      return
    end
  end
  if c.save_state then c:save_state() end
  if c.widget then
    local ok,err=c.widget:publish("history",Stats.snapshot(data,now))
    if not ok and c.log then c.log:info("history widget: "..tostring(err)) end
  end
  complete(true)
end

-- Seek four matching records at a time. Keep only page cursors in memory.
function Stats:page(period,page,done)
  local c=self.ctx
  local now=c.clock:now()
  local today=Stats.today(now)
  local count,_,first=Stats.totals(self.data,today,period)
  local pages=math.max(1,math.ceil(count/4))
  page=math.max(1,math.min(page,pages))
  if page==1 or self.filter~=period or self.listDay~=today then
    self.cursors={}
    self.filter,self.listDay=period,today
  end
  local records={}
  local id=(self.cursors and self.cursors[page]) or self.history:count()
  if not id then done(nil); return end
  local skip=self.cursors and self.cursors[page] and 0 or (page-1)*4
  local token={}
  self.listToken=token
  local function scan()
    if self.listToken~=token then return end
    if c.budget then c.budget:extend() end
    for _=1,12 do
      if not first or id<first or #records==4 then break end
      local r=readRecord(self.history,id)
      if not r then done(nil); return end
      id=id-1
      local day=Stats.recordDay(r,now.date_order)
      if Stats.finished(r) and day and day>today-period and day<=today then
        if skip>0 then skip=skip-1 else records[#records+1]=r end
      end
    end
    if #records==4 or not first or id<first then
      self.cursors[page+1]=id
      done(records,page,pages,count)
    else c:after(1,scan) end
  end
  scan()
end

return Stats
