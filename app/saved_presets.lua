-- Three independent snapshots of timer parameters for each mode.
local M={perMode=3}
local path="presets.txt"

function M.index(mode,slot)
  return (mode-1)*M.perMode+slot
end

function M.load(storage,modeFields,fields)
  local slots={}
  local ok,data=pcall(storage.read,storage,path)
  if not ok or type(data)~="string" then return slots end
  for line in data:gmatch("[^\r\n]+") do
    local id,raw=line:match("^(%d+)=([%d,]+)$")
    local index=tonumber(id)
    if index and index>=1 and index<=#modeFields*M.perMode then
      local mode=math.floor((index-1)/M.perMode)+1
      local keys=modeFields[mode]
      -- For Time presets written before round goals contained only the cap.
      if mode==2 and raw:match("^%d+$") then raw=raw..",0" end
      local snapshot,count={},0
      for part in (raw..","):gmatch("([^,]*),") do
        count=count+1
        local key=keys[count]
        local spec,value=fields[key],tonumber(part)
        if not spec or not value or value<spec[1] or value>spec[2] then break end
        snapshot[key]=value
      end
      if count==#keys and snapshot[keys[count]] then slots[index]=snapshot end
    end
  end
  return slots
end

function M.save(storage,slots,modeFields,mode,slot,cfg)
  local index=M.index(mode,slot)
  local snapshot={}
  for _,key in ipairs(modeFields[mode]) do snapshot[key]=cfg[key] end
  local rows={}
  for m,keys in ipairs(modeFields) do
    for n=1,M.perMode do
      local i=M.index(m,n)
      local values=i==index and snapshot or slots[i]
      if values then
        local row={}
        for _,key in ipairs(keys) do row[#row+1]=values[key] end
        rows[#rows+1]=i.."="..table.concat(row,",")
      end
    end
  end
  local ok,written,err=pcall(storage.write,storage,path,table.concat(rows,"\n"))
  if not ok or written==false or err then return false end
  slots[index]=snapshot
  return true
end

return M
