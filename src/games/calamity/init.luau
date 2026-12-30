-- Calamity. Runs its modules in load order; they share the ctx table.
--
-- The game code was ported from github.com/bevankeren/calamity @ 74861b9 (that repository has no license file).
-- Its logic is kept as it was.
-- Every game-dependent value (PlaceIds, GameId 10771959469, PlaceVersion 1328, remote and module names, animation and projectile
-- catalogs) comes from that script, recorded there as verified on 2026-12-22.
-- Settings are in ctx.store, saved to KyubiCalamity.json (runtime). Nothing starts by itself on a new run.
return {
    id = "calamity",
    start = function(hub)
        local okBlock, errBlock = pcall(function()
            local ctx = { hub = hub }
            for _, load in ipairs({
                require("./state"),
                require("./config"),
                require("./lifecycle"),
                require("./runtime"),
                require("./adapters"),
                require("./adapters/holds"),
                require("./adapters/profile"),
                require("./adapters/targets"),
                require("./animations"),
                require("./replicators"),
                require("./geometry"),
                require("./hit-learning"),
                require("./parry/setup"),
                require("./parry/entities"),
                require("./parry/timing"),
                require("./parry/threats"),
                require("./parry/watcher"),
                require("./parry/domains"),
                require("./parry/packets"),
                require("./parry/engine"),
                require("./parry/bind"),
                require("./minigames"),
                require("./world/modules"),
                require("./world/art"),
                require("./world/staff-guard"),
                require("./world/anti-afk"),
                require("./world/hide-players"),
                require("./world/black-screen"),
                require("./world/status-hud"),
                require("./world/quest-arrow"),
                require("./world/travel"),
                require("./shared-arbiter"),
                require("./adapters/movement"),
                require("./adapters/slot-protection"),
                require("./adapters/free-move"),
                require("./activities/movement-loop"),
                require("./activities/manual-move"),
                require("./world/lighting"),
                require("./world/esp-slots"),
                require("./world/esp-render"),
                require("./farm/setup"),
                require("./farm/runtime"),
                require("./farm/events"),
                require("./farm/defense"),
                require("./farm/prompts"),
                require("./farm/core-finder"),
                require("./farm/stats"),
                require("./farm/targets"),
                require("./farm/moves"),
                require("./farm/insta-kill"),
                require("./farm/fight"),
                require("./farm/boss-core"),
                require("./farm/bosses"),
                require("./adapters/prompts"),
                require("./adapters/phone"),
                require("./adapters/job-place"),
                require("./adapters/mission"),
                require("./adapters/raid"),
                require("./adapters/promotion"),
                require("./adapters/hands"),
                require("./adapters/goal-settings"),
                require("./farm/story-quests"),
                require("./farm/recovery"),
                require("./farm/goal-loop"),
                require("./farm/queue"),
                require("./side-quests"),
                require("./reroll"),
                require("./live-options"),
                require("./status"),
                require("./debug-log"),
                require("./window"),
            }) do
                load(ctx)
            end
        end)
        if not okBlock then
            hub.print("[KyubiCalamity] block failed: " .. tostring(errBlock))
            hub.recorder:log("error", "script", "The script did not load: %s", tostring(errBlock))
            hub.saveLog(true) -- the job that saves may not exist
        end
    end,
}
