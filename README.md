# Gungame

A gritty, slow, scarce-ammo **2v2 third-person team shooter** built in Godot 4.7.
Two players on the same network plus bots, with Windows and macOS supported and keyboard/mouse or a PS5 controller.

> Work in progress. Right now: LAN 2v2 matches with bots filling empty seats (or solo vs bots), elimination rounds, downed/revive/finish, two maps (**Cinder Yard** and **Sluiceway**), six weapons to pick from, smoke and frag grenades, melee, pings, a scoreboard, sound, a full settings screen, and an offline practice range. Windows and Mac builds are on the Releases page.

## Play
Download the latest build from the **[Releases page](https://github.com/Alexjustvibes/Gungame/releases/latest)**: `…-windows.zip` or `…-mac.zip` (Mac: Apple Silicon and Intel, macOS 11+).
- **Mac first launch:** the app isn't from the App Store. Open it once, click **Done**, then go to **System Settings → Privacy & Security → Open Anyway**. Click **Allow** when it asks to find devices on your local network.
- **Windows first launch:** **More info → Run anyway**, then allow it through the firewall on **Private** networks.
- **PS5 controller:** pair it over Bluetooth (hold PS + Create) or plug in USB before launching.

Full first-launch help is in each release's notes ([RELEASE_NOTES.md](RELEASE_NOTES.md)).

**Making a release (maintainer):** bump `config/version` in `project.godot`, update `RELEASE_NOTES.md`, commit, then `git tag v0.5.0 && git push origin v0.5.0`. GitHub Actions runs the tests, builds Windows + Mac, and posts the release.

## Playing on your home network
1. One person clicks **Host LAN game**.
2. Everyone else waits a second on the main menu. The game shows up under **Games on your network**. Click it (or press ✕).
3. If it doesn't show up, type the host's IP (shown on the host's menu) into **Join IP**.

**The host picks the match** on the main menu under **Match setup**: the map (Cinder Yard or Sluiceway), rounds to win (3–6), whether bots fill empty seats, and bot skill. Whoever joins plays the host's choice.

**Your loadout** (main menu → **Loadout**, or **Esc / Options → Loadout** in the lobby): a primary (Drover Carbine, Barrow Pump, Kestrel 9mm or Vesper .308), a sidearm (Tally Pistol or Anvil .357) and one throwable (smoke or frag). **Settings** (main menu or pause menu) has sensitivity, invert look, hold/toggle for aim, crouch and sprint, field of view, crosshair, HUD size, volumes and graphics.

**Bots** fill any empty seats. Players team up first (you and a friend on ASH vs 2 bots on RUST). When someone joins, a bot gives up its seat, and when they leave, a bot takes it back. **Play vs bots (solo)** is you + a bot teammate vs 2 bots, with no network needed.

**Windows:** set your Wi‑Fi to **Private** (Settings → Network & internet → Wi‑Fi → your network), and click **Allow** when Windows Firewall asks about the game.
**Mac:** click **Allow** when macOS asks about incoming connections or finding devices on your local network.

## The map: Cinder Yard
A derelict freight yard at dusk. The two halves mirror each other, so neither team gets the better side.
- **Spawn pockets** behind blast walls: nobody can see into your spawn from across the map. Leave by the back corners.
- **Warehouse** in the middle: open roof, a door on every side, windows at cover height.
- **Site office** on your left (with an alley behind it) and **boxcars + a raised loading dock** on your right.
- Three ways across (office side, warehouse, boxcars), all within ~20% of each other in length.

![Warehouse](docs/cinder_yard_warehouse.png)
![From the loading dock](docs/cinder_yard_dock.png)

## The map: Sluiceway
A concrete canal lock and pump station at dawn, also mirrored for fairness. Three lanes:
- **Pipe levee** on the left: a raised 1.2 m walkway with low parapets, reached by ramps at each end.
- **Sluice gate** in the middle: staggered lock piers and a turbine deck.
- **Pump house** on the right: two rooms, with a service alley behind.

## How a match works
- **Lobby:** warm up, switch team with **T / D-pad ←**. The host **holds Enter / D-pad →** to start.
- **Rounds:** last team standing wins. First to **4** wins the match (the host can pick 3–6).
- **Loadout:** one primary, one sidearm, one throwable. **Smoke** blocks sight for about 9 s (cover a revive or a crossing). A **frag** bursts about 2 s after the throw. Hold to aim the throw, release to let go.
- Hold **Tab / touchpad** for the scoreboard (kills, downs, finishes, revives, deaths, damage). It also shows at the end of the match.
- At 0 HP you're **down**, not dead. Crawl to cover. A teammate **holds △ / E for 3.5 s** to revive you, and an enemy **holds △ / E for 1.5 s** (or shoots you) to finish you. You bleed out in about 20 s.
- If your whole team is down at once, you lose the round.
- No friendly fire, but teammates still block your bullets.

## Controls
| Action | Keyboard / Mouse | PS5 controller |
|---|---|---|
| Move | WASD | Left stick |
| Look | Mouse | Right stick |
| Aim | Right mouse | L2 |
| Fire | Left mouse | R2 |
| Sprint | Shift | L3 |
| Crouch | C / Ctrl | ○ |
| Reload | R | □ |
| Switch weapon | Mouse wheel / 1 / 2 | D-pad ↑ |
| Throw smoke / frag (hold to aim, release) | G | R1 |
| Melee | V | ✕ |
| Ping a spot for your team | Z / middle mouse | L1 |
| Heal (hold) | F | D-pad ↓ |
| Revive / finish (hold) | E | △ |
| Scoreboard (hold) | Tab | Touchpad |
| Swap shoulder | Q | R3 |
| Switch team (lobby) | T | D-pad ← |
| Start match (host, hold) | Enter | D-pad → |
| Menu, loadout, settings | Esc | Options |

In menus: D-pad / left stick to move, **← →** to change a choice or slider, **✕** to press, **○** to go back, **L1 / R1** to switch settings tabs.
Aim, crouch and sprint can each be set to **hold** or **press to toggle** in Settings → Controls.

## Develop
Open `project.godot` in **Godot 4.7.2** and press F5.
Automated checks (headless):
- `Godot_console --headless --path . res://tests/movement_test.tscn`
- `Godot_console --headless --path . res://tests/gunplay_test.tscn`
- `Godot_console --headless --path . res://tests/match_test.tscn`
- `Godot_console --headless --path . res://tests/map_test.tscn --fixed-fps 60` (map: symmetry, sightlines, routes, cover)
- `Godot_console --headless --path . res://tests/bot_test.tscn --fixed-fps 60` (bot behaviour)
- `Godot_console --headless --path . res://tests/soldier_test.tscn` (soldier model lines up with the hit areas)
- `Godot_console --headless --path . res://tests/audio_test.tscn` (sound)
- `Godot_console --headless --path . res://tests/ui_test.tscn` (menus, settings, loadout, scoreboard, HUD; puts your settings back afterwards)
- `Godot_console --headless --path . res://tests/bot_match_test.tscn --fixed-fps 60 -- --level=normal` (4 bots play a whole match on Cinder Yard; add `--map=range` for the range)
- Bots over the network: `res://tests/bot_net_test.tscn -- --role=host`, then `-- --role=client` in a second terminal (`-- --role=solo` for solo mode)
- Network (two copies, loopback only): start `res://tests/net_test.tscn -- --role=host`, then `res://tests/net_test.tscn -- --role=client` in a second terminal
