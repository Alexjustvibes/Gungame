# 📜 DEVLOG: GUNGAME, First Playable 2v2

## Entry #0: Quest Accepted
**2026-12-12 11:47 PST**

**Main Quest:** me (Windows, keyboard/mouse) and my friend (Mac, PS5 controller) download the game from GitHub, find each other on our home Wi‑Fi, and play a full 2v2 elimination match with bots. The gunplay feels heavy, scarce and tense.

**Where it came from:** I love the slow, gritty team multiplayer of the survival-shooter genre and wanted my own version I could add my own ideas to. The plan is to keep the essence (weight, scarcity, vulnerability, teamwork) and build everything ourselves.

**Starting hypothesis:** the "essence" isn't secret numbers, it's design rules: momentum, committed sprinting, aim-only reticle, no regen, slow heals, downed states. Those can be built, tested and then tuned by playing.

---

## Entry #1: Skeleton + Third-Person Controller 🤖
**2026-12-12**

**What's in:**
- **Controls autoload** (`autoload/controls.gd`) registers every action for keyboard/mouse *and* gamepad. The PS5 layout is L2 aim, R2 fire, L3 sprint, ○ crouch, □ reload, △ interact, R3 shoulder swap, Options pause. The right stick uses a response curve for fine aim plus a turn boost when held at the edge. On-screen prompts switch between keyboard and PlayStation glyphs automatically.
- **`PlayerInput`**: one struct for "what this player wants to do this tick." Today the keyboard/pad fills it. Later the network and the bots will fill the exact same struct.
- **Player controller** (`player/player.gd`):
  - Walk 3.3 m/s, sprint 5.5 (forward only, cancelled by aiming), crouch 1.7, aim-walk 1.9, crouch-aim 1.3
  - Speed builds up over a few tenths of a second and stops in ~0.3 s, and reversing direction brakes first
  - The body turns toward movement with weight (wider turns while sprinting) and snaps to the camera while aiming
  - Over-the-shoulder camera with collision (no clipping into walls), a shoulder swap, aim zoom, a slight FOV push when sprinting, and heavier footfall bob when sprinting
  - Crouch toggle with a ceiling check, so you can't stand up inside a low tunnel
- **Test range:** greybox with waist-high cover, shoulder-high crates, full walls, a crawl tunnel, a ramp to a platform and a long lane. Overcast, foggy, desaturated.

**Automated checks (`tests/movement_test.tscn`): 12/12 pass.** They cover gradual walk build-up, top speeds, aim blocking sprint, stopping in 0.3 s, crouch speed, no sideways sprint, staying crouched in the tunnel, walls, the ramp, and the pitch clamp.

**Next:** 🧑 feel check in the test range with both keyboard/mouse and a controller.

**Feel check:** ✅ "Feels good." On to gunplay.

---

## Entry #2: Gritty Gunplay Core 🤖
**2026-12-12**

**Two original guns** (all numbers live in `weapons/weapon_data.gd` for tuning):
| | Drover Carbine (primary) | Tally Pistol (sidearm) |
|---|---|---|
| Damage body / head | 40 / 80 | 22 / 44 |
| Shots to kill (100 HP) | 3 body, or head + body | 5 body |
| Fire | semi-auto, 0.45 s | semi-auto, 0.24 s |
| Mag / starting reserve | 5 / 10 | 8 / 16 |
| Reload | 2.3 s | 1.5 s |
| Full damage to | 35 m (60% by 70 m) | 15 m (50% by 40 m) |

**The feel rules, all built:**
- **Sway** drifts slowly. It's small when you stand still, about 3× bigger when you move, it gets shaky fast and settles slowly (still shaky half a second after you stop), and crouching steadies it. You see the sway on screen, so what you see is where the bullet goes.
- **Recoil** kicks hard. About half recovers on its own and the rest stays, so you pull it back down yourself.
- **No crosshair until you aim.** Hip fire has a 4° cone, roughly 40× worse than aiming.
- **Bullets leave the gun, not the camera.** Cover between you and the target blocks the shot even if the over-the-shoulder camera can see past it. Crouch-aiming **pops you up** over waist-high cover, which also exposes your head and chest to return fire.
- **Sprinting** can't shoot and cancels reloads. Switching weapons takes 0.5–0.7 s.
- **Health:** 100 HP with **no regen**. A health kit heals +60 but takes **4 seconds of holding** the button. You crawl while healing, can't aim or shoot, and letting go cancels it (you keep the kit). You start with 1 kit.
- **Controller aim slowdown:** with a pad, the right stick slows while your reticle is over an enemy. There's no pull or snap.
- **Hit feedback:** hitmarker (red for headshots, bigger on a kill), a tick sound, the target flashes, and the screen edge bleeds red when you're hurt.
- **Sounds are generated in code** (filtered noise + a low thump), so there are no sound files to license yet.

**Range:** 6 dummies with real head/body hitboxes. One is close, one is crouched behind waist-high cover (headshot only), one strafes at mid range, one is at long range, one strafes far away, and one is up on the platform. They fall over and stand back up after 3 s. **K** hurts you 25 to test healing.

**Bug the tests caught:** aiming and firing on the same frame fired from the *hip* (the aim state was a frame late). Fixed.

**Automated checks: 28/28 gunplay + 12/12 movement pass.** They cover shots-to-kill, headshots, falloff, semi-auto, fire-rate cap, mag/reserve, reload timing, sprint cancelling reloads, no sprint-shooting, switch timing, heal timing/cancel/slow/no-shoot, no regen, walls blocking, crouch-aim popping over cover, recoil climb, sway grow/settle, and hip vs aimed spread.

**Next:** 🧑 feel check with mouse and controller, then LAN multiplayer.

**Feel check:** ✅ "Feels good." On to multiplayer.

---

## Entry #3: LAN Multiplayer 🤖
**2026-12-12**

**How it works:**
- **The host runs the match.** It's the server and a player at the same time. It decides every hit and owns everyone's health, so a client can't fake damage. Clients send "I fired from here, this way", and the host traces the bullet and applies the damage.
- **You move your own character.** Each computer simulates its own player and sends position, aim, stance, sprint and aim-state to the others about 60×/s. Copies of other players glide smoothly toward the latest update. On a home network this feels instant, with no waiting for the host.
- **Your own shots show instantly** on your screen. The host's hitmarker comes back a moment later.
- **Discovery:** while hosting, the game announces itself on the LAN once a second, and the main menu lists games automatically ("Join HOST (192.168.1.x) 1/4"). Join-by-IP is the fallback, and the menu shows this computer's IP.
- **Safety checks:** a version mismatch gets a clear message, full games refuse new players, and impossible shots (fired from far away from where the host thinks you are) are ignored.
- **Respawn:** 3 s after going down, at your own spawn point, with full ammo. (Teams, rounds and the downed/revive state come in the next step.)

**New screens:** a **main menu** (name, Host, Practice range, the list of found games, Join IP, Quit) and a **pause menu** (Esc/Options: Resume, Leave game). Both work with a controller.

**The network test (`tests/net_test.gd`)** runs two copies of the game on this PC, on loopback only. The client has to *find* the host by discovery, then walk, crouch, shoot, get shot, die and respawn. **20/20 pass.** It also caught a timing bug in the test itself (the client left before the host finished checking). Gunplay 28/28 and movement 12/12 still pass.

**Heads-up for the real LAN test:** Windows has this Wi‑Fi set to **Public**, which blocks incoming LAN connections. Before her Mac can join a game hosted on this PC, set the Wi‑Fi to **Private**, and allow Godot/Gungame through the firewall when Windows asks.
