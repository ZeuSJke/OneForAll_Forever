local _, FLT = ...

-- Blackmaw Hold: location and story (Blizzard at BlizzCon via foreverchanges.pro); October 2026.
-- Bosses from the Forever client (DungeonEncounter, wago.tools 1.60.1.70862), NPC IDs and item IDs from Wowhead Forever,
-- loot from wowtbc.gg (08.11.2026, still being discovered); tools/dungeon-check.
-- 13.11.2026 (6.2.7-beta6): boss names, NPC IDs, portraits (displayID), creature types and loot from the Wowhead Forever NPC pages
-- (tools/dungeon-check/apply_wowhead.py); boss levels are known nowhere yet - learned in game when a boss is targeted.
FLT.DUNGEON_REGISTRY["Blackmaw Hold"] = {
    level = "55-60",
    location = "Behind the Furbolg gate, Azshara",
    description = "New Forever dungeon: a great furbolg city behind the gates of northern Azshara, whose people fight the corruption spreading through it. Its tunnels lead toward the Barrow Deeps raid. Its loot is still being discovered.",
    icon = "Interface\\Icons\\INV_Misc_Pelt_Bear_03",
    quests = {
        {
            level = 55,
            id = 92343,
            liveXPFallback = 11300,
            name = "Get to the Roots of It",
            requires = 45,
            faction = "Horde",
            pickup = "Nara Wildmane, Thunder Bluff (75.7, 31.6)",
            objective = "Gather 10 Nordrassil Root Caps inside Blackmaw Hold for Nara Wildmane in Thunder Bluff.",
            turnin = "Nara Wildmane, Thunder Bluff",
            rewardItems = {
            },
            rewardSummary = "11,300 XP · +150 Thunder Bluff",
        },
        {
            level = 55,
            id = 92344,
            liveXPFallback = 11300,
            name = "Get to the Roots of It",
            requires = 45,
            faction = "Alliance",
            pickup = "Mathrengyl Bearwalker, Darnassus (35.4, 8.4)",
            objective = "Gather 10 Nordrassil Root Caps inside Blackmaw Hold for Mathrengyl Bearwalker in Darnassus.",
            turnin = "Mathrengyl Bearwalker, Darnassus",
            rewardItems = {
            },
            rewardSummary = "11,300 XP · +150 Darnassus",
        },
        {
            level = 59,
            id = 97173,
            liveXPFallback = 12800,
            name = "Blackmaw Magic",
            requires = 52,
            faction = "Alliance",
            objective = "Recover a Blackmaw Ritual Totem from Blackmaw Hold.",
            rewardItems = {
            },
            rewardSummary = "12,800 XP · 90s · +150 Darnassus · +300 Kirin Tor",
        },
        {
            level = 59,
            id = 97198,
            liveXPFallback = 16100,
            name = "Blackmaw Magic",
            requires = 52,
            faction = "Horde",
            objective = "Recover a Blackmaw Ritual Totem from Blackmaw Hold.",
            rewardItems = {
            },
            rewardSummary = "16,100 XP · 90s · +300 Earthen Ring · +150 Thunder Bluff",
        },
        {
            level = 58,
            id = 92069,
            requires = 45, -- 6.6.0-beta2: Dungeon Journal 2.1.3 (QuestieDB has none)
            liveXPFallback = 12400,
            name = "Claws That Rend, Tusks that Gore",
            faction = "Both",
            pickup = "Ogtinc, Azshara (42.4, 42.6)",
            objective = "Bring the Claws of the Great Bear and the Tusks of the Unbroken to Ogtinc, in Azshara.",
            turnin = "Ogtinc, Azshara",
            rewardChoice = true,
            rewardItems = {
                {260213, "Great Bear Claw", 2},
                {260214, "Staff of Wild Beasts", 2},
                {260215, "Wild Malleus", 2},
            },
            note = "Still being discovered: who gives this quest and its rewards are not known yet.",
            rewardSummary = "12,400 XP · +150 Timbermaw Hold",
        },
        {
            level = 55,
            id = 92070,
            requires = 47, -- 6.6.0-beta2: Dungeon Journal 2.1.3 (QuestieDB has none)
            liveXPFallback = 11300,
            name = "A Lost Memento",
            faction = "Both",
            pickup = "Feathered Charm Necklace, dropped by Legashi Satyr",
            objective = "Find the owner of the Feathered Charm Necklace.",
            turnin = "Unele, Azshara (43.0, 18.2)",
            rewardChoice = true,
            rewardItems = {
                {279893, "Nama's Cherished Necklace", 2},
            },
            rewardSummary = "11,300 XP",
        },
        {
            level = 55,
            id = 92066,
            liveXPFallback = 11300,
            name = "The Twin Bears",
            requires = 47,
            faction = "Both",
            pickup = "Lorekeeper Nok, Azshara (41.4, 20.0)",
            objective = "Find the Totem of Ursoc and the Totem of Ursol inside Blackmaw Hold. Then, return them to Lorekeeper Nok at Ursolan.",
            turnin = "Lorekeeper Nok, Azshara (41.4, 20.0)",
            rewardChoice = true,
            rewardItems = {
                {279891, "Guidance of Ursoc", 2},
                {279892, "Wisdom of Ursol", 2},
            },
            rewardSummary = "11,300 XP · +150 Timbermaw Hold",
        },
        {
            level = 60,
            id = 97327,
            liveXPFallback = 13200,
            name = "Blackmaw Pouches",
            requires = 55,
            faction = "Both",
            pickup = "Ekkal, Azshara (42.0, 38.9)",
            objective = "Enter Blackmaw Hold and recover 5 Blackmaw Pouches for Ekkal at the Ruins of Eldarath in Azshara.",
            turnin = "Ekkal, Azshara",
            rewardItems = {
            },
            rewardSummary = "13,200 XP · 90s · +150 Timbermaw Hold",
        },
        {
            level = 58,
            id = 99187,
            liveXPFallback = 13550,
            name = "The Reliquary of Tyr",
            requires = 50,
            faction = "Horde",
            class = "PALADIN",
            objective = "Travel to Blackmaw Hold in Kalimdor, and recover the Reliquary of Tyr.",
            rewardItems = {{286408, "Sword of Mourning", 3}},
            rewardSummary = "13,550 XP",
        },
        {
            level = 60,
            id = 92065,
            liveXPFallback = 13200,
            name = "Blackmaw Reclamation",
            requires = 47,
            faction = "Both",
            pickup = "Gatekeeper Rageroar, Azshara (42.3, 20.1)",
            objective = "Bring Varrox Bleakhoof's Head to Gatekeeper Rageroar at Ursolan.",
            turnin = "Gatekeeper Rageroar, Azshara",
            rewardChoice = true,
            rewardItems = { -- the other three rings: wowtbc.gg (user 27.11.2026)
                {260216, "Ouroboros Ring", 3},
                {260217, "Eagle's Head Signet", 3},
                {260218, "Malefactor's End", 3},
                {260219, "Engraved Band", 3},
            },
            rewardSummary = "13,200 XP · +150 Timbermaw Hold",
        },
        {
            level = 60,
            id = 96246,
            name = "Blackmaw Pouches",
            requires = 55,
            faction = "Both",
            pickup = "Ekkal, Azshara (42.0, 38.9)",
            turnin = "Ekkal, Azshara",
            rewardItems = {
            },
            rewardSummary = "+100 Timbermaw Hold",
        },
    },
    bosses = {
        {
            name = "Withermaw",
            npcID = 247195,
            displayID = 140708,
            loot = {
                {280062, "Cloak of the Fleshborer", "Back", 3},
                {280063, "Bloodfur Bulwark", "Off Hand, Shield", 3},
                {280064, "Withering Grips", "Hands, Leather", 3},
            },
        },
        {
            name = "Impaan the Imprisoner",
            npcID = 247206,
            displayID = 130432,
            loot = {
                {280056, "Flameslash Crescent", "Two-Hand, Axe", 3},
                {280057, "Robes of Dark Summons", "Chest, Cloth", 3},
                {280058, "Impish Chain Hood", "Head, Mail", 3},
            },
        },
        {
            name = "Elder Shaman Bloodmane",
            npcID = 247209,
            displayID = 130440,
            loot = {
                {280068, "Bloody Claws of Attack", "One-Hand, Fist Weapon", 3},
                {280070, "Veilpiercer Girdle", "Waist, Leather", 3},
                {280069, "Shamanic Wristguards", "Wrist, Mail", 3},
            },
        },
        {
            name = "Bonesnout the Unbroken",
            npcID = 247198,
            displayID = 130427,
            loot = {
                {280059, "Tuskblade Halberd", "Two-Hand, Polearm", 3},
                {280060, "Lucky Shovelnose Tuft", "Trinket", 3},
                {280061, "Spike Crested Bracers", "Wrist, Plate", 3},
            },
        },
        {
            name = "Varrox Bleakhoof",
            npcID = 247234,
            displayID = 130447,
            loot = {
                {280074, "Scalding Flamehoof", "Trinket", 3},
                {280075, "Bleak Eye Shoulderplates", "Shoulder, Plate", 3},
                {280076, "Horns of Varrox", "Head, Leather", 3},
            },
        },
        {
            name = "Blackmaw Behemoth",
            npcID = 247207,
            displayID = 130436,
            loot = {
                {280065, "Behemoth Bones", "Trinket", 3},
                {280066, "Trousers of the Ebon Giant", "Legs, Cloth", 3},
                {280067, "Blackmaw Chain Belt", "Waist, Mail", 3},
            },
        },
        {
            name = "Unbound Spirit",
            npcID = 247231,
            displayID = 131644,
            loot = {
                {280071, "Flamebreak Talisman", "Trinket", 3},
                {280072, "Cowl of Dark Ambition", "Head, Cloth", 3},
                {280073, "Burnished Pridescales", "Chest, Plate", 3},
            },
        },
        {
            name = "Moontouched Wanderer",
            npcID = 269104,
            displayID = 12235,
            rare = true,
            loot = {
                {280079, "Lunarlight Robe", "Chest, Leather", 3},
                {280080, "Claymore of Two Moons", "Two-Hand, Sword", 3},
            },
        },
        {
            -- rare elite (Wowhead Forever NPC 269111, 13.11.2026)
            name = "Gortek the Apprentice",
            npcID = 269111,
            displayID = 145808,
            rare = true,
            loot = {
                {280078, "Apprentice's Protective Treads", "Feet, Leather", 3}, -- Dungeon Journal (user 25.11.2026)
                {280077, "Fist of Revelation", "One-Hand, Fist Weapon", 3},
            },
        },
        {
            -- rare elite (Wowhead Forever NPC 250034, 13.11.2026)
            name = "Tunnelweb Matriarch",
            npcID = 250034,
            displayID = 2424,
            rare = true,
            loot = {
                {280085, "Tunnelweb Pincer", "One-Hand, Dagger", 3},
                {280086, "Octofinger Gauntlets", "Hands, Plate", 3},
            },
        },
        {
            name = "Sabella No-Eyes",
            npcID = 269151,
            rare = true, -- a rare spawn (6.6.0-beta2, Dungeon Journal 2.1.3; was "optional")
            loot = {
                {280083, "Truesight Rifle", "Ranged, Gun", 3}, -- Dungeon Journal (user 25.11.2026)
                {280084, "Furbolg Rib Protector", "Chest, Mail", 3}, -- Dungeon Journal (user 25.11.2026)
            },
        },
        {
            name = "Mopes",
            npcID = 247412,
            rare = true, -- a rare spawn (6.6.0-beta3, Dungeon Journal 2.1.8)
            loot = {
                {280082, "Staff of Sorrow", "Two-Hand, Staff", 3}, -- Dungeon Journal (user 30.11.2026)
                {280081, "Sad-Sack Sandals", "Feet, Cloth", 3}, -- Dungeon Journal (user 30.11.2026)
            },
        },
    },
    -- trash: blue bind-on-equip drops of the dungeon's enemies - Wowhead Forever, one item ID block per new dungeon
    -- (several confirmed by "Dropped by" a mob of this dungeon), 13.11.2026
    trashLoot = {
        {287028, "Tormented Cuffs", "Wrist, Cloth", 3},
        {287029, "Nature Guardian's Legguards", "Legs, Leather", 3},
        {287030, "Blackmaw Bindings", "Wrist, Mail", 3},
        {287031, "Spearfisher's Waders", "Legs, Mail", 3},
        {287032, "Den Champion's Binding", "Waist, Plate", 3}, -- Dropped by: Legashi Slayer
        {287033, "Furbolg Berserker's Boots", "Feet, Plate", 3}, -- Dropped by: Blackmaw Devotee
        {287034, "Grove Subjugator's Blade", "One-Hand, Dagger", 3}, -- Dropped by: Swarming Imp
        {287035, "Demon Worshipper's Necklace", "Neck", 3},
        {287036, "Satyr's Touch", "Ranged, Wand", 3},
    },
}
