-- Azeroth Capital — the file loaded right after the app's data
-- (Data/AppData.lua): marks the moment the game finished reading it, for
-- /ac perf (Perf.lua times it from the line before).

local _, ns = ...
ns.PerfMark = true
if ns.Perf then ns.Perf.AppDataLoaded() end
