-- Per-exercise targets are used to score an unfinished benchmark round.
local cindyMoves = {
  {"Подтягивания", "Pull-ups", 5}, {"Отжимания", "Push-ups", 10},
  {"Приседания", "Air squats", 15}
}
local maryMoves = {
  {"Отжимания в стойке", "Handstand push-ups", 5},
  {"Приседания на одной ноге", "Single-leg squats", 10},
  {"Подтягивания", "Pull-ups", 15}
}
local function stationWod(name, score, stations, loads)
  local lines = {
    {"3 раунда на максимум повторов", "3 rounds for maximum reps"},
    {"По 1 мин на станцию", "1 minute at each station"},
    {"Между раундами 1 мин отдыха", "Rest 1 minute between rounds"}
  }
  for i, station in ipairs(stations) do
    local load = loads[i]
    lines[#lines+1] = load and {station[1].."   "..load[1], station[2].."   "..load[2]} or station
  end
  lines[#lines+1] = {"Rx М/Ж, вес и высота округлены", "Rx loads and heights shown as men/women"}
  return {name=name, score=score, mode=5, stations=stations, lines=lines,
    overrides={stations=5, stationSecs=60, stationRounds=3, stationRest=60}}
end
-- Saved selections refer to these positions. Append new benchmarks at the end.
return {
  {name="Cindy", score="rounds", moves=cindyMoves, mode=1, overrides={minutes=20}, lines={
    {"Максимум кругов за 20 минут", "As many rounds as possible in 20 minutes"},
    {"5 подтягиваний", "5 pull-ups"}, {"10 отжиманий", "10 push-ups"},
    {"15 приседаний", "15 air squats"}}},
  {name="Fran", score="time", mode=2, overrides={cap=0,timeRounds=0}, lines={
    {"21, 15 и 9 повторений на время", "21, 15 and 9 reps of each, for time"},
    {"Трастеры со штангой", "Barbell thrusters"}, {"Подтягивания", "Pull-ups"},
    {"Rx М/Ж   43/29,5 кг", "Rx men/women   95/65 lb"}}},
  {name="Chelsea", score="rounds", moves=cindyMoves, mode=3, overrides={emomRounds=30, every=60}, lines={
    {"Каждую минуту в течение 30 минут", "Every minute for 30 minutes"},
    {"5 подтягиваний", "5 pull-ups"}, {"10 отжиманий", "10 push-ups"},
    {"15 приседаний", "15 air squats"}}},
  stationWod("Fight Gone Bad", "roundPoints", {
    {"Броски мяча в цель", "Wall-ball shots"}, {"Тяга сумо до подбородка", "Sumo deadlift high pulls"},
    {"Прыжки на тумбу", "Box jumps"}, {"Жимовой швунг", "Push presses"},
    {"Гребля (калории)", "Row for calories"}}, {
    {"9/6,4 кг на 3/2,7 м", "20/14 lb to 10/9 ft"}, {"34/25 кг", "75/55 lb"},
    {"51 см", "20 in"}, {"34/25 кг", "75/55 lb"}}),
  stationWod("Hope", "roundReps", {
    {"Бёрпи", "Burpees"}, {"Рывок в стойку", "Power snatches"},
    {"Прыжки на тумбу", "Box jumps"}, {"Трастеры", "Thrusters"},
    {"Подтягивания до груди", "Chest-to-bar pull-ups"}}, {
    [2]={"34/25 кг", "75/55 lb"}, [3]={"61/51 см", "24/20 in"}, [4]={"34/25 кг", "75/55 lb"}}),
  {name="Barbara", score="roundTime", mode=6, overrides={splitRounds=5, splitRest=180}, lines={
    {"5 раундов, каждый на время", "5 rounds, time each separately"},
    {"20 подтягиваний", "20 pull-ups"}, {"30 отжиманий", "30 push-ups"},
    {"40 подъёмов корпуса", "40 sit-ups"}, {"50 приседаний", "50 air squats"},
    {"Между раундами 3 минуты отдыха", "Rest 3 minutes between rounds"}}},
  {name="Helen", score="time", mode=2, overrides={cap=0,timeRounds=3}, lines={
    {"3 раунда на время", "3 rounds for time"},
    {"400 м бега", "Run 400 m"}, {"21 мах гирей", "21 kettlebell swings"},
    {"12 подтягиваний", "12 pull-ups"}, {"Rx М/Ж   24/16 кг", "Rx men/women   53/35 lb"}}},
  {name="Grace", score="time", mode=2, overrides={cap=0,timeRounds=0}, lines={
    {"30 повторений на время", "30 reps for time"},
    {"Взятие штанги на грудь и толчок", "Clean and jerk"},
    {"Rx М/Ж   61/43 кг", "Rx men/women   135/95 lb"}}},
  {name="Isabel", score="time", mode=2, overrides={cap=0,timeRounds=0}, lines={
    {"30 повторений на время", "30 reps for time"},
    {"Рывок штанги", "Barbell snatch"},
    {"Rx М/Ж   61/43 кг", "Rx men/women   135/95 lb"}}},
  {name="Annie", score="time", mode=2, overrides={cap=0,timeRounds=0}, lines={
    {"50, 40, 30, 20, 10 на время", "50, 40, 30, 20, 10 reps for time"},
    {"В каждом раунде оба упражнения", "Do both movements each round"},
    {"Двойные прыжки со скакалкой", "Double-unders"}, {"Подъёмы корпуса", "Sit-ups"}}},
  {name="Angie", score="time", mode=2, overrides={cap=0,timeRounds=0}, lines={
    {"На время, упражнения по порядку", "For time, finish each movement in order"},
    {"100 подтягиваний", "100 pull-ups"}, {"100 отжиманий", "100 push-ups"},
    {"100 подъёмов корпуса", "100 sit-ups"}, {"100 приседаний", "100 air squats"}}},
  {name="Mary", score="rounds", moves=maryMoves, mode=1, overrides={minutes=20}, lines={
    {"Максимум кругов за 20 минут", "As many rounds as possible in 20 minutes"},
    {"5 отжиманий в стойке на руках", "5 handstand push-ups"},
    {"10 приседаний на одной ноге, чередуя", "10 single-leg squats, alternating"},
    {"15 подтягиваний", "15 pull-ups"}}}
}
