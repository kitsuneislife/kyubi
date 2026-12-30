-- Every game fact the fake world uses, with its source. Nothing here was measured in the
-- live game by the harness: a passing scenario shows our logic, not the game's.
-- Sources: [hooks] docs/knowledge/game/code-hooks.md, [raids] docs/knowledge/game/raids.md,
-- [foes] docs/knowledge/game/enemies-and-bosses.md, [src x] a file of src/games/calamity,
-- [chosen] picked by the harness only so that something exists; never quote it as a game value.
local Types = require("./types")
local Vector3, CFrame = Types.Vector3, Types.CFrame

local Facts = {}

-- [src state] the gameplay place the bundle knows
Facts.PlaceId = 92364864530407
Facts.GameId = 10771959469
Facts.PlaceVersion = 1328

Facts.Spawn = Vector3.new(0, 3, 0) -- [chosen] flat ground, top at Y = 0
Facts.EnemyHealth = 100 -- [chosen] no health number is documented
Facts.BossHealth = 500 -- [chosen]

-- Attribute names: [hooks]. Values: [chosen].
Facts.playerAttributes = {
	Level = 20,
	Exp = 0,
	ExpNext = 1000,
	Grade = "Grade 4",
	InvestmentPoints = 0,
	StatCap = 100,
	CursedEnergy = 100,
	MaxCursedEnergy = 100,
	Hunger = 100,
	Yen = 0,
	PhoneState = "off",
}

-- [hooks] Workspace.World.<folder>
Facts.worldFolders = { "Entities", "Missions", "Veils", "Domains", "Interactables", "Debris" }

-- [hooks] ReplicatedStorage.Titan.Remotes
Facts.remoteEvents = {
	"Phone", "MissionEvent", "MissionAction", "PickupEvent", "Raids", "BossRoom", "Challenge", "CursedSpirits",
	"ClashChant", "VeilChant", "Completion", "CurseExorcised", "CombatFeedback", "Bandaging", "Shrine",
	"ClanWork", "Standing", "Journal", "Store", "Tengen", "DeathCard",
}
Facts.remoteFunctions = {
	"InvestStat", "TreeBuy", "StoryAct", "Job", "KaisenTalk", "UseItem", "FoodShop", "BountyTake", "Crafting", "WeaponShop",
}

-- [raids] ids, arena layout and RaidLive attributes; ring positions are the stream anchors of [src farm/raids]
Facts.raids = {
	pit = { ring = Vector3.new(1170, 140, -646), of = nil },
	vault = { ring = Vector3.new(-1540, 30, 660), of = 10 },
	ton = { ring = Vector3.new(1170, 140, -646), of = 15 },
}
Facts.RaidArena = { center = Vector3.new(3000, 0, 3000), half = 60 } -- [chosen]

