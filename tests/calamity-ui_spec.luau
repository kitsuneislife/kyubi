-- The Calamity menu against the real settings: run with `luau tests/calamity-ui_spec.luau` from the repo root.
local GoalPlan = require("../src/games/calamity/goal-plan")
local Layout = require("../src/games/calamity/ui-layout")
local Model = require("../src/ui/model")
local Schema = require("../src/core/settings-schema")
local Settings = require("../src/games/calamity/settings")

local model = Model.build(Settings.schema, Layout)

local function getter(values)
	return function(id)
		local v = values[id]
		return if v == nil then Model.default(model.byId[id]) else v
	end
end
local function plan(values): string
	return table.concat(GoalPlan.plan(getter(values)) or { "custom" }, " ")
end
local function sections(values): string
	local titles = {}
	local get = getter(values)
	for _, item in Model.shown(model, Model.HOME, function(id) return Schema.status(model.settings, id, get).shown end) do
		if item.section then
			table.insert(titles, item.section)
		end
	end
	return table.concat(titles, ", ")
end
local function eq(got, want)
	assert(got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- every goal has a plan, made of activities the menu can name
for _, goal in Settings.schema.byId.FarmGoal.options do
	local all = { FarmGoal = goal.key, FarmAutoStats = true, FarmAutoAssess = true, FarmJobWaitEnemies = true }
	local steps = GoalPlan.plan(getter(all))
	assert((steps == nil) == (goal.key == "custom"), goal.key .. " has the wrong kind of plan")
	for _, id in steps or {} do
		assert(model.activityById[id], goal.key .. " runs an activity without a name: " .. id)
	end
end

eq(plan({}), "")
eq(plan({ FarmGoal = "level" }), "quests jobs vouch nearby")
eq(plan({ FarmGoal = "job" }), "jobs vouch")
eq(plan({ FarmGoal = "job", FarmAutoVouch = false, FarmJobWaitEnemies = true }), "jobs nearby")
eq(plan({ FarmGoal = "grade" }), "jobs vouch boss")
eq(plan({ FarmGoal = "grade", FarmAutoStats = true, FarmAutoAssess = true }), "jobs vouch boss stats assess")
eq(plan({ FarmGoal = "raid" }), "raid quests")
eq(plan({ FarmGoal = "boss", FarmFiller = "none" }), "boss")
eq(plan({ FarmGoal = "custom" }), "custom")

-- the Farm page shows the chosen goal and nothing of the others
eq(sections({}), "")
eq(sections({ FarmGoal = "raid" }), "Goal, Raids, Stat points, Pickups and food, Limits")
eq(sections({ FarmGoal = "reroll" }), "Reroll, Stat points, Pickups and food, Limits")

print("calamity ui spec passed")
