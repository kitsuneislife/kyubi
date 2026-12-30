# Kyubi changelog

The Kyubi Discord bot reads the first `## ` entry of this file and posts it, so each update replaces that entry with the new one. It used to be the comment block at the top of `calamity`.

Entry line: `Added|Fixed|Changed|Removed | Game | Feature | what a player notices | free`. The last field is always `free` (Kyubi has no premium tier); it stays so the line keeps its five fields.

Every new feature is listed here and added to the feature list below.

## v9.906 | 2026-12-30 | Calamity: Kyubi rebuilt
Changed | Kyubi | Calamity only | Kyubi now covers Calamity alone. The other games are gone, so this one gets all the work | free
Changed | Kyubi | Window | New window for PC and phone: choose one goal, press Start, and read what runs now, why, and what comes next | free
Changed | Kyubi | Always up to date | After a server change Kyubi loads the newest version from GitHub again, never an old copy on your disk | free
Removed | Kyubi | Data sent out | Kyubi no longer sends your name, user ID or any text to another server. It only downloads itself and its logo from GitHub and reads Roblox's server list | free
Added | Kyubi | Debug log | Records what the script decided and why, on your computer only. Export it to report a problem; names and ids are taken out | free
Added | Calamity | Goals | Level up, jobs, grade, raids, bosses, Reroll or your own order: one runs at a time and nothing fights over the character | free
Changed | Calamity | Auto job | Answers the phone, takes the car, does the job and clocks in, and sets a job aside when it cannot be finished | free
Added | Calamity | Auto grade up | Gets you vouched and ready for the assessment, then tells you when to take it | free
Changed | Calamity | Auto raid | Finds the entrance, fights, and goes on to the next raid, with no limit unless you set one | free
Changed | Calamity | Farm bosses | Picks the boss with a full reward and says why the others wait | free
Changed | Calamity | Combat | Fights the way your build does: a character without cursed energy uses weapons and fists instead of charging | free
Changed | Calamity | Stay alive | Leaves a fight it cannot win, rests in a safe place, and stops the farm after three deaths with nothing to heal | free
Changed | Calamity | Travel | One movement system for the map, jobs, quests and raids; it gives up on places it cannot reach instead of getting stuck | free
Changed | Calamity | Reroll | Ends a life only with your consent, never inside a raid or a job, and never when it cannot tell if you were reborn | free
Fixed | Calamity | Failed server change | Tells you why the server change failed and keeps running | free
Removed | Kyubi | Themes and config profiles | There is one look and one settings file that saves itself. Your old settings are carried over; profile files are ignored | free

## All features

Every setting, button and status line of the window, by the label it has there.

### Calamity (129)

Goal, Level up, Auto job, Auto grade up, Auto raid, Farm bosses, Reroll, Custom order, Your order, While waiting, Collect boss core, Buy food,
Stop at level, Stop after, Current job, Fight while waiting, Stop after failed jobs, Your grade, Get vouched, Take the assessment, Current raid, Raid,
Difficulty, Raids to run, Vote to skip breaks, Boss timers, Bosses to fight, Only with full reward, Fight above my level, Mammoths, This life,
Reincarnate at 60, Unspent points, Spend stat points, Fill first, Go to shrine with, Stop Strength at, Stop Defense at, Stop Agility at,
Stop Intelligence at, Stop Barrier at, Stop Output at, Stop Reserves at, Where to stand, Distance, Moves to use, My picks, Farm camera, How you fight,
Cursed energy, Fight with, Stay alive, Retreat below, Rest below, Return above, Answer domains, Auto Parry, Defense style, Parry chance, Timing,
Defend against, Also defend against players, Face the attacker, Break combos, Show attack ranges, Show defense bar, Insta Kill, Finish below, Range,
Last use, Win clashes, Chant barriers, Hit combo rings, This session, Copy the log (fights), Save the log (fights), Clear the log (fights),
Destination, Current trip, Go there, Stop the trip, Update the list, Travel by, Travel speed, Unlock all shrines, Fly, Fly speed, Noclip, Speed Boost,
Boost speed, Labels through walls, View distance, Show, Details, Quest arrow, Point to, Markers, Pointing to, Full brightness, No fog,
No screen effects, Mod protection, If a mod joins, Mods in this server, Protect perma-death slot, Stay connected, Resume after server switch,
Switch server, Show or hide menu, Pause or resume, Menu size, No animations, Save power, FPS limit, Hide players, Black screen, Lines to show,
Newest lines, What to record, Log status, Export the log (debug), Clear the log (debug), Auto Parry key, Insta Kill key, Fly key, Noclip key,
Speed Boost key, Quest arrow key, Labels key

- The window: choose one goal and press Start. It shows what runs now, why, and what comes next, says "Needs you" when only you can go on, and has a search. It fits PC and phone.
- Reroll consent: a life ends only while Reroll runs and "Reincarnate at 60" is on. That turns off when Reroll stops, the goal changes or the script starts. No life ends inside a raid or a job, or when the script can't tell if you were reborn.
- Debug log: records what the script decided and why. It stays on your computer, an export removes names and ids, and nothing is sent.
- Hide players and Black screen change only what your screen draws.
