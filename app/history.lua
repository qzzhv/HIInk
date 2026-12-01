-- A single atomic XTOS write commits a workout or an edit. Grouping records
-- keeps years of sessions within the file-count limit without loading them all.
local History={}
History.__index=History
local perFile=12

local function filename(group)
  return string.format("history-%06d.json",group)
end

function History.open(ctx)
  return setmetatable({ctx=ctx},History)
end

function History:group(group,create)
  if group==self.cachedGroup then return self.rows end
  local data,err=self.ctx.storage:read(filename(group))
  local rows
  if data then
    rows=self.ctx.json:decode(data)
    if type(rows)~="table" or #rows<1 or #rows>perFile then return nil end
  elseif create and err=="not_found" then
    rows={}
  else
    return nil
  end
  self.cachedGroup,self.rows=group,rows
  return rows
end

function History:count()
  if self.total then return self.total end
  local files=self.ctx.storage:list()
  if not files then return nil end
  local last=0
  for _,name in ipairs(files) do
    local n=tonumber(name:match("^history%-(%d+)%.json$"))
    if n and n>last then last=n end
  end
  if last==0 then self.total=0; return 0 end
  local rows=self:group(last)
  if not rows then return nil end
  self.total=(last-1)*perFile+#rows
  return self.total
end

local function copy(t)
  local result={}
  for k,v in pairs(t) do result[k]=v end
  return result
end

function History:get(id)
  local rows=self:group(math.ceil(id/perFile))
  local item=rows and rows[(id-1)%perFile+1]
  if type(item)~="table" or item.id~=id or type(item.scores)~="table"
    or type(item.splits)~="table" or type(item.ms)~="number"
    or type(item.date)~="string" or type(item.mode)~="number" or item.mode<1 or item.mode>7
    or type(item.target)~="number" or type(item.rounds)~="number" then return nil end
  local record=copy(item)
  record.scores={}
  for round,score in pairs(item.scores) do
    local i=tonumber(round)
    if not i or type(score)~="number" then return nil end
    record.scores[i]=score
  end
  return record
end

function History:save(record)
  local count=self:count()
  if not count then return false end
  local id=record.id or count+1
  local group=math.ceil(id/perFile)
  local slot=(id-1)%perFile+1
  local rows=self:group(group,id==count+1 and slot==1)
  if not rows then return false end
  -- Sparse integer-keyed scores cannot be encoded as a JSON array.
  local item=copy(record)
  item.id,item.scores=id,{}
  for round,score in pairs(record.scores) do item.scores[tostring(round)]=score end
  item.splits=copy(record.splits)
  local nextRows=copy(rows)
  nextRows[slot]=item
  local encoded=self.ctx.json:encode(nextRows)
  if not encoded or not self.ctx.storage:write(filename(group),encoded) then return false end
  self.rows,self.total,record.id=nextRows,math.max(id,count),id
  return true
end

local monthDays={31,28,31,30,31,30,31,31,30,31,30,31}
function History.localStart(clock,elapsedMs)
  local t=clock:now()
  if not t.valid then return "" end
  -- A delayed first timer callback can cross midnight after preparation.
  local year,month,day=t.year,t.month,t.day
  local sec=t.hour*3600+t.minute*60+t.second-math.floor(elapsedMs/1000)
  day=day+math.floor(sec/86400)
  while day<1 do
    month=month-1
    if month==0 then year,month=year-1,12 end
    day=day+monthDays[month]
    if month==2 and year%4==0 and (year%100~=0 or year%400==0) then day=day+1 end
  end
  local parts={y=tostring(year),m=string.format("%02d",month),d=string.format("%02d",day)}
  local order,sep=t.date_order or "ymd",t.date_sep or "/"
  return parts[order:sub(1,1)]..sep..parts[order:sub(2,2)]..sep..parts[order:sub(3,3)]
    ..string.format(" %02d:%02d",math.floor(sec/3600)%24,math.floor(sec/60)%60),
    string.format("%04d-%02d-%02d",year,month,day)
end

return History
