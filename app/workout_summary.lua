local Result=require("workout_result")
local M={}

function M.status(record,tr)
  if record.status=="INTERRUPTED" then return tr("Прервана","Interrupted") end
  if record.status=="STOPPED" then return tr("Остановлена","Stopped") end
  if record.status=="TIME CAP" then return "TIME CAP" end
  return tr("Финиш","Finish")
end

local function points(record)
  local sum,count=0,0
  for _,score in pairs(record.scores) do sum,count=sum+score,count+1 end
  return sum,count
end

function M.brief(record,tr,mmss)
  local saved=Result.format(record,tr)
  if saved=="" then
    if record.status=="FINISH" and record.mode==1 then
      saved=tr("Кругов: ","Rounds: ")..#record.splits
    elseif record.status=="FINISH" and record.mode==5 then
      local sum,n=points(record)
      if n>0 then saved=sum..tr(" очк."," pts") end
    end
    if saved=="" then saved=mmss(record.ms/1000) end
  end
  if record.status=="FINISH" then return saved end
  return M.status(record,tr).." · "..saved
end

local function recordedRounds(record,tr,mmss)
  local saved=record.result
  local lines={}
  if not saved then return lines end
  local unit
  if saved.kind=="roundReps" then unit=tr(" повт."," reps")
  elseif saved.kind=="roundPoints" then unit=tr(" очк."," pts")
  elseif saved.kind~="roundTime" then return lines end
  local indices={}
  for key in pairs(saved) do
    local i=tonumber(key:match("^round(%d+)$"))
    if i then indices[#indices+1]=i end
  end
  table.sort(indices)
  for _,i in ipairs(indices) do
    local value=saved["round"..i]
    local shown=unit and value..unit or mmss(value)
    lines[#lines+1]=tr("Раунд ","Round ")..i.."     "..shown
  end
  return lines
end

function M.details(record,tr,mmss)
  local lines={}
  local splits=record.splits
  local rounds=record.result and record.result.rounds
  local mismatch=rounds~=nil and tonumber(rounds)~=#splits
  if record.mode==5 then
    local score=record.result
    local perRound=score and (score.kind=="roundPoints" or score.kind=="roundReps")
    local count=record.rounds
    if perRound then
      for key in pairs(score) do
        count=math.max(count,tonumber(key:match("^round(%d+)$")) or 0)
      end
    end
    local sum,n=0,0
    for i=1,count do
      local measured=record.scores[i]
      local value=measured
      if perRound then value=score["round"..i] end
      if value~=nil then sum,n=sum+value,n+1 end
      lines[i]=tr("Раунд ","Round ")..i.."     "..(value or "—")
      if perRound and value~=measured then
        lines[i]=lines[i]..tr(" · на таймере: "," · timer: ")..(measured or "—")
      end
    end
    local unit=score and score.kind=="roundReps" and tr("Повторы  ","Reps  ") or tr("Очки  ","Points  ")
    if score and not perRound then
      unit=tr("На таймере · ","On timer · ")..unit
      for _,line in ipairs(recordedRounds(record,tr,mmss)) do lines[#lines+1]=line end
    end
    return unit..(n>0 and tostring(sum) or "—")..
      tr("   Раундов с очками  ","   Rounds scored  ")..n.."/"..count,lines
  end
  if record.mode==1 or record.mode==6 or (record.mode==2 and record.target>0) then
    local sum,best=0,nil
    for i,ms in ipairs(splits) do
      sum=sum+ms
      best=math.min(best or ms,ms)
      lines[i]=(mismatch and tr("Интервал ","Interval ") or tr("Круг ","Round "))..i.."     "..mmss(ms/1000)
    end
    local submitted=record.result
    if submitted and submitted.kind=="roundTime" and record.mode==6 then
      local count=#splits
      for key in pairs(submitted) do count=math.max(count,tonumber(key:match("^round(%d+)$")) or 0) end
      for i=1,count do
        local original=splits[i] and math.floor(splits[i]/1000)
        local edited=submitted["round"..i]
        if edited~=original then
          lines[i]=tr("Раунд ","Round ")..i.."     "..(edited and mmss(edited) or "—")
            ..tr(" · на таймере: "," · timer: ")..(original and mmss(original) or "—")
        elseif not lines[i] then lines[i]=tr("Раунд ","Round ")..i.."     —" end
      end
    elseif submitted then
      for _,line in ipairs(recordedRounds(record,tr,mmss)) do lines[#lines+1]=line end
    end
    local count=tr("Кругов: ","Rounds: ")..#splits
    if mismatch then
      count=tr("Отметок: ","Marks: ")..#splits..tr(" · В результате: "," · Recorded rounds: ")..rounds
    end
    if best then
      local label=mismatch and tr("Интервалы · ср. / мин.  ","Intervals · avg / min  ")
                          or tr("Круги · средний / лучший  ","Rounds · avg / best  ")
      table.insert(lines,1,label..mmss(math.floor(sum/#splits/1000+0.5)).." / "..mmss(best/1000))
    end
    if record.mode~=6 and record.ms-sum>=1000 then
      lines[#lines+1]=(mismatch and tr("После отметки  ","Since last mark  ") or
        tr("Незавершённый круг  ","Unfinished round  "))..mmss((record.ms-sum)/1000)
    end
    return count,lines
  end
  lines=recordedRounds(record,tr,mmss)
  if record.mode==3 or record.mode==4 then
    return tr("Завершено раундов: ","Completed rounds: ")..record.rounds.."/"..record.target,lines
  end
  return tr("Общее время  ","Elapsed  ")..mmss(record.ms/1000),lines
end

return M