-- Module tables: only the members the bundle reads ([hooks] "Game modules").
-- Lists are empty where the harness has no sourced content: a scenario fills them in world.data.
function Facts.modules(world)
	local record, data = world.record, world.data
	local down = {}
	local modules = {}

	modules["Networking.Networker"] = {}
	modules["Networking.Packets.EntityPacket"] = {
		Input = {
			Fire = function(_self, name, pressed, payload)
				record("EntityPacket.Input", "Fire", name, pressed, payload)
			end,
		},
	}

	-- [src adapters connectVisualPacket] a circular linked list whose head is the signal itself
	local head = {}
	head.Next, head.Previous = head, head
	function head:Connect(fn)
		local node = { Fn = fn, Next = head, Previous = head.Previous }
		head.Previous.Next = node
		head.Previous = node
		return node
	end
	modules["Networking.Packets.VisualPacket"] = { OnClientEvent = head }
	function world.visualNodes()
		local out, node = {}, head.Next
		while node ~= head do
			table.insert(out, node)
			node = node.Next
		end
		return out
	end

	-- [src adapters] our own fighter's state; data.behaviors[name] = { Tags, LifeTime }
	local behavior = {
		GetBehavior = function(_self, name)
			return data.behaviors[name]
		end,
		GetAllBehaviors = function()
			return data.behaviors
		end,
		HasTag = function(_self, tag)
			for _, b in data.behaviors do
				if b.Tags and table.find(b.Tags, tag) then
					return true
				end
			end
			return false
		end,
		HasCooldown = function(_self, name)
			return data.cooldowns[name] == true
		end,
	}
	modules["Entity.Replicators.EntityReplicator"] = { Entity = Types.library("Entity", { Behavior = Types.library("Behavior", behavior) }) }
	modules["Utilities.Enums.VirtualKeys"] = {
		Tap = function(name)
			record("VirtualKeys", "Tap", name)
			-- [src farm/raids] taps "Weapon" until HasWeapon is true; that the key sets it is [inferred]
			if name == "Weapon" and world.character and not data.noWeapon then
				world.tree.setAttr(world.character, "HasWeapon", world.tree.attr(world.character, "HasWeapon") ~= true)
			end
		end,
		Press = function(name, pressed)
			down[name] = pressed or nil
			record("VirtualKeys", "Press", name, pressed)
		end,
		IsDown = function(name)
			return down[name] == true
		end,
	}

	modules["Titan.Guard"] = { Knobs = { PerfectWindow = 0.10 } }
	modules["Titan.PerfectDodge"] = {}
	modules["Titan.WeaponStats"] = {}
	modules["Titan.Flow"] = {}
	modules["Titan.SkillTree"] = {
		OwnedOf = function(_player)
			return data.ownedNodes
		end,
	}
	modules["Titan.SafeZone"] = {
		At = function(at)
			return data.safeZone ~= nil and data.safeZone(at) or false
		end,
	}
	modules["Titan.Config"] = { CursedEnergy = { Costs = data.costs }, Heavenly = { Passives = { Parry = 0.25 } } }
	modules["Titan.Shrine"] = {
		KneelOf = function(shrine)
			return world.tree.get(world.tree.get(shrine, "PrimaryPart"), "CFrame") * CFrame.new(0, 0, 4)
		end,
		IdOf = function(shrine)
			return world.tree.attr(shrine, "ShrineId")
		end,
		TitleOf = function(shrine)
			return world.tree.get(shrine, "Name")
		end,
	}
	modules["Titan.Raids"] = {
		-- [src world/travel KAISEN_GRADES] the grade names, lowest first
		Grades = { "Grade 4", "Grade 3", "Grade 2", "Semi-Grade 1", "Grade 1", "Special Grade" },
		Power = function(_player)
			return data.raidPower
		end,
		Recommend = function(_power)
			return data.raidGrade
		end,
	}
	modules["Titan.Missions"] = {
		Find = function(id)
			return data.jobs[id]
		end,
		PlaceOf = function(job)
			return job.Place
		end,
	}
	modules["Titan.Story"] = { People = data.people, Talks = data.talks, Quests = data.quests }
	modules["Titan.Kaisen.Clans"] = { Stops = data.clanStops, Data = data.clans }
	modules["Titan.Food"] = { Dishes = data.dishes, Shops = data.foodShops }
	modules["Titan.WeaponShop"] = { Shops = data.weaponShops }
	modules["Titan.Journal"] = { Bosses = data.bosses }
	modules["Titan.BossWhere"] = setmetatable({}, {
		__call = function(_, key)
			return data.bossWhere[key]
		end,
	})
	modules["Titan.Bounty"] = {
		Board = function()
			return data.bounties
		end,
	}
	modules["Utilities.Common.WallSweep"] = { K = { On = true }, Clear = function(_ch, _root, _from, to)
		return to
	end }
	modules["Utilities.Visuals.MissionMarkers"] = {
		State = function()
			return data.markers
		end,
		Extra = {},
		Art = {},
	}
	modules["Utilities.Visuals.MissionPickup"] = { _cars = {} }
	return modules
end

function Facts.data()
	return {
		noWeapon = false, -- true: the Weapon key does nothing, as may be the case with fists [unverified in game]
		behaviors = {},
		cooldowns = {},
		ownedNodes = {},
		costs = {},
		raidPower = 1, -- [chosen]
		raidGrade = 1, -- [chosen]
		jobs = {},
		people = {},
		talks = {},
		quests = {},
		clanStops = {},
		clans = {},
		dishes = {},
		foodShops = {},
		weaponShops = {},
		bosses = {},
		bossWhere = {},
		bounties = {},
		markers = { on = false, quiet = false, targets = {} },
	}
end

return Facts
