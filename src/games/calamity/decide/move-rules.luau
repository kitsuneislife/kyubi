--!strict
-- What is known about moves by name, and which weapons are ranged. Data only.
-- A move that is not here still works: it is a tapped or held "damage" move, so a new technique is
-- usable on day one. Sources: the game notes in docs/knowledge/game (HOLD and TAP x2 are printed on
-- the game's own hotbar) and the lists the script already had.
export type Rule = {
	kind: string,
	press: string?,
	art: boolean?,
	followUp: string?,
	belowHealth: number?,
	heals: number?,
	armNeeded: boolean?,
}

local MoveRules = {}

-- Kinds the rotation may use. The others belong to defense, recovery or nobody.
MoveRules.ATTACK_KINDS = { damage = true, area = true, dash = true, ultimate = true } :: { [string]: boolean }

MoveRules.MOVE_RULES = {
	["Dismantle"] = { kind = "damage", press = "hold" },
	["Cleave"] = { kind = "area", press = "hold" },
	["Web Dismantle"] = { kind = "area", press = "doubleTap", armNeeded = true },
	["Fuga"] = { kind = "ultimate", armNeeded = true },
	["Meteor"] = { kind = "ultimate" },
	["Hollow Purple"] = { kind = "ultimate" },
	["Blue"] = { kind = "area", followUp = "Red" },
	["Red"] = { kind = "area" },
	-- Raised by the guard, never by the rotation
	["Infinity"] = { kind = "utility", press = "hold" },
	-- The combo breaker spends it
	["Burst"] = { kind = "burst", press = "tap", art = true },
	["Burst Mend"] = { kind = "heal", press = "tap", art = true, belowHealth = 70, heals = 22 },
	["Reversed Cursed Technique"] = { kind = "heal", press = "hold", art = true },
	["Simple Domain"] = { kind = "domainGuard", press = "tap", art = true },
	["Hollow Wicker Basket"] = { kind = "domainGuard", press = "tap", art = true },
	["Falling Blossom Emotion"] = { kind = "domainGuard", press = "tap", art = true },
	["Domain Expansion"] = { kind = "domain", armNeeded = true },
	["Veil"] = { kind = "utility" },
	["Teleport"] = { kind = "utility" },
	["Learn"] = { kind = "utility" },
	["Unseal"] = { kind = "utility" },
	["Arsenal"] = { kind = "utility" },
	["Angelic Flight"] = { kind = "utility" },
	["Sense"] = { kind = "utility" },
} :: { [string]: Rule }

-- In the order the domain answer tries them
MoveRules.DOMAIN_GUARDS = { "Simple Domain", "Hollow Wicker Basket", "Falling Blossom Emotion" }

MoveRules.RANGED = { ["Bow"] = true, ["Dual Pistols"] = true, ["Glock"] = true } :: { [string]: boolean }

-- zoneNeed: the ZoneNeed attribute of the tool, which only the strongest moves carry
function MoveRules.ruleFor(name: string, zoneNeed: number?): Rule
	local rule = MoveRules.MOVE_RULES[name]
	if rule then
		return rule
	end
	return { kind = if zoneNeed and zoneNeed > 0 then "ultimate" else "damage" }
end

return MoveRules
