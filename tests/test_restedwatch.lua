-- Rested Watch in a fake game: logging in, the logout warning (inn, city, sleeping bag), and the /rested list.

local BAG_SPELL = 429959

-- A level 30 character with some rested XP, in a fake game with Rested Watch loaded and logged in.
-- `state` can be changed by a test: resting (the game's own flag) and bagBuff (seconds left on the bag's buff).
local function World(state)
	state = state or {}
	local game, h = FakeWoW.New()
	local timers = {}
	game.C_Timer = {
		After = function(_, fn) table.insert(timers, fn) end,
		NewTicker = function() return { Cancel = function() end } end,
	}
	game.UnitName = function() return "Shaan" end
	game.GetUnitName = function() return state.full or "Shaan" end
	game.GetRealmName = function() return state.realm or "Forever" end
	if state.secretRealm then
		local secret = {}
		game.GetRealmName = function() return secret end
		game.issecretvalue = function(v) return v == secret end
	end
	if state.saved then game.RestedWatchDB = state.saved end
	game.UnitClass = function() return "Priest", "PRIEST" end
	game.UnitFactionGroup = function() return "Horde" end
	game.UnitLevel = function() return state.level or 30 end
	game.UnitXP = function() return 2000 end
	game.UnitXPMax = function() return 10000 end
	game.GetXPExhaustion = function() return state.rested or 1000 end
	game.IsResting = function() return state.resting or false end
	game.GetMaxPlayerLevel = function() return 60 end
	game.IsInInstance = function() return false, "none" end
	game.UnitAffectingCombat = function() return false end
	game.C_UnitAuras = { GetPlayerAuraBySpellID = function(id)
		-- The buff lasts 2 hours from its last stack; bagApplied = seconds since that stack (default: just now).
		if id == BAG_SPELL and state.bagBuff then
			return { expirationTime = 1000 + state.bagBuff, duration = state.bagBuff + (state.bagApplied or 0) }
		end
	end }
	game.RaidWarningFrame = game.CreateFrame("Frame", "RaidWarningFrame")
	game.RaidNotice_AddMessage = function(_, msg) state.raidWarning = msg end
	game.ChatTypeInfo = { RAID_WARNING = { r = 1, g = 0.5, b = 0 } }
	game.RAID_CLASS_COLORS = { PRIEST = { r = 1, g = 1, b = 1, colorStr = "ffffffff" } }

	h.Load("RestedWatch.lua", "RestedWatch")
	h.Fire("ADDON_LOADED", "RestedWatch")
	h.Fire("PLAYER_ENTERING_WORLD", true, false)
	for _, fn in ipairs(timers) do fn() end   -- the delayed login work
	return game, h, state
end

local function Warned(h, state)
	for _, line in ipairs(h.Printed()) do
		if line:find("quarter of the speed", 1, true) then return true end
	end
	return state.raidWarning ~= nil
end

local cases = {}

function cases.logging_in_records_the_character()
	local game, h = World()
	local chars = h.Env().RestedWatchDB.chars
	local key = "Shaan-Forever"
	T.ok(chars[key], "character recorded")
	T.eq(chars[key].level, 30, "level")
	T.clean(h)
end

function cases.logout_outside_warns()
	local _, h, state = World({ resting = false })
	h.Fire("PLAYER_CAMPING")
	T.ok(Warned(h, state), "warning outside an inn")
	T.clean(h)
end

function cases.logout_in_an_inn_does_not_warn()
	local _, h, state = World({ resting = true })
	h.Fire("PLAYER_CAMPING")
	T.ok(not Warned(h, state), "no warning in an inn")
	T.clean(h)
end

function cases.logout_with_sleeping_bag_does_not_warn()
	-- The bag counts as an inn even if the game doesn't report the character as resting.
	local _, h, state = World({ resting = false, bagBuff = 1800 })
	h.Fire("PLAYER_CAMPING")
	T.ok(not Warned(h, state), "no warning with the sleeping bag")
	T.clean(h)
end

function cases.logout_with_sleeping_bag_is_recorded_as_resting()
	local _, h = World({ resting = false, bagBuff = 1800 })
	h.Fire("PLAYER_LOGOUT")
	T.eq(h.Env().RestedWatchDB.chars["Shaan-Forever"].resting, true, "recorded as resting")
end

function cases.logout_after_leaving_the_sleeping_bag_warns()
	-- Well-Rested stays up for two hours after you walk away from the bag: that's not resting.
	local _, h, state = World({ resting = false, bagBuff = 7100, bagApplied = 600 })
	h.Fire("PLAYER_CAMPING")
	T.ok(Warned(h, state), "warning with only the leftover buff")
	h.Fire("PLAYER_LOGOUT")
	T.eq(h.Env().RestedWatchDB.chars["Shaan-Forever"].resting, false, "recorded as not resting")
	T.clean(h)
