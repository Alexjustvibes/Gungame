# Gungame

A gritty, slow, scarce-ammo **2v2 third-person team shooter** built in Godot 4.7.
Two players on the same network plus bots, with Windows and macOS supported and keyboard/mouse or a PS5 controller.

> Work in progress. Right now: LAN multiplayer (free-for-all with respawns) on a greybox range, plus an offline practice range with target dummies.

## Play (once builds are posted)
Download the build for your system from the **Releases** page.
- **Mac:** unzip, then **right-click the app → Open → Open** the first time (the app isn't signed). Click **Allow** when macOS asks about incoming network connections.
- **PS5 controller:** pair it over Bluetooth or plug in USB before launching.

## Playing on your home network
1. One person clicks **Host LAN game**.
2. Everyone else waits a second on the main menu. The game shows up under **Games on your network**. Click it (or press ✕).
3. If it doesn't show up, type the host's IP (shown on the host's menu) into **Join IP**.

**Windows:** set your Wi‑Fi to **Private** (Settings → Network & internet → Wi‑Fi → your network), and click **Allow** when Windows Firewall asks about the game.
**Mac:** click **Allow** when macOS asks about incoming connections or finding devices on your local network.

## Controls
| Action | Keyboard / Mouse | PS5 controller |
|---|---|---|
| Move | WASD | Left stick |
| Look | Mouse | Right stick |
| Aim | Right mouse | L2 |
| Fire | Left mouse | R2 |
| Sprint (hold) | Shift | L3 |
| Crouch | C / Ctrl | ○ |
| Reload | R | □ |
| Switch weapon | Tab / 1 / 2 | D-pad ↑ |
| Heal (hold) | F | D-pad ↓ |
| Interact / revive | E | △ |
| Swap shoulder | Q | R3 |
| Menu (pause) | Esc | Options |

## Develop
Open `project.godot` in **Godot 4.7.2** and press F5.
Automated checks (headless):
- `Godot_console --headless --path . res://tests/movement_test.tscn`
- `Godot_console --headless --path . res://tests/gunplay_test.tscn`
- Network (two copies, loopback only): start `res://tests/net_test.tscn -- --role=host`, then `res://tests/net_test.tscn -- --role=client` in a second terminal
