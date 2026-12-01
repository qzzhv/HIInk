local loaded, R = pcall(dofile, "app/workout_result.lua")
assert(loaded, "workout result editor must be loadable")
local workouts = dofile("app/workouts.lua")
local function ru(a, b) return a end
local function en(a, b) return b end
local function act(d, id) return R.action(d, "result:" .. id) end
local function enter(d, field, keys)
  act(d, "field:" .. field)
  act(d, "key:clear")
  for i = 1, #keys do act(d, "key:" .. keys:sub(i, i)) end
  act(d, "key:ok")
end
local function summary(d, tr) return R.format({result=R.value(d)}, tr or en) end

-- Changing the counted rounds and selecting the second exercise include the first exercise once.
local record = {mode=1, ms=1200000, wod=1, splits={1,2,3,4,5,6,7}, status="FINISH"}
local d = R.open(record, workouts[1])
assert(R.value(d).rounds == 7)
enter(d, "rounds", "8")
act(d, "movement")
act(d, "move:2")
enter(d, "movementReps", "7")
assert(summary(d, ru) == "8 кругов + 12 повторов")
assert(#record.splits == 7 and record.result == nil)
assert(act(d, "save") == "save")

enter(d, "movementReps", "0")
assert(R.value(d).extra == 5 and R.value(d).movementReps == 0)
act(d, "movement")
act(d, "move:3")
enter(d, "movementReps", "15")
assert(R.value(d).rounds == 9 and R.value(d).extra == 0)
record.result = R.value(d)
d = R.open(record, workouts[1])
assert(R.value(d).rounds == 9 and R.value(d).extra == 0)
enter(d, "rounds", "2")
assert(act(d, "cancel") == "cancel" and record.result.rounds == 9)

-- Free timer format changes preserve zero, blank fields, and comma or period input.
local free = {mode=1, splits={}}
d = R.open(free, nil)
enter(d, "rounds", "0")
enter(d, "extra", "8")
assert(summary(d) == "0 rounds + 8 reps")
for _, item in ipairs({{"kg","85,5","85.5 kg"}, {"m","0.25","0.25 m"}, {"kcal","0","0 kcal"}}) do
  act(d, "formats")
  act(d, "kind:" .. item[1])
  enter(d, "amount", item[2])
  assert(summary(d) == item[3], summary(d))
end
enter(d, "amount", "")
assert(summary(d) == "")
free.result = R.value(d)
assert(summary(R.open(free)) == "")

-- Editing time, per-round scores and capped volume leaves measured data untouched.
local ft = {mode=2, splits={1200, 3400}, ms=822000, status="FINISH"}
d = R.open(ft, workouts[7])
assert(summary(d) == "13:42")
enter(d, "time", "1250")
assert(summary(d) == "12:50" and ft.ms == 822000)
ft.status = "TIME CAP"
ft.ms = 900000
d = R.open(ft, workouts[7])
assert(R.value(d).kind == "cap" and R.value(d).rounds == 2)
enter(d, "extra", "3")
assert(R.value(d).extra == 3 and ft.ms == 900000 and ft.status == "TIME CAP")

local stations = {mode=5, scores={[1]=8,[3]=0}, rounds=3, status="FINISH"}
d = R.open(stations, workouts[4])
assert(R.value(d).round1 == 8 and R.value(d).round2 == nil and R.value(d).round3 == 0)
act(d, "roundNext")
enter(d, "round2", "7")
assert(summary(d) == "15 points" and stations.scores[2] == nil)
local freeStations = R.open(stations)
act(freeStations, "formats")
act(freeStations, "kind:points")
assert(summary(freeStations) == "8 points")
local unscored = R.open({mode=5, scores={}})
act(unscored, "formats")
act(unscored, "kind:points")
assert(summary(unscored) == "")
local barbara = {mode=6, rounds=5, splits={67200, 72800}}
d = R.open(barbara, workouts[6])
assert(R.value(d).round1 == 67 and R.value(d).round2 == 72 and R.value(d).round3 == nil)
-- Every value can be entered through visible targets in either display orientation.
local function screen(draft, tr, w, h)
  local drawn, texts = {}, {}
  local ui = {tr=tr}
  ui.button = function(c,g,x,y,width,height,title,id)
    assert(x>=0 and y>=0 and width>0 and height>0 and x+width<=w and y+height<=h, title)
    assert(not drawn[id], id)
    drawn[id] = title
  end
  ui.fitLabel = function(c,g,x,y,title) texts[#texts+1] = title end
  R.draw(draft, ui, {}, {}, w, h)
  return drawn, table.concat(texts, " ")
end
for _, dims in ipairs({{480,800}, {800,480}}) do
  for _, tr in ipairs({ru,en}) do
    local w,h = dims[1],dims[2]
    for _, mode in ipairs({3,4}) do
      d = R.open({mode=mode})
      local choices = screen(d,tr,w,h)
      assert(choices["result:kind:kg"] and choices["result:kind:reps"] and choices["result:cancel"])
      assert(not choices["result:save"] and R.action(d,"back") == "cancel")
    end
    act(d,"kind:kg")
    local buttons = screen(d,tr,w,h)
    assert(buttons["result:field:amount"])
    act(d,"field:amount")
    buttons = screen(d,tr,w,h)
    assert(buttons["result:key:0"] and buttons["result:key:9"] and buttons["result:key:ok"])
    local separator = tr(",",".")
    assert(buttons["result:key:"..separator])
    act(d,"key:2")
    act(d,"key:"..separator)
    act(d,"key:5")
    act(d,"key:ok")
    local _, shown = screen(d,tr,w,h)
    assert(shown:find(tr("2,5 кг","2.5 kg"),1,true), shown)
    local reopened = R.open({mode=4,result=R.value(d)})
    buttons = screen(reopened,tr,w,h)
    assert(buttons["result:field:amount"] and buttons["result:formats"])
    act(reopened,"formats")
    assert(act(reopened,"cancel") == nil and summary(reopened,tr) == tr("2,5 кг","2.5 kg"))
  end
end
-- A mistyped number cannot wrap the total on a 32-bit device.
d = R.open({mode=5,rounds=3})
enter(d,"round1","999999999")
assert(R.value(d).round1 == nil)
assert(screen(d,en,800,480)["result:key:clear"])
R.action(d,"back")
enter(d,"round1","9000000")
act(d,"roundNext")
enter(d,"round2","9000000")
assert(R.value(d).round1 == 9000000 and R.value(d).round2 == nil)

-- A free station timer can record individual round times alongside its measured points.
package.path="app/?.lua;"..package.path
local Summary=require("workout_summary")
local function mmss(seconds) return string.format("%02d:%02d",seconds//60,seconds%60) end
stations.result={kind="roundTime",round1=62,round3=0}
local title, lines=Summary.details(stations,en,mmss)
assert(title:find("On timer · Points  8",1,true))
assert(table.concat(lines,"\n"):find("Round 1     01:02",1,true))
assert(table.concat(lines,"\n"):find("Round 3     00:00",1,true))
print("workout result tests passed")