end

function cases.no_warning_at_max_level()
	local _, h, state = World({ resting = false, level = 60 })
	h.Fire("PLAYER_CAMPING")
	T.ok(not Warned(h, state), "no warning at 60")
	T.clean(h)
end

function cases.slash_command_lists_characters()
	local _, h = World()
	h.ClearPrinted()
	h.Slash("RESTEDWATCH", "")
	T.ok(#h.Printed() > 0, "something printed")
	T.clean(h)
end

function cases.character_saved_over_the_cap_is_full_from_when_it_was_seen()
	-- 1.6 levels of rested XP against a cap worked out as 1.5 (its Well Rested rank isn't read yet), seen 10 minutes ago.
	local _, h = World()
	local now = h.Env().time()
	h.Env().RestedWatchDB.chars["Alt-Forever"] = { name = "Alt", level = 20, xpMax = 10000, rested = 16000, resting = true, t = now - 600 }
	h.ClearPrinted()
	h.Slash("RESTEDWATCH", "")
	local text = table.concat(h.Printed(), "\n")
	T.has(text, "for 10m", "full for the 10 minutes since it was seen")
	T.lacks(text, "16h", "not full since 16 hours before that")
	T.lacks(text, "wasted full", "and no wasted time made up")
	T.clean(h)
end

function cases.a_blank_realm_name_uses_the_last_realm_seen()
	local _, h = World({ realm = "", saved = { realm = "Forever" } })
	local d = h.Env().RestedWatchDB
	T.ok(d.chars["Shaan-Forever"], "recorded under the known realm")
	T.ok(not d.chars["Shaan-"], "nothing saved under a blank realm")
	T.eq(d.session.key, "Shaan-Forever", "session")
	T.clean(h)
end

function cases.an_entry_saved_under_a_blank_realm_is_folded_in()
	local saved = { chars = {
		["Shaan-"] = { name = "Shaan", level = 30, xpMax = 10000, rested = 5000, t = 2000 },
		["Shaan-Forever"] = { name = "Shaan", level = 30, xpMax = 10000, rested = 100, t = 1 },
	}, session = { key = "Shaan-", used = 0, bonuses = {} } }
	local _, h = World({ saved = saved })
	local d = h.Env().RestedWatchDB
	T.ok(not d.chars["Shaan-"], "blank-realm entry removed")
	T.ok(d.chars["Shaan-Forever"], "proper entry kept")
	T.clean(h)
end

function cases.a_secret_realm_name_uses_the_last_realm_seen()
	local _, h = World({ secretRealm = true, saved = { realm = "Forever" } })
	T.ok(h.Env().RestedWatchDB.chars["Shaan-Forever"], "recorded under the known realm")
	T.clean(h)
end

function cases.with_no_realm_seen_the_saved_realm_is_used()
	local saved = { chars = {
		["Shaan-"] = { name = "Shaan", level = 30, xpMax = 10000, rested = 5000, t = 2000 },
		["Shaan-Forever"] = { name = "Shaan", level = 30, xpMax = 10000, rested = 100, t = 1 },
		["Mara-Forever"] = { name = "Mara", level = 10, xpMax = 1000, rested = 0, t = 1 },
	}, session = { key = "Shaan-", used = 0, bonuses = {} } }
	local _, h = World({ realm = "", saved = saved })
	local d = h.Env().RestedWatchDB
	T.ok(not d.chars["Shaan-"], "blank-realm entry folded in")
	T.ok(d.chars["Shaan-Forever"], "kept under the saved realm")
	T.eq(d.realm, "Forever", "realm remembered")
	T.eq(d.session.key, "Shaan-Forever", "session")
	T.clean(h)
end

function cases.a_new_character_uses_the_realm_the_others_share()
	local saved = { chars = { ["Mara-Forever"] = { name = "Mara", level = 10, xpMax = 1000, rested = 0, t = 1 } } }
	local _, h = World({ realm = "", saved = saved })
	T.ok(h.Env().RestedWatchDB.chars["Shaan-Forever"], "new character under the shared realm")
	T.clean(h)
end

function cases.a_login_reading_over_the_cap_teaches_nothing()
	-- WoW Forever reports rested XP without the cap for a moment at login: 8.5 days in an inn on top of 1.66
	-- levels reads as 2.93 levels, though the cap with Well Rested 5/5 is 1.8. An earlier version took that as a
	-- higher cap (and kept a cap it had learned before): both are gone.
	local now = 1794600000   -- the fake game's clock
	local saved = { calib = { capMul = 1.0265, rate = 1 }, chars = {
		["Shaan-Forever"] = { name = "Shaan", level = 30, xpMax = 10000, xp = 2000, rested = 16600, ranks = 5,
			resting = true, online = false, t = now - math.floor(8.5 * 86400) },
	} }
	local _, h = World({ saved = saved, rested = 29300 })
	local d = h.Env().RestedWatchDB
	T.eq(d.calib.capMul, nil, "no learned cap")
	T.eq(d.calib.rate, 1, "and the rate isn't touched by a full character either")
	T.clean(h)
end

function cases.an_unfilled_character_still_tunes_the_rate()
	local now = 1794600000   -- the fake game's clock
	-- 1 day in an inn with Well Rested 5/5: 0.18 levels expected; the game says 0.20.
	local saved = { calib = { rate = 1 }, chars = {
		["Shaan-Forever"] = { name = "Shaan", level = 30, xpMax = 10000, xp = 2000, rested = 1000, ranks = 5,
			resting = true, online = false, t = now - 86400 },
	} }
	local _, h = World({ saved = saved, rested = 3000 })
	local rate = h.Env().RestedWatchDB.calib.rate
	T.ok(rate > 1.04 and rate < 1.06, "nudged up halfway: " .. tostring(rate))
	T.clean(h)
end

function cases.a_few_points_under_the_cap_is_full()
	-- Well Rested 5/5: 1.8 levels is 18,000 here, but the game stops a couple of points short (61,198 of 61,200 at 25).
	local saved = { chars = { ["Mara-Forever"] = { name = "Mara", full = "Mara", level = 30, xpMax = 10000, xp = 0,
		rested = 17998, ranks = 5, resting = true, online = false, t = 1794600000 } } }
	local _, h = World({ saved = saved })
	h.Slash("RESTEDWATCH", "")
	local out = table.concat(h.Printed(), "\n")
	T.has(out, "Mara", "listed")
	T.lacks(out, "full in", "as full, not as about to fill")
	T.clean(h)
end

-- WoW Forever characters can have a surname, and alts can share a first name: keys use the full name.
function cases.alts_sharing_a_first_name_are_kept_apart()
	local saved = { chars = {
		["Shaan Dusk-Forever"] = { name = "Shaan", full = "Shaan Dusk", level = 12, xpMax = 5000, rested = 700, t = 1 },
	} }
	local _, h = World({ full = "Shaan Glow", saved = saved })
	local d = h.Env().RestedWatchDB
	T.ok(d.chars["Shaan Glow-Forever"], "this one under its full name")
	T.eq(d.chars["Shaan Glow-Forever"].full, "Shaan Glow", "with it")
	T.eq(d.chars["Shaan Dusk-Forever"].level, 12, "the other one untouched")
	T.eq(d.chars["Shaan-Forever"], nil, "nothing under the first name alone")
	T.clean(h)
end

function cases.an_entry_saved_under_the_first_name_moves_to_the_full_name()
	-- Saved by 1.4.9 as "Shaan-Forever", with its hidden flag and session.
	local saved = { chars = {
		["Shaan-Forever"] = { name = "Shaan", full = "Shaan Glow", level = 30, xpMax = 10000, rested = 900, wasted = 3600, t = 1794600000 },
	}, hidden = { ["Shaan-Forever"] = true }, session = { key = "Shaan-Forever", used = 0, bonuses = {} } }
	local _, h = World({ full = "Shaan Glow", saved = saved })
	local d = h.Env().RestedWatchDB
	T.eq(d.chars["Shaan-Forever"], nil, "old key gone")
	T.eq(d.chars["Shaan Glow-Forever"].wasted, 3600, "its history came along")
	T.ok(d.hidden["Shaan Glow-Forever"] and not d.hidden["Shaan-Forever"], "still hidden")
	T.eq(d.session.key, "Shaan Glow-Forever", "session")
	T.clean(h)
end

function cases.an_old_entry_of_another_alt_with_the_same_first_name_goes_to_that_alt()
	-- 1.4.9 kept only one "Shaan": the one last played, Shaan Dusk. Shaan Glow logs in: the old entry is Dusk's.
	local saved = { chars = {
		["Shaan-Forever"] = { name = "Shaan", full = "Shaan Dusk", level = 12, xpMax = 5000, rested = 700, t = 1 },
	} }
	local _, h = World({ full = "Shaan Glow", saved = saved })
	local d = h.Env().RestedWatchDB
	T.eq(d.chars["Shaan-Forever"], nil, "nothing left under the first name")
	T.eq(d.chars["Shaan Dusk-Forever"].level, 12, "Shaan Dusk's, under its own full name")
	T.eq(d.chars["Shaan Glow-Forever"].level, 30, "Shaan Glow starts its own")
	T.clean(h)
end

-- A player who installed after the hotfix hid realm names has no realm saved at all: "Aember-" and, from 1.4.10,
-- "Aember Midthunder-" for the same character. Reported on 19 Dec 2026: every character listed twice.
function cases.with_no_realm_ever_seen_old_first_name_entries_merge()
	local saved = { chars = {
		["Aember-"] = { name = "Aember", full = "Aember Midthunder", level = 4, xpMax = 2000, rested = 100, t = 10, wasted = 5000 },
		["Aember Midthunder-"] = { name = "Aember", full = "Aember Midthunder", level = 6, xpMax = 3000, rested = 50, t = 20 },
		["Rockhound-"] = { name = "Rockhound", full = "Rockhound Ironwander", level = 2, xpMax = 900, rested = 0, t = 30 },
		["Rockhound Ironwander-"] = { name = "Rockhound", full = "Rockhound Ironwander", level = 1, xpMax = 400, rested = 0, t = 5 },
	}, hidden = { ["Aember-"] = true, ["Rockhound Ironwander-"] = true } }
	local _, h = World({ full = "Shaan Glow", realm = "", saved = saved })
	local d = h.Env().RestedWatchDB
	T.eq(d.chars["Aember-"], nil, "old entry folded in")
	T.eq(d.chars["Aember Midthunder-"].level, 6, "the newer reading kept")
	T.eq(d.chars["Aember Midthunder-"].wasted, 5000, "with the old entry's wasted history")
	T.eq(d.hidden["Aember Midthunder-"], nil, "hidden flag of the older entry not carried over")
	T.eq(d.chars["Rockhound Ironwander-"].level, 2, "an old entry newer than the full-name one wins")
	T.eq(d.hidden["Rockhound-"], nil, "no flag left on the old key")
	local n = 0
	for _ in pairs(d.chars) do n = n + 1 end
	T.eq(n, 3, "Aember, Rockhound and the character playing: none twice")
	T.clean(h)
end

function cases.with_no_realm_seen_a_first_name_entry_still_gives_the_realm()
	local saved = { chars = {
		["Shaan-Forever"] = { name = "Shaan", full = "Shaan Glow", level = 30, xpMax = 10000, rested = 900, t = 1 },
		["Mara Dröm-Other"] = { name = "Mara", full = "Mara Dröm", level = 10, xpMax = 1000, rested = 0, t = 1 },
	} }
	local _, h = World({ full = "Shaan Glow", realm = "", saved = saved })
	T.ok(h.Env().RestedWatchDB.chars["Shaan Glow-Forever"], "its own realm, not a guess")
	T.clean(h)
end

-- A deleted character stays saved (the game can't tell an addon it's gone) until it's forgotten.
function cases.forget_removes_a_deleted_character()
	local saved = { chars = {
		["Mara Kesh-Forever"] = { name = "Mara", full = "Mara Kesh", level = 1, xpMax = 400, rested = 0, t = 1 },
		["Mara Dröm-Forever"] = { name = "Mara", full = "Mara Dröm", level = 22, xpMax = 9000, rested = 0, t = 1 },
	}, hidden = { ["Mara Kesh-Forever"] = true } }
	local _, h = World({ saved = saved })
	local d = h.Env().RestedWatchDB
	h.Slash("RESTEDWATCH", "forget Mara")
	T.ok(d.chars["Mara Kesh-Forever"] and d.chars["Mara Dröm-Forever"], "two called Mara: neither is forgotten")
	T.has(table.concat(h.Printed(), "\n"), "give the full name", "asks for the full name")
	h.Slash("RESTEDWATCH", "forget mara kesh")
	T.eq(d.chars["Mara Kesh-Forever"], nil, "forgotten")
	T.eq(d.hidden["Mara Kesh-Forever"], nil, "with its hidden flag")
	T.ok(d.chars["Mara Dröm-Forever"], "the other Mara kept")
	h.Slash("RESTEDWATCH", "forget Shaan")
	T.ok(d.chars["Shaan-Forever"], "not the character being played")
	h.Slash("RESTEDWATCH", "forget Nobody")
	T.has(table.concat(h.Printed(), "\n"), "no saved character", "says so")
	T.clean(h)
end

return cases
