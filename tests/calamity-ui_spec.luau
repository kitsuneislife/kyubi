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
eq(plan({ FarmGoal = "level" }), "vouch quests jobs nearby")
eq(plan({ FarmGoal = "job" }), "vouch jobs")
eq(plan({ FarmGoal = "job", FarmAutoVouch = false, FarmJobWaitEnemies = true }), "jobs nearby")
eq(plan({ FarmGoal = "grade" }), "vouch jobs boss")
eq(plan({ FarmGoal = "grade", FarmAutoStats = true, FarmAutoAssess = true }), "vouch stats assess jobs boss")
eq(plan({ FarmGoal = "raid" }), "raid quests")
eq(plan({ FarmGoal = "boss", FarmFiller = "none" }), "boss")
eq(plan({ FarmGoal = "custom" }), "custom")

-- the reroll goal has no service, so nothing offers it
assert(model.hidden.reroll and not model.tabOf.FarmRerollReincarnate)
for _, tab in model.tabs do
	assert(tab.goal ~= "reroll", "a tab offers the reroll goal")
end

-- every goal on offer has a tab, and what a goal runs links to a tab that exists
for _, goal in Settings.schema.byId.FarmGoal.options do
	local found = goal.key == Schema.OFF or model.hidden[goal.key]
	for _, tab in model.tabs do
		found = found or tab.goal == goal.key
	end
	assert(found, goal.key .. " has no tab")
end

-- "Fight while waiting" belongs to the job goal alone (M1)
local waits = Settings.schema.byId.FarmJobWaitEnemies.shownFor
assert(#waits == 1 and waits[1].id == "FarmGoal" and #waits[1].is == 1 and waits[1].is[1] == "job")

print("calamity ui spec passed")
