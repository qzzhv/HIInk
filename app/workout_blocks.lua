local M={}
M.work,M.rest=8,9
function M.isInterval(mode)
  return mode==M.work or mode==M.rest
end

function M.canonical(block)
  -- The first candidate stored timed rests separately from manual rests.
  if block.mode==0 then return {mode=M.rest,blockSeconds=block.restSeconds} end
  return block
end
local limit,perPage=12,4
local filename="blocks.json"

local function copy(t)
  local out={}
  for k,v in pairs(t) do out[k]=v end
  return out
end

function M.new()
  local state=setmetatable({program={},view="plan",selected=1},{__index=M})
  state.nextName=function(tr,modeName)
    if not state.run then return nil end
    local nextBlock=state.run.program[state.run.index+1]
    return nextBlock and modeName(nextBlock.mode) or tr("Финиш","Finish")
  end
  return state
end

function M.duration(p)
  if p.mode==0 then return p.restSeconds end
  if M.isInterval(p.mode) then return p.blockSeconds end
  if p.mode==1 then return p.minutes*60 end
  if p.mode==2 and p.cap>0 then return p.cap*60 end
  if p.mode==3 then return p.emomRounds*p.every end
  if p.mode==4 then return p.tabRounds*(p.tabWork+p.tabRest) end
  if p.mode==5 then return p.stationRounds*(p.stations*p.stationSecs+p.stationRest)-p.stationRest end
end

function M.details(record,tr,mmss,modeName)
  local rows={}
  for i,b in ipairs(record.blocks or {}) do
    local detail=mmss(b.ms/1000)
    if b.status=="TIME CAP" then detail=detail.." · TIME CAP"
    elseif b.status=="EARLY" then detail=detail..tr(" · досрочно"," · ended early")
    elseif b.status=="STOPPED" then detail=detail..tr(" · стоп"," · stopped")
    elseif b.status=="INTERRUPTED" then detail=detail..tr(" · прерван"," · interrupted") end
    if b.mode==1 or b.mode==6 or b.mode==2 and b.target>0 then
      detail=detail.." · "..#b.splits..tr(" кр."," rds")
    elseif b.mode==5 then
      local points,scored=0,false
      for _,score in pairs(b.scores) do points,scored=points+score,true end
      if scored then detail=detail.." · "..points..tr(" очк."," pts") end
    elseif b.mode==3 or b.mode==4 then detail=detail.." · "..b.rounds.."/"..b.target end
    rows[i]=i.." · "..modeName(b.mode).."   "..detail
  end
  return tr("Блоков завершено: ","Blocks completed: ")..record.rounds.."/"..record.target,rows
end

function M.valid(program,modeFields,fields,draft)
  if type(program)~="table" or #program<1 or #program>limit then return false end
  local work=false
  for _,block in ipairs(program) do
    if type(block)~="table" then return false end
    if block.mode==0 and block.restSeconds==nil then return false end
    block=M.canonical(block)
    if not (modeFields[block.mode] or M.isInterval(block.mode)) then return false end
    if M.isInterval(block.mode) and block.blockSeconds~=nil then
      local seconds=block.blockSeconds
      if type(seconds)~="number" or seconds%1~=0 or seconds<1 or seconds>fields.blockSeconds[2] then return false end
    end
    for _,key in ipairs(modeFields[block.mode] or {}) do
      local value,spec=block[key],fields[key]
      if type(value)~="number" or value%1~=0 or value<spec[1] or value>spec[2] then return false end
    end
    work=work or block.mode~=M.rest
  end
  return work or draft==true
end

function M:open(program,fromHistory)
  self.fromHistory=fromHistory
  self.program={}
  for i,block in ipairs(program or {}) do self.program[i]=copy(M.canonical(block)) end
  self.view,self.selected,self.draft,self.error="plan",1,nil,nil
end

