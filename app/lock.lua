local Stats=require("statistics")
local names={
  {"AMRAP","AMRAP"},{"На время","For Time"},{"EMOM","EMOM"},{"Табата","Tabata"},
  {"Станции","Stations"},{"Раунды на время","Each round for time"},{"Блоки","Blocks"}
}

function on_draw(c,g)
  local data=c.state.statistics or {}
  local language=data.language or 2
  local period=data.period or 7
  local total,modes=Stats.totals(data,Stats.today(c.clock:now()),period)
  local w,h=g:size()
  local m=math.floor(math.min(w,h)*.06)
  local number=tostring(total)
  local numberFont=c.fonts.size and c.fonts:size(64,number) or c.fonts.large
  local header=math.max(numberFont.line_height or 72,
    (c.fonts.large.line_height or 40)+(c.fonts.small.line_height or 24))
  local top=m+header+m
  local count=modes[7]>0 and 7 or 6
  local row=(h-m-top)//count
  local function text(x,y,value,font,align)
    g:text(x,y,value,{font=font,color=15,align=align or "left"})
  end
  g:clear(0)
  text(m,m,Stats.periodLabel(period,language==2),c.fonts.large)
  text(w-m,m,number,numberFont,"right")
  text(m,m+(c.fonts.large.line_height or 40),language==2 and "Workouts" or "Тренировки",c.fonts.small)
  for mode=1,count do
    local y=top+(mode-1)*row
    g:rect(m,y,w-2*m,1,{fill=true,color=15})
    local baseline=y+math.max(1,(row-(c.fonts.medium.line_height or 30))//2)
    text(m,baseline,names[mode][language],c.fonts.medium)
    text(w-m,baseline,tostring(modes[mode]),c.fonts.medium,"right")
  end
end
