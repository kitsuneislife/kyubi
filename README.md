# kyubi

A Roblox script hub. Run it from an executor:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/calamity", true))()
```

Every feature is free; there is no key.

## Calamity

- One window for PC and phone: choose a goal (level up, jobs, grade, raids, bosses, Reroll or your own order) and press Start. It says what runs, why, and what comes next.
- Reroll ends a life only with your consent, which turns off when Reroll stops, the goal changes or the script starts.
- Auto parry, travel, labels through walls, a quest arrow, and Hide players and Black screen for long runs.
- A debug log that stays on your computer; an export removes names and ids.

The full list is in [CHANGELOG.md](CHANGELOG.md).

## Loader

`src/loader.luau` is the entry point that downloads only the code for the game you are in. Build and check it with:

```sh
nix shell nixpkgs#darklua nixpkgs#luau -c build/build-loader.sh
```

This writes `dist/loader.luau`, compiles it with `luau-compile --null` and runs `tests/loader_spec.luau`.

How it loads:

1. Reads `dist/manifest.json`: `{ "build": "<id>", "games": { "<key>": { "gameIds": [..], "placeIds": [..] } } }`.
2. Picks the game by `game.GameId`, then by `game.PlaceId`. An unsupported game gets a notification and nothing else loads.
3. Downloads `dist/core.luau` and `dist/games/<key>.luau`. Each starts with `-- kyubi-build: <id>`; if that id differs from the manifest's, the hub was updated mid-load and you are asked to run the script again.
4. Runs core, then calls the function the game bundle returns as `start(ctx)` with core's return value.
5. Queues itself for the next teleport (`queue_on_teleport` or `syn.queue_on_teleport`) with the same settings.

A failed or empty download is retried once. Every failure shows a Roblox notification, and running the loader twice in one server is refused while the first run is loaded.

Settings, set before running the loader:

| Setting | Effect |
|---|---|
| `getgenv().KyubiBaseUrl = "https://.../"` | download from another base URL (a fork or branch); default `https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/` |
| `getgenv().KyubiDev = true` | read files from the executor's workspace with `readfile("kyubi/dist/...")` instead of downloading |


## Credits

The Calamity code started as a port of Fluffy by bevankeren (https://github.com/bevankeren/linkstart, no license file), and kyubi is rewriting it piece by piece. kyubi itself is free and has no key system.
