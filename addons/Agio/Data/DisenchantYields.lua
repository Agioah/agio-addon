local Agio = _G.Agio or {}
_G.Agio = Agio

-- Disenchant reference yields (Agio.DisenchantYields): pure data, no client calls and no functions. Loaded before the
-- core engine (Core/Disenchant.lua). Spec: docs/spec/08-PROFESSIONS-HUB.md. Built from the finished research
-- table docs/research/item-data/disenchant-reference-table.md, which uses public sources only (proposal decision 16).
--
-- Sources: the public Classic disenchanting tables of Warcraft Wiki (https://warcraft.wiki.gg/wiki/Disenchanting_tables),
-- one section per row. The bands are the DB2 ItemDisenchantLoot bands of build 1.60.1.71139
-- (docs/research/item-data/ItemDisenchantLoot.csv). A reference row covers a whole DB2 band; a band without a verified
-- public row carries `unverified` and gets no reference row (proposal decisions 11 and 12).
-- Forever gate: the reference applies to the build string below ("1.60."). No value is copied from any addon. PrettyTooltip
-- (MIT, FallenShard, Data/Disenchant.lua) was used as a cross-check only; its values are not copied here.
--
-- Row format: { materialId, chance (percent), min, max }. The chances of one band sum to 100. Uncommon weapon 5-15 uses
-- the public "Uncommon: Weapons" 6-15 row for the whole DB2 band (its item level 5 is not in the public table).

local WIKI = "warcraft.wiki.gg Disenchanting_tables"

Agio.DisenchantYields = {
	build = "1.60.",

	-- Materials the reference rows and the learning may produce (24 ids). The names are in materialNames below. Arcane Dust (22445) and later materials are not on this build.
	materials = {
		10938, -- Lesser Magic Essence
		10939, -- Greater Magic Essence
		10940, -- Strange Dust
		10978, -- Small Glimmering Shard
		10998, -- Lesser Astral Essence
		11082, -- Greater Astral Essence
		11083, -- Soul Dust
		11084, -- Large Glimmering Shard
		11134, -- Lesser Mystic Essence
		11135, -- Greater Mystic Essence
		11137, -- Vision Dust
		11138, -- Small Glowing Shard
		11139, -- Large Glowing Shard
		11174, -- Lesser Nether Essence
		11175, -- Greater Nether Essence
		11176, -- Dream Dust
		11177, -- Small Radiant Shard
		11178, -- Large Radiant Shard
		14343, -- Small Brilliant Shard
		14344, -- Large Brilliant Shard
		16202, -- Lesser Eternal Essence
		16203, -- Greater Eternal Essence
		16204, -- Illusion Dust
		20725, -- Nexus Crystal
	},

	-- The shipped names of the materials (es and en, Wowhead Classic item tooltips). They are a last resort only: the
	-- client's own name always comes first, and these show while the client has none yet (Agio.ItemInfo.KnownName, read by
	-- Agio.ItemInfo.Name).
	materialNames = {
		[10938] = { en = "Lesser Magic Essence", es = "Esencia mágica inferior" },
		[10939] = { en = "Greater Magic Essence", es = "Esencia mágica superior" },
		[10940] = { en = "Strange Dust", es = "Polvo extraño" },
		[10978] = { en = "Small Glimmering Shard", es = "Fragmento de luz trémula pequeño" },
		[10998] = { en = "Lesser Astral Essence", es = "Esencia astral inferior" },
		[11082] = { en = "Greater Astral Essence", es = "Esencia astral superior" },
		[11083] = { en = "Soul Dust", es = "Polvo de alma" },
		[11084] = { en = "Large Glimmering Shard", es = "Fragmento con luz trémula grande" },
		[11134] = { en = "Lesser Mystic Essence", es = "Esencia mística inferior" },
		[11135] = { en = "Greater Mystic Essence", es = "Esencia mística superior" },
		[11137] = { en = "Vision Dust", es = "Polvo de visión" },
		[11138] = { en = "Small Glowing Shard", es = "Fragmento resplandeciente pequeño" },
		[11139] = { en = "Large Glowing Shard", es = "Fragmento resplandeciente grande" },
		[11174] = { en = "Lesser Nether Essence", es = "Esencia abisal inferior" },
		[11175] = { en = "Greater Nether Essence", es = "Esencia abisal superior" },
		[11176] = { en = "Dream Dust", es = "Polvo onírico" },
		[11177] = { en = "Small Radiant Shard", es = "Fragmento radiante pequeño" },
		[11178] = { en = "Large Radiant Shard", es = "Fragmento radiante grande" },
		[14343] = { en = "Small Brilliant Shard", es = "Fragmento luminoso pequeño" },
		[14344] = { en = "Large Brilliant Shard", es = "Fragmento luminoso grande" },
		[16202] = { en = "Lesser Eternal Essence", es = "Esencia eterna inferior" },
		[16203] = { en = "Greater Eternal Essence", es = "Esencia eterna superior" },
		[16204] = { en = "Illusion Dust", es = "Polvo de ilusión" },
		[20725] = { en = "Nexus Crystal", es = "Cristal Nexus" },
	},

	-- Items that never disenchant (never eligible): the Classic no-disenchant items and the Forever wands
	-- (docs/research/item-data/addons-disenchant.md section 1).
	excluded = {
		[11287] = true, [11288] = true, [11289] = true, [11290] = true,
		[247789] = true, [249144] = true, [249234] = true, [249232] = true, [249237] = true, [249385] = true,
	},

	-- The DB2 bands per quality (the same for classID 2 weapon and 4 armor): uncommon and rare 11 bands, epic 5.
	bands = {
		[2] = { "5-15", "16-20", "21-25", "26-30", "31-35", "36-40", "41-45", "46-50", "51-55", "56-60", "61-99" },
		[3] = { "5-15", "16-20", "21-25", "26-30", "31-35", "36-40", "41-45", "46-50", "51-55", "56-60", "61-99" },
		[4] = { "40-45", "46-50", "51-55", "56-60", "61-99" },
	},

	-- The Enchanting skill needed to disenchant an item, by item level, per quality (classID 2 and 4 alike). Public
	-- Classic rule, not the DB2 ItemDisenchantLoot (its SkillRequired is 0 on this build). Source: warcraft.wiki.gg
	-- "Disenchanting", the "Required Enchanting skill" tables (https://warcraft.wiki.gg/wiki/Disenchanting). The page says
	-- it predates Battle for Azeroth; the Classic values match the cross-check of PrettyTooltip (MIT, not copied).
	-- Epic items below item level 61 follow the uncommon/rare ladder by item level: the wiki's "Disenchanting" page says
	-- "Epic items lower than iLevel 61 fall within the ranges for Uncommon/Rare items" (owner decision, public sources only).
	-- Row format: { minLevel, maxLevel, skill }. An item level with no row (rare 1-9, the gaps after 97 and 95, uncommon
	-- above 99) has no skill row.
	skillRules = {
		[2] = { { 1, 20, 1 }, { 21, 25, 25 }, { 26, 30, 50 }, { 31, 35, 75 }, { 36, 40, 100 }, { 41, 45, 125 },
			{ 46, 50, 150 }, { 51, 55, 175 }, { 56, 60, 200 }, { 61, 99, 225 } },
		[3] = { { 10, 25, 25 }, { 26, 30, 50 }, { 31, 35, 75 }, { 36, 40, 100 }, { 41, 45, 125 }, { 46, 50, 150 },
			{ 51, 55, 175 }, { 56, 60, 200 }, { 61, 97, 225 } },
		[4] = { { 1, 20, 1 }, { 21, 25, 25 }, { 26, 30, 50 }, { 31, 35, 75 }, { 36, 40, 100 }, { 41, 45, 125 },
			{ 46, 50, 150 }, { 51, 55, 175 }, { 56, 60, 200 }, { 61, 95, 225 } },
	},

	-- One entry per DB2 band (54 = classes 2 and 4 x the bands above). An entry without `rows` has no reference row
	-- and names the reason in `unverified`.
	rows = {
		-- Weapons (classID 2), uncommon
		{ classID = 2, quality = 2, band = "5-15", source = WIKI .. ", Uncommon: Weapons, iLvl 6-15 row (used for 5-15)",
			rows = { { 10938, 80, 1, 2 }, { 10940, 20, 1, 2 } } },
		{ classID = 2, quality = 2, band = "16-20", source = WIKI .. ", Uncommon: Weapons, iLvl 16-20",
			rows = { { 10939, 75, 1, 2 }, { 10940, 20, 2, 3 }, { 10978, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "21-25", source = WIKI .. ", Uncommon: Weapons, iLvl 21-25",
			rows = { { 10940, 15, 4, 6 }, { 10998, 75, 1, 2 }, { 10978, 10, 1, 1 } } },
		{ classID = 2, quality = 2, band = "26-30", source = WIKI .. ", Uncommon: Weapons, iLvl 26-30",
			rows = { { 11083, 20, 1, 2 }, { 11082, 75, 1, 2 }, { 11084, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "31-35", source = WIKI .. ", Uncommon: Weapons, iLvl 31-35",
			rows = { { 11083, 20, 2, 5 }, { 11134, 75, 1, 2 }, { 11138, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "36-40", source = WIKI .. ", Uncommon: Weapons, iLvl 36-40",
			rows = { { 11137, 20, 1, 2 }, { 11135, 75, 1, 2 }, { 11139, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "41-45", source = WIKI .. ", Uncommon: Weapons, iLvl 41-45",
			rows = { { 11137, 20, 2, 5 }, { 11174, 75, 1, 2 }, { 11177, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "46-50", source = WIKI .. ", Uncommon: Weapons, iLvl 46-50",
			rows = { { 11176, 20, 1, 2 }, { 11175, 75, 1, 2 }, { 11178, 5, 1, 1 } } },
		{ classID = 2, quality = 2, band = "51-55", source = WIKI .. ", Uncommon: Weapons, iLvl 51-55",
			rows = { { 11176, 22, 2, 5 }, { 16202, 75, 1, 2 }, { 14343, 3, 1, 1 } } },
		{ classID = 2, quality = 2, band = "56-60", source = WIKI .. ", Uncommon: Weapons, iLvl 56-60",
			rows = { { 16204, 22, 1, 2 }, { 16203, 75, 1, 2 }, { 14344, 3, 1, 1 } } },
		{ classID = 2, quality = 2, band = "61-99", source = WIKI .. ", Uncommon: Weapons, iLvl 61-65 row (used for 61-99)",
			rows = { { 16204, 22, 2, 5 }, { 16203, 75, 2, 3 }, { 14344, 3, 1, 1 } } },

		-- Weapons (classID 2), rare
		{ classID = 2, quality = 3, band = "5-15", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "16-20", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "21-25", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "26-30", source = WIKI .. ", Rare, iLvl 26-30 row",
			rows = { { 11084, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "31-35", source = WIKI .. ", Rare, iLvl 31-35 row",
			rows = { { 11138, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "36-40", source = WIKI .. ", Rare, iLvl 36-40 row",
			rows = { { 11139, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "41-45", source = WIKI .. ", Rare, iLvl 41-45 row",
			rows = { { 11177, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "46-50", source = WIKI .. ", Rare, iLvl 46-50 row",
			rows = { { 11178, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "51-55", source = WIKI .. ", Rare, iLvl 51-55 row",
			rows = { { 14343, 100, 1, 1 } } },
		{ classID = 2, quality = 3, band = "56-60", source = WIKI .. ", Rare, iLvl 56-65 row",
			rows = { { 14344, 99.5, 1, 1 }, { 20725, 0.5, 1, 1 } } },
		{ classID = 2, quality = 3, band = "61-99", source = WIKI .. ", Rare, iLvl 56-65 row (used for 61-99: Small Prismatic Shard is not on this build)",
			rows = { { 14344, 99.5, 1, 1 }, { 20725, 0.5, 1, 1 } } },

		-- Weapons (classID 2), epic
		{ classID = 2, quality = 4, band = "40-45", source = WIKI .. ", Epic, iLvl 40-45 row",
			rows = { { 11177, 100, 2, 4 } } },
		{ classID = 2, quality = 4, band = "46-50", source = WIKI .. ", Epic, iLvl 46-50 row",
			rows = { { 11178, 100, 2, 4 } } },
		{ classID = 2, quality = 4, band = "51-55", source = WIKI .. ", Epic, iLvl 51-55 row",
			rows = { { 14343, 100, 2, 4 } } },
		{ classID = 2, quality = 4, band = "56-60", source = WIKI .. ", Epic, iLvl 56-60 row",
			rows = { { 20725, 100, 1, 1 } } },
		{ classID = 2, quality = 4, band = "61-99", source = WIKI .. ", Epic, iLvl 61-88 row (used for 61-99)",
			rows = { { 20725, 100, 1, 2 } } },

		-- Armor (classID 4), uncommon
		{ classID = 4, quality = 2, band = "5-15", source = WIKI .. ", Uncommon: Armor, iLvl 5-15",
			rows = { { 10940, 80, 1, 2 }, { 10938, 20, 1, 2 } } },
		{ classID = 4, quality = 2, band = "16-20", source = WIKI .. ", Uncommon: Armor, iLvl 16-20",
			rows = { { 10940, 75, 2, 3 }, { 10939, 20, 1, 2 }, { 10978, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "21-25", source = WIKI .. ", Uncommon: Armor, iLvl 21-25",
			rows = { { 10940, 75, 4, 6 }, { 10998, 15, 1, 2 }, { 10978, 10, 1, 1 } } },
		{ classID = 4, quality = 2, band = "26-30", source = WIKI .. ", Uncommon: Armor, iLvl 26-30",
			rows = { { 11083, 75, 1, 2 }, { 11082, 20, 1, 2 }, { 11084, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "31-35", source = WIKI .. ", Uncommon: Armor, iLvl 31-35",
			rows = { { 11083, 75, 2, 5 }, { 11134, 20, 1, 2 }, { 11138, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "36-40", source = WIKI .. ", Uncommon: Armor, iLvl 36-40",
			rows = { { 11137, 75, 1, 2 }, { 11135, 20, 1, 2 }, { 11139, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "41-45", source = WIKI .. ", Uncommon: Armor, iLvl 41-45",
			rows = { { 11137, 75, 2, 5 }, { 11174, 20, 1, 2 }, { 11177, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "46-50", source = WIKI .. ", Uncommon: Armor, iLvl 46-50",
			rows = { { 11176, 75, 1, 2 }, { 11175, 20, 1, 2 }, { 11178, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "51-55", source = WIKI .. ", Uncommon: Armor, iLvl 51-55",
			rows = { { 11176, 75, 2, 5 }, { 16202, 20, 1, 2 }, { 14343, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "56-60", source = WIKI .. ", Uncommon: Armor, iLvl 56-60",
			rows = { { 16204, 75, 1, 2 }, { 16203, 20, 1, 2 }, { 14344, 5, 1, 1 } } },
		{ classID = 4, quality = 2, band = "61-99", source = WIKI .. ", Uncommon: Armor, iLvl 61-65 row (used for 61-99)",
			rows = { { 16204, 75, 2, 5 }, { 16203, 20, 2, 3 }, { 14344, 5, 1, 1 } } },

		-- Armor (classID 4), rare
		{ classID = 4, quality = 3, band = "5-15", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "16-20", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "21-25", source = WIKI .. ", Rare, iLvl 1-25 row",
			rows = { { 10978, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "26-30", source = WIKI .. ", Rare, iLvl 26-30 row",
			rows = { { 11084, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "31-35", source = WIKI .. ", Rare, iLvl 31-35 row",
			rows = { { 11138, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "36-40", source = WIKI .. ", Rare, iLvl 36-40 row",
			rows = { { 11139, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "41-45", source = WIKI .. ", Rare, iLvl 41-45 row",
			rows = { { 11177, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "46-50", source = WIKI .. ", Rare, iLvl 46-50 row",
			rows = { { 11178, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "51-55", source = WIKI .. ", Rare, iLvl 51-55 row",
			rows = { { 14343, 100, 1, 1 } } },
		{ classID = 4, quality = 3, band = "56-60", source = WIKI .. ", Rare, iLvl 56-65 row",
			rows = { { 14344, 99.5, 1, 1 }, { 20725, 0.5, 1, 1 } } },
		{ classID = 4, quality = 3, band = "61-99", source = WIKI .. ", Rare, iLvl 56-65 row (used for 61-99: Small Prismatic Shard is not on this build)",
			rows = { { 14344, 99.5, 1, 1 }, { 20725, 0.5, 1, 1 } } },

		-- Armor (classID 4), epic
		{ classID = 4, quality = 4, band = "40-45", source = WIKI .. ", Epic, iLvl 40-45 row",
			rows = { { 11177, 100, 2, 4 } } },
		{ classID = 4, quality = 4, band = "46-50", source = WIKI .. ", Epic, iLvl 46-50 row",
			rows = { { 11178, 100, 2, 4 } } },
		{ classID = 4, quality = 4, band = "51-55", source = WIKI .. ", Epic, iLvl 51-55 row",
			rows = { { 14343, 100, 2, 4 } } },
		{ classID = 4, quality = 4, band = "56-60", source = WIKI .. ", Epic, iLvl 56-60 row",
			rows = { { 20725, 100, 1, 1 } } },
		{ classID = 4, quality = 4, band = "61-99", source = WIKI .. ", Epic, iLvl 61-88 row (used for 61-99)",
			rows = { { 20725, 100, 1, 2 } } },
	},
}
