-- Synthetic sample of the SavedVariables file written by the Azeroth Capital
-- addon (schema 2), in the exact layout the game client produces.
-- Characters, GUIDs, amounts and timestamps are invented for tests.

AzerothCapitalDB = {
	["schema"] = 2,
	["addon"] = "0.2.0",
	["client"] = {
		["interface"] = 16001,
		["build"] = "1.16.0",
		["locale"] = "itIT",
		["region"] = "eu",
	},
	["settings"] = {
		["ruleset"] = "normal",
	},
	["characters"] = {
		["Player-0000-0A1B2C3D"] = {
			["guid"] = "Player-0000-0A1B2C3D",
			["name"] = "Liraen",
			["faction"] = "Alliance",
			["race"] = "Human",
			["class"] = "PRIEST",
			["level"] = 38,
			["money"] = 312045,
			["updated"] = 1765003600,
			["seen"] = {
				["bags"] = 1765003600,
				["money"] = 1765003600,
				["bank"] = 1765000000,
				["professions"] = 1765001000,
				["auctions"] = 1765002000,
			},
			["bags"] = {
				{
					["i"] = 2447,
					["n"] = 20,
				}, -- [1]
				{
					["i"] = 2447,
					["n"] = 20,
				}, -- [2]
				{
					["i"] = 765,
					["n"] = 7,
				}, -- [3]
				{
					["i"] = 6948,
					["n"] = 1,
					["b"] = true,
				}, -- [4]
				{
					["i"] = 7909,
					["n"] = 1,
					["v"] = "item:7909::::::1019",
				}, -- [5]
			},
			["bank"] = {
				{
					["i"] = 3371,
					["n"] = 60,
				}, -- [1]
			},
			["auctions"] = {
				{
					["i"] = 118,
					["n"] = 5,
					["p"] = 4500,
					["t"] = 43200,
				}, -- [1]
			},
			["professions"] = {
				{
					["name"] = "Alchemy",
					["rank"] = 165,
					["max"] = 225,
				}, -- [1]
				{
					["name"] = "Herbalism",
					["rank"] = 170,
					["max"] = 225,
				}, -- [2]
			},
			["recipes"] = {
				[2330] = true,
				[2332] = true,
				[3170] = true,
				[7836] = true,
				[9999] = false,
			},
			["currencies"] = {
				{
					["id"] = 3402,
					["name"] = "Merchant's Favor",
					["n"] = 37,
				}, -- [1]
			},
			["reputations"] = {
				{
					["id"] = 2586,
					["name"] = "Azeroth Commerce Authority",
					["reaction"] = 5,
					["value"] = 1200,
					["max"] = 6000,
				}, -- [1]
			},
			["invoices"] = {
				{
					["kind"] = "sale",
					["item"] = "Elixir of Lion's Strength",
					["n"] = 5,
					["amount"] = 42750,
					["cut"] = 2250,
					["who"] = "Somebuyer",
					["at"] = 1764990000,
				}, -- [1]
				{
					["kind"] = "purchase",
					["item"] = "Peacebloom",
					["n"] = 20,
					["amount"] = 6000,
					["who"] = "Someseller",
					["at"] = 1764980000,
				}, -- [2]
			},
		},
		["Player-0000-0E0F1011"] = {
			["name"] = "Gorvash",
			["region"] = "eu",
			["ruleset"] = "RPPVP",
			["faction"] = "Horde",
			["level"] = 12,
			["money"] = 845,
			["updated"] = 1764900000,
			["bags"] = {
			},
			["recipes"] = {
			},
		},
		["Player-0000-BROKEN"] = {
			["level"] = 1,
		},
	},
	["schematics"] = {
		[2330] = {
			["name"] = "Minor Healing Potion",
			["prof"] = "Alchemy",
			["out"] = 118,
			["min"] = 1,
			["max"] = 1,
			["r"] = {
				{
					2447, -- [1]
					1, -- [2]
				}, -- [1]
				{
					765, -- [1]
					1, -- [2]
				}, -- [2]
				{
					3371, -- [1]
					1, -- [2]
				}, -- [3]
			},
		},
		[7836] = {
			["name"] = "Synthetic Random Yield",
			["prof"] = "Alchemy",
			["out"] = 6370,
			["min"] = 1,
			["max"] = 3,
			["r"] = {
				{
					6358, -- [1]
					2, -- [2]
				}, -- [1]
			},
		},
		[9999] = {
			["name"] = "No reagents",
			["out"] = 1,
			["r"] = {
			},
		},
	},
	["points"] = {
		{
			["zone"] = "Elwynn Forest",
			["map"] = 1429,
			["x"] = 41.25,
			["y"] = 65.5,
			["name"] = "Peacebloom",
			["kind"] = "herb",
			["at"] = 1764950000,
			["by"] = "Player-0000-0A1B2C3D",
		}, -- [1]
		{
			["zone"] = "Elwynn Forest",
			["x"] = 141.25,
			["y"] = 65.5,
			["name"] = "Bad",
		}, -- [2]
	},
	["purchases"] = {
		["generated"] = 1765000000,
		["log"] = {
			{
				["at"] = 1765002500,
				["c"] = "Player-0000-0A1B2C3D",
				["i"] = 2447,
				["n"] = 10,
				["s"] = 1000,
			}, -- [1]
			{
				["at"] = 1765002600,
				["c"] = "Player-9999-UNKNOWN",
				["i"] = 2447,
				["n"] = 5,
				["s"] = 500,
			}, -- [2]
			{
				["at"] = 1765002700,
				["c"] = "Player-0000-0A1B2C3D",
				["i"] = 2447,
				["n"] = -3,
			}, -- [3]
			{
				["at"] = 1765002800,
				["c"] = "Player-0000-0A1B2C3D",
				["i"] = 3371,
				["n"] = 20,
				["s"] = 400,
				["v"] = true,
			}, -- [4]
		},
	},
}
