# Gungame

A gritty, slow, scarce-ammo **2v2 third-person team shooter** built in Godot 4.7.
Two players on the same network plus bots, with Windows and macOS supported and keyboard/mouse or a PS5 controller.

> Work in progress. Right now it has a firing-range test level with movement, gunplay and target dummies.

## Play (once builds are posted)
Download the build for your system from the **Releases** page.
- **Mac:** unzip, then **right-click the app → Open → Open** the first time (the app isn't signed). Click **Allow** when macOS asks about incoming network connections.
- **PS5 controller:** pair it over Bluetooth or plug in USB before launching.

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
| Pause / free mouse | Esc | Options |

## Develop
Open `project.godot` in **Godot 4.7.2** and press F5.
Automated checks (headless):
- `Godot_console --headless --path . res://tests/movement_test.tscn`
- `Godot_console --headless --path . res://tests/gunplay_test.tscn`
