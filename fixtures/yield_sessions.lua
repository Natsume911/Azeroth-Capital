
-- A Yield addon save written by hand for the engine's tests (synthetic
-- numbers, the fixtures' character): the shape the app reads from
-- Yield.lua to import a player's earlier sessions, never the addon's own
-- data. crates/capital-engine/src/import.rs `yield_sessions` reads it.
YieldDB = {
	["version"] = 2,
	["characters"] = {
		["Player-1403-0A1B2C3D"] = {
			["name"] = "Liraen",
			["nextSessionID"] = 6,
			["sessions"] = {
				-- Everything before sessions existed, summed: not a session.
				{
					["id"] = 1,
					["legacy"] = true,
					["startTime"] = 1764000000,
					["seconds"] = 90000,
					["time"] = { [1429] = { [""] = 90000 } },
					["sources"] = { ["c:990701"] = { ["kind"] = "mob", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 900 } } } } } },
				},
				-- Wolves (and their skins), a herb node, fishing, a chest, a
				-- container, a coin share and a creature in an instance.
				{
					["id"] = 2,
					["startTime"] = 1765100000,
					["seconds"] = 1800,
					["xp"] = 4200,
					["time"] = { [1429] = { ["Goldshire"] = 1500, [""] = 200 }, [1436] = { [""] = 100 } },
					["sources"] = {
						["c:990701"] = { ["kind"] = "mob", ["locations"] = { [1429] = { ["Goldshire"] = {
							["solo"] = { ["kills"] = 30, ["looted"] = 30, ["skins"] = 10, ["money"] = 2400, ["items"] = { [990502] = 18 }, ["skinItems"] = { [990505] = 12 } },
							["group"] = { ["kills"] = 5, ["money"] = 300, ["items"] = { [990502] = 2 } },
						} } } },
						["o:990801"] = { ["kind"] = "herbalism", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 12, ["items"] = { [2447] = 30 } } } } } },
						["fishing"] = { ["kind"] = "fishing", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 6, ["items"] = { [765] = 6 } } } } } },
						["o:424242"] = { ["kind"] = "chest", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 1, ["money"] = 500, ["items"] = { [3371] = 1 } } } } } },
						["i:5523"] = { ["kind"] = "container", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 2, ["items"] = { [3371] = 2 } } } } } },
						["party-coin"] = { ["kind"] = "gold", ["locations"] = { [1429] = { [""] = { ["group"] = { ["money"] = 120 } } } } },
						["c:5"] = { ["kind"] = "mob", ["locations"] = { [-36] = { [""] = { ["solo"] = { ["kills"] = 4, ["money"] = 99 } } } } },
					},
				},
				-- Items packed as text.
				{
					["id"] = 3,
					["startTime"] = 1765200000,
					["endTime"] = 1765201000,
					["seconds"] = 900,
					["time"] = { [1436] = { [""] = 900 } },
					["sources"] = {
						["c:990704"] = { ["kind"] = "mob", ["locations"] = { [1436] = { [""] = { ["solo"] = { ["kills"] = 9, ["money"] = 900, ["items"] = "990502:1;990506:2" } } } } },
					},
				},
				-- Mostly inside an instance: left out.
				{
					["id"] = 4,
					["startTime"] = 1765300000,
					["seconds"] = 1200,
					["time"] = { [-36] = { [""] = 1200 } },
					["sources"] = { ["c:5"] = { ["kind"] = "mob", ["locations"] = { [-36] = { [""] = { ["solo"] = { ["kills"] = 20 } } } } } },
				},
				-- Half a minute: left out.
				{
					["id"] = 5,
					["startTime"] = 1765400000,
					["seconds"] = 30,
					["time"] = { [1429] = { [""] = 30 } },
					["sources"] = { ["c:990701"] = { ["kind"] = "mob", ["locations"] = { [1429] = { [""] = { ["solo"] = { ["kills"] = 1 } } } } } },
				},
			},
		},
	},
}