function M:load(c,modeFields,fields)
  local data,err=c.storage:read(filename)
  local stored=data and c.json:decode(data)
  -- A draft may consist of rests while the athlete is still assembling it.
  local valid=type(stored)=="table" and (#stored==0 or M.valid(stored,modeFields,fields,true))
  self:open(valid and stored or {})
  self.error=(data and not valid or not data and err~="not_found") and "read" or nil
end

function M:commit(c,id)
  local nextList=copy(self.program)
  local i=self.selected
  if id=="blockDeleteYes" then table.remove(nextList,i)
  else
    nextList[i]=copy(self.draft)
    local to=id=="blockEarlier" and i-1 or id=="blockLater" and i+1 or i
    if to<1 or to>#nextList then return end
    nextList[i],nextList[to]=nextList[to],nextList[i]
    i=to
  end
  if not self.fromHistory then
    local data=c.json:encode(nextList)
    if not data or not c.storage:write(filename,data) then self.error="save"; return end
  end
  self.program,self.selected=nextList,math.max(1,math.min(i,#nextList))
  self.view,self.draft,self.error="plan",nil,nil
end

function M:back()
  if self.view=="plan" then return false end
  self.view=self.view=="delete" and "edit" or "plan"
  if self.view=="plan" then
    self.draft=nil
    self.selected=math.max(1,math.min(self.selected,#self.program))
  end
  self.error=nil
  return true
end

local function timeLabel(p,ui)
  if M.isInterval(p.mode) and not p.blockSeconds then return ui.tr("Вручную","Manual") end
  local duration=M.duration(p)
  if not duration then return ui.tr("До финиша","Open end") end
  return (p.mode==2 and ui.tr("до ","up to ") or "")..ui.mmss(duration)
end

function M:draw(ui,c,g,w,h)
  local tr,button,fit=ui.tr,ui.button,ui.fitLabel
  local m,gap=18,8
  local width=w-2*m
  local title=tr("План тренировки","Workout plan")
  if self.view=="pick" then title=tr("Добавить блок","Add a block")
  elseif self.view=="edit" then title=ui.modeName(self.draft.mode)
  elseif self.view=="delete" then title=tr("Удалить блок?","Remove block?") end
  fit(c,g,m,18,title,"large",15,nil,width-122)
  button(c,g,w-m-112,11,112,48,tr("Назад","Back"),"back",15)
  ui.rect(g,m,70,width,2,15)
  local footer=h-72
  if self.error=="save" then
    fit(c,g,m,100,tr("Не удалось записать план","Could not save the plan"),"medium",15,nil,width)
    button(c,g,m,footer,width,54,tr("Повторить","Retry"),"blockRetry",15)
    return
  end
  if self.view=="plan" then
    local sum,open,capped=0,false,false
    for _,b in ipairs(self.program) do
      local duration=M.duration(b)
      sum,open,capped=sum+(duration or 0),open or not duration,capped or b.mode==2
    end
    local total=open and tr("Открытый финиш","Open end") or
      (capped and tr("До ","Up to ") or tr("Всего ","Total "))..ui.mmss(sum)
    local runnable=M.valid(self.program,ui.modeFields,ui.fields)
    if not runnable then total=tr("Добавьте рабочий блок","Add a work block") end
    if #self.program==limit then total=total..tr(" · 12 из 12 блоков"," · 12 of 12 blocks") end
    if #self.program>0 then fit(c,g,m,84,total,"medium",15,nil,width) end
    local current=math.ceil(self.selected/perPage)
    local first=(current-1)*perPage+1
    local pages=math.ceil(#self.program/perPage)
    local row=math.min(88,math.floor((footer-(pages>1 and 58 or 8)-122)/perPage))
    for i=first,math.min(first+perPage-1,#self.program) do
      local b=self.program[i]
      local y=122+(i-first)*row
      fit(c,g,m+6,y+8,i.." · "..ui.modeName(b.mode),"medium",15,nil,width*.64)
      fit(c,g,w-m-6,y+8,timeLabel(b,ui),"medium",15,"right",width*.32)
      ui.rect(g,m,y+row-3,width,1,15); ui.hit(m,y,width,row,"blockRow"..i)
    end
    if pages>1 then
      if current>1 then button(c,g,m,footer-56,80,48,"<","blockPrev",15) end
      fit(c,g,w/2,footer-46,current.."/"..pages,"medium",15,"center",120)
      if current<pages then button(c,g,w-m-80,footer-56,80,48,">","blockNext",15) end
    end
    if self.error=="read" then
      fit(c,g,m,145,tr("Не удалось прочитать план","Could not read the plan"),"medium",15,nil,width)
      button(c,g,m,footer,width,54,tr("Повторить","Retry"),"blocks",15)
      return
    elseif #self.program==0 then
      fit(c,g,m,100,tr("Добавьте первый таймер","Add the first timer"),"medium",15,nil,width)
    end
    local half=math.floor((width-gap)/2)
    if #self.program<limit then button(c,g,m,footer,runnable and half or width,54,tr("+ Блок","+ Block"),"blockAdd",15) end
    if runnable then ui.start(c,g,m+half+gap,footer,width-half-gap,54,"primary") end
  elseif self.view=="pick" then
    local half=math.floor((width-gap)/2)
    local row=math.min(86,math.floor((h-100)/4))
    for i,mode in ipairs({M.work,M.rest,1,2,3,4,5,6}) do
      local x=m+((i-1)%2)*(half+gap)
      button(c,g,x,86+math.floor((i-1)/2)*row,half,row-8,ui.modeName(mode),"blockMode"..mode,15)
    end
  elseif self.view=="delete" then
    fit(c,g,m,100,self.selected.." · "..ui.modeName(self.draft.mode),"medium",15,nil,width)
    button(c,g,m,footer,width,54,tr("Удалить блок","Remove block"),"blockDeleteYes",15)
  else
    local mode=self.draft.mode
    if M.isInterval(mode) then
      local seconds=self.draft.blockSeconds
      local half=math.floor((width-gap)/2)
      fit(c,g,m,86,tr("Длительность","Duration"),"medium",15,nil,width)
      button(c,g,m,126,half,64,tr("Вручную","Manual"),"blockManual",15,not seconds)
      button(c,g,m+half+gap,126,half,64,tr("По таймеру","Timed"),"fieldblockSeconds",15,seconds~=nil,
        seconds and ui.mmss(seconds))
    else
      local slotW=math.floor((width-2*gap)/3)
      for i=1,3 do
        local title,detail=ui.presetLabel(c,mode,i,slotW)
        button(c,g,m+(i-1)*(slotW+gap),84,slotW,46,title,"blockPreset"..i,15,false,detail)
      end
    end
    local top=140
    local existing=self.program[self.selected]
    local keys=ui.modeFields[mode]
    if keys then
      local step=math.min(80,math.floor((footer-(existing and 60 or 4)-top)/#keys))
      for i,key in ipairs(keys) do ui.field(c,g,w,top+(i-1)*step,key) end
    end
    if existing then
      local third=math.floor((width-2*gap)/3)
      if self.selected>1 then button(c,g,m,footer-56,third,48,tr("Раньше","Earlier"),"blockEarlier",15) end
      if self.selected<#self.program then button(c,g,m+third+gap,footer-56,third,48,tr("Позже","Later"),"blockLater",15) end
      button(c,g,w-m-third,footer-56,third,48,tr("Удалить","Remove"),"blockDelete",15)
    end
    button(c,g,m,footer,width,54,tr("Сохранить блок","Save block"),"blockSave",15,true)
  end
end

function M:action(id,c,ui,cfg)
  if id=="blockAdd" and #self.program<limit then
    self.view,self.selected="pick",#self.program+1
  elseif id=="blockManual" and self.draft and M.isInterval(self.draft.mode) then
    self.draft.blockSeconds=nil
  elseif id=="blockPrev" or id=="blockNext" then
    local current=math.ceil(self.selected/perPage)
    self.selected=(current+(id=="blockNext" and 1 or -1)-1)*perPage+1
  elseif id=="blockDelete" then self.view="delete"
  elseif id=="blockRetry" then self:commit(c,self.failedAction)
  elseif id=="blockSave" or id=="blockDeleteYes" or id=="blockEarlier" or id=="blockLater" then
    self.failedAction=id; self:commit(c,id)
  else
    local row=tonumber(id:match("^blockRow(%d+)$"))
    local mode=tonumber(id:match("^blockMode(%d)$"))
    local slot=tonumber(id:match("^blockPreset(%d)$"))
    if row and self.program[row] then
      self.selected,self.draft,self.view=row,copy(self.program[row]),"edit"
    elseif mode and mode~=0 and (ui.modeFields[mode] or M.isInterval(mode)) then
      self.draft={mode=mode}
      for _,k in ipairs(ui.modeFields[mode] or {}) do self.draft[k]=cfg[k] end
      self.view="edit"
    elseif slot and self.draft and ui.modeFields[self.draft.mode] and self.draft.mode>0 then
      for _,k in ipairs(ui.modeFields[self.draft.mode]) do
        self.draft[k]=ui.preset(self.draft.mode,slot,k)
      end
    end
  end
end

return M
