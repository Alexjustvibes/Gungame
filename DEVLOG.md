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

---

## Entry #4: 2v2 Match Rules 🤖
**2026-12-12**

**The match, start to finish:**
- **Lobby / warm-up:** everyone runs around, and getting shot just respawns you after 3 s. Teams are **ASH** (blue-grey) and **RUST** (rust-red), 2 each, auto-balanced. **T / D-pad ←** switches team. The host **holds Enter / D-pad →** for 1 s to start (holding avoids accidental starts).
- **Countdown:** 5 s at your team's spawn. You can look around but not move.
- **Live round (2:30):** elimination. At 0 HP you go **DOWN**, not dead:
  - Down: crawl at 0.7 m/s, no shooting, aiming or healing, with a 30-point bleed pool that drains in about 20 s.
  - A teammate **holds △ / E for 3.5 s** to revive you (you get back up with 30 HP). Letting go resets it, and you can't move or shoot while reviving.
  - An enemy **holds △ / E for 1.5 s** to finish you, or just shoots you again.
  - **If your whole team is down at the same time, you lose the round.** Nobody is left to pick you up.
  - **Timeout:** the team with more players standing wins, then the team with more total health, otherwise it's a draw.
- **No friendly fire.** Teammates still block your bullets, so don't shoot through your partner.
- **First to 4 rounds** wins. Then it goes back to the lobby after 8 s.
- **Joining mid-round:** you watch until the next round.
- **When you're out:** your camera follows a teammate who's still alive.

**HUD:** score + round timer at the top, then a roster (● up, ▼ down, ✕ out, * = you), a kill feed ("A downed B", "C revived B", "A finished B", "B bled out"), big centre calls ("ROUND 2 · 3…", "FIGHT", "ASH WINS THE ROUND"), "Hold △ to revive Sam" prompts with a progress bar, and a downed screen with a bleed-out countdown. Teammates get a name over their head (red **DOWN** when they need you). Enemies get nothing, so you have to spot them.

**Real bugs the tests caught:**
1. **Stuck crawling:** if you were finished while downed, you stayed flagged "downed" into the next round. You could only crawl and couldn't shoot. Fixed.
2. **Bulletproof corpses:** dead players' hitboxes still stopped bullets, so a body worked as cover. Fixed: the dead can't be hit, and bullets pass over them.

(Test-helper problems along the way: the scripted shooter released the trigger before its tick saw it, spawned inside the back wall, and stood behind its own teammate. All fixed in the tests, not the game.)

**Tests:**
- **Match test 27/27:** one process, 4 scripted players (the same path the bots will use), covering every rule above.
- **Network test 26/26:** two copies of the game, now including teams and a real networked round (countdown freeze → live → the client's team goes down → "ASH WINS THE ROUND" reaches the client).
- Gunplay 28/28 and movement 12/12 still pass.

**Next:** bots to fill the empty slots, so me + her vs 2 bots works.

---

## Entry #5: Bots 🤖
**2026-12-12**

**What they are:** a bot is a normal player with a "brain" that runs only on the host's computer. Every tick it fills in the same controller input a human would. So bots follow every rule you do: sway, recoil, 5-round mags, slow reloads, slow heals, going down, bleeding out. They can't cheat on aim or ammo.

**Where they show up:**
- **Empty seats get bots.** Players team up first, so it's you + your friend on ASH vs 2 bots on RUST. Alone, you get a bot teammate.
- When someone joins, a bot hands over its seat. When they leave, a bot takes it back.
- In the lobby, **T** can swap you with a bot on the other team.
- Menu: **Play vs bots (solo)**, which needs no network (no firewall prompt), and **Bot skill: Easy / Normal / Hard**.
- On your friend's Mac, bots are just synced players. The host does all their thinking.

**How they think** (most urgent first):
- **Down:** crawl toward a teammate.
- **Enemy in range:** fight.
  - Reaction time before the first shot: 0.4–0.9 s depending on skill.
  - The first aim is off by a few degrees and settles in, with a small shake that never fully goes away.
  - Only fires with a clear line. Aims at the head if that's all that shows over cover.
  - Crouches at long range. Strafes up close.
  - **Won't waste scarce ammo on shots past its effective range (28/36/46 m)**. It closes in instead.
  - After ~4 s without a shot, it moves to a new angle.
- **Hurt or empty mid-fight:** runs to the nearest spot that blocks the enemy's view. It prefers cover tall enough to hide its head.
- **Teammate down and no enemy close:** goes to revive (holds △ for 3.5 s like you).
- **Enemy down that it knows about:** goes over and finishes them.
- **Hurt and nobody around:** crouches and heals.
- **Heard a gunshot or saw someone a moment ago:** pushes there. With 2 bots on a team, one pushes and **one flanks wide**.
- **Nothing known:** moves up with the team and checks cover spots on the enemy's side.
- **Senses:** sees in a cone in front (wider when harder) and notices you within 6 m even from behind. Can't see through walls. Misses a crouched, still player far off in the haze. **Hears gunshots** within 45 m.
- **Moving around:** follows a walkable-area map of the level (routes around walls and up the ramp; skips the crawl tunnel) and gets itself unstuck if it bumps into something.

**Bugs found along the way:**
- **Riding on heads:** if you stood on someone's head and they moved or respawned, you got carried with them. Players no longer ride on each other.
- **Bot logic fixes:**
  - Sprinting kept cancelling bot reloads.
  - A bot with an empty pistol never switched back to its loaded carbine.
  - Bots traded long-range shots across the map until everyone was out of ammo.
  - Bots wouldn't revive a teammate while an enemy 50 m away was in view.
  - Bots stared forever at someone crouched behind low cover.

**Tests:**
- **Bot behaviour 17/17:** sees in front but not behind or through walls, misses a crouched player in the haze, hears a shot and turns, reacts in 0.4–2 s, downs a standing target, isn't a perfect aimbot (~60–85% hits at 25 m), crosses the map around walls, revives a teammate, finishes an enemy, reloads, heals, takes cover when hurt and empty, and never shoots a teammate.
- **Bot vs bot full matches:** easy, normal and hard all finish. Rounds end by a wipe, nobody gets stuck, revives and finishes happen, and the scores were close on easy (2–4) and normal (3–4).
- **Bots over the network (two copies) 12/12:** alone you get 3 bots. Your friend joins and takes your bot teammate's seat (you two vs 2 bots). On their screen, the bots move and win the round against two idle players. When they leave, a bot refills the seat. **Solo mode 3/3.**
- All earlier tests still pass: movement 12, gunplay 28, match 27, network 26.

**Known:** rounds on this practice range are short (10–20 s between bots) because the two spawns can see each other across open ground. The real map in step 9 fixes that with proper sightlines.

**Next:** a greybox map built for 2v2: routes, cover, and no spawn-to-spawn sightlines.

---

## Entry #6: Greybox Map — Cinder Yard 🤖
**2026-12-12**

**The map:** an original layout of a derelict freight yard at dusk, about 60 × 54 m. The layout:
- **Spawn pockets:** each team starts behind a blast wall with side wings and leaves by the back corners.
- **Warehouse (centre):** an open-roofed shell with a door on every side, windows at waist height (shoot through or duck under), a centre pillar, and crates inside.
- **Site office (each team's left):** brick, with doors and windows and an alley behind it for sneaking.
- **Rail line (each team's right):** two tracks with abandoned boxcars. A long lane between them, and hard cover.
- **Loading dock:** raised 1.2 m with one ramp up and a low rail to duck behind. It gives height, but it's exposed.
- **Scatter:** waist-high barriers, shoulder-high crates, a fence by the tracks, and a low wall on the halfway line.
- **Mood:** low warm sun, long shadows, cold haze, washed-out colour.
- **Fair by construction:** every piece is placed in pairs mirrored through the centre, so both teams get exactly the same map, same handedness for over-the-shoulder peeking included.

**Map checks (11/11):**
- All 116 solid pieces have a mirror twin.
- 0 of 2,730 sight lines between the spawn areas are clear. 0 lines from the loading dock reach into the enemy pocket (its back exit corner is visible from ~49 m, past every bot's shooting range).
- Bots can path everywhere.
- Spawn to spawn is 63 m (~15 s at a run).
- The three routes are 62 / 70 / 75 m.
- Cover within 6 m of 187/187 sampled spots.
- A real player walks up the ramp, through the doors, into the office and across the map.

**Bots on the new map:**
- **Rigged coin flip:** bots picked their flanking side from their name, so the two teams played differently. RUST won 12 of 13 rounds on a mirrored map. Now it's a coin flip each round: ASH 9 vs RUST 10 over the next three matches.
- **Search the spawn pocket:** bots with no info now check the enemy's spawn pocket and then search the area around it, instead of stopping outside the blast wall.
- **Teammate deadlock:** two bots could stand together forever, each waiting for the other. Fixed: once a bot reaches the enemy area, it searches on its own.
- **Wider doors:** warehouse doorways went from 1.4 to 1.8 m, so nobody snags on the frame.

**Other changes:**
- Maps now share a base (`GameMap`): walls with doors and windows, mirrored pieces, mood settings, spawn points, bot navigation and cover spots. The practice range uses it too.
- LAN and solo games play on Cinder Yard. The two-human network test uses the open range, because it needs the spawns to see each other for long shots.
- Version 0.5.0.

**All tests:** map 11, bots 17, full bot matches on Cinder Yard (easy / normal / hard), bots over LAN 12 + solo 3, network 26, match 27, gunplay 28, movement 12.

**Next:** Windows + Mac builds on GitHub Releases, and the real LAN test with her PS5 controller.

---

## Entry #7: Builds on GitHub Releases 🤖
**2026-12-12**

**First public build: [v0.5.0](https://github.com/Alexjustvibes/Gungame/releases/tag/v0.5.0)**
- **Windows:** `Gungame-v0.5.0-windows.zip`, a single `Gungame.exe` (38 MB zipped).
- **Mac:** `Gungame-v0.5.0-mac.zip`, a **universal** app that runs natively on Apple Silicon and Intel (macOS 11+ / 10.15+). It's ad-hoc signed and includes the "find devices on your local network" text macOS needs for LAN discovery.

**How builds happen now:** a version tag (`git tag v0.6.0 && git push origin v0.6.0`) triggers GitHub Actions:
1. Download the official Godot 4.7.2 and export templates (cached after the first run).
2. Check the tag matches the version in `project.godot`.
3. Run the headless test suites (movement, gunplay, match rules, map, bots: 95 checks).
4. Export Windows and Mac.
5. Publish the release with `RELEASE_NOTES.md` as the description.

It takes about 1.5 minutes and costs nothing (free for public repos). No 1.3 GB download on my PC.

**Checked after publishing:** both zips downloaded from the release; the Mac app is a 2-architecture universal binary with a signature, the right bundle id, version and local-network text; the Windows exe starts and exits cleanly.

**Hiccup:** GitHub refused the first push because my login lacked the `workflow` permission. Fixed with `gh auth refresh -s workflow`.

**Added:** app icon (rust crosshair), `RELEASE_NOTES.md` (download + first-launch help for Mac Gatekeeper, Windows SmartScreen and firewall, PS5 pairing), `docs/LAN_TEST.md` (the checklist for the real test).

**Next (🧑):** the real LAN test: me on Windows, her on the Mac with the PS5 controller.

---

## Entry #8: "The bots aren't doing anything" 🐛
**2026-12-12**

**What happened:** I launched the game and the bots just stood there. They weren't broken: bots wait in the lobby until the host **holds Enter** to start the match, but **nothing on screen said so**. A UI problem, not an AI problem.

**Fixes (v0.5.1):**
- **Play vs bots (solo)** now starts the match by itself ~2 s after loading, and again after each match.
- The lobby shows **"Bots wait here until the match starts"** above the start prompt.
- New **`--selftest`** flag for the real build (`Gungame.exe --headless -- --selftest`): starts a solo match and checks every bot moves. Passes headless and in a real window (3 bots moving 10 s in).

**Lesson:** if the player has to press a hidden button for the game to "work", the game looks broken. Say it on screen, or don't make them press it.

---

## Entry #9: Soldiers instead of blobs 🎨
**2026-12-12**

Players were capsules. Now each one is a **soldier built from simple shapes** (no downloaded assets): helmet and goggles, vest with mag pouches, backpack and bedroll, gloves, boots, knee pads, a rifle with stock/mag/scope and a pistol. Team colour is on the sleeves plus a bright armband (ASH slate blue, RUST rust brown).

**Animated in code** (`player/soldier.gd`), from state every computer already has:
- legs step with real speed and direction (strafing while aiming looks right), running leans forward with the rifle across the chest
- aiming shoulders the gun and follows your look up/down
- crouch drops to one knee; reload reaches to the belt; heal brings both hands to the chest; weapon swap lowers the gun
- downed crawls on hands and knees; dead lies on the back

Only new network data: one small number (weapon + reload/heal/swap) sent when it changes.

**Hit areas still match:** new `tests/soldier_test` checks the head sits inside the head hit area in every pose, both facings (always within 5 cm). Downed players' body hit area now lies along the ground like the crawl. `-- --shots` saves the screenshots below.

![ASH](docs/soldiers_ash.png)
![RUST](docs/soldiers_rust.png)

**Found along the way:** the bot "walks across the map" check failed about 1 in 5 runs, on the old code too.

**Fixed (same day):** the bot was never stuck. Logging its path showed it crossing the map in ~8 s every time. Once within **6 m** of the enemy area it switches to searching random spots there (by design), but the test wanted it within **4 m**. Whether it passed depended on which search spot it rolled first: sometimes it walked away and paced around for 30 s. Now both use one constant (`BotBrain.ARRIVE_RADIUS`), and the test also checks the bot starts searching once it arrives. 10/10 runs pass, ~7.5 s each.

**Lesson:** a "stuck" bot in a log can be a bot doing exactly what you told it to; check the goal before blaming the pathfinding.

---

## Entry #10: Gemini's big update, finished and wired in 🧩
**2026-12-14**

Another AI (Gemini) added a lot at once, uncommitted: a second map (**Sluiceway**), six named weapons with loadouts, **smoke and frag grenades**, melee, pings, match stats, procedural **sound**, a **settings** system with ~30 options, shaders and better soldier materials, and smarter bots (cover with peeks, elevated spots). Most of it worked, but some was half-done:
- **Bots didn't compile** (two variables whose type Godot couldn't guess). Fixed; all 18 bot checks pass.
- **Bots found zero cover.** The cover filter asked the navigation map about spots before the map had loaded (every point came back 20 m away). Now it waits for the nav map first: Cinder Yard went from 0 to 473 cover spots, Sluiceway 364.
- **Sluiceway's pipe levee couldn't be climbed** from the side of its ramps (a 45 cm lip the nav mesh thought was walkable). Added low side walls so you walk up the ramp itself. All map checks pass.
- **None of the new stuff was reachable in the game:** no way to pick a map, a loadout or a setting, the scoreboard key did nothing, and the HUD **crashed** the moment you threw a grenade or meleed (its action label list stopped at "healing").

Built the missing pieces, controller-first (D-pad to move, ← → to change, ○ back):
- **Main menu:** Match setup (map with description, rounds to win, bots on/off, bot skill), **Loadout**, **Settings**.
- **Settings screen:** 4 tabs (Controls, Camera & HUD, Audio, Graphics), L1/R1 to switch. Crosshair style/colour, HUD size, hitmarkers, red-edge strength, hints and telemetry now actually change the HUD.
- **Loadout screen:** primary, sidearm, throwable, with each gun's numbers.
- **Pause menu:** Settings any time; Loadout in the lobby.
- **HUD:** grenade counter, **scoreboard** on hold (Tab / touchpad, which wasn't bound before), map name in the lobby, updated controls list. Solo always fills with bots even if "Bots: none" is picked.
- New `tests/ui_test` (24 checks): every menu builds, choices reach the game, scoreboard lists all 4 players, throw/melee no longer crash the HUD. It puts your real settings back afterwards.

![Main menu](docs/ui_main_menu.png)
![Loadout](docs/ui_loadout.png)
![Settings](docs/ui_settings_0.png)
![Scoreboard](docs/ui_scoreboard.png)

**Lesson:** "it compiles" isn't "it's done". A feature nobody can reach from the menu doesn't exist for the player, so check every new system has a door into it.

---

## Entry #11: Release 0.6.0 — Tactical HUD, Async Audio, Bugfixes & Full QA 🚀
**2026-12-16**

Reviewed everything from Entry #10, fixed the remaining real bugs, upgraded the HUD & menus from greybox to tactical polish, and verified every suite end-to-end:
- **Eliminated 23.6 s startup freeze:** optimized `AudioSynth` (`23.6 s → 7.7 s`) and split `Audio._ready()` into synchronous `bake_essential()` (`< 200 ms` UI/hitmarkers) + a background `Thread` for the combat/ambience banks.
- **Tactical HUD & Scoreboard:** wired directional damage arcs (`damage_cue`), 3D team ping markers + downed-teammate edge arrows, parabolic throw trajectory preview, dynamic spread/bloom/on-target/`muzzle_blocked` reticle, tiered hitmarker audio (`Audio.play_hitmarker(is_head, killed)`), procedural weapon silhouettes & cartridge pips for all 6 guns, holstered secondary strip, segmented HP + delayed damage trail + distinct downed bleed bar, teammate mini-card, spectator HUD with dead-vignette suppression, structured team-colored kill feed, match audio cues, and **Match MVP** accolades.
- **Menus, Practice Range & Soldier fixes:** added live orbiting 3D dusk backdrop to the main menu, focus-preserving LAN browser, weapon stat bars on `LoadoutPanel` + fixed `Settings.apply_all()` so lobby & Practice Range loadouts apply live (`H` refills gear in Practice Range), fixed solo `Net.leave("")` leak and added lobby/host/confirm controls to `PauseMenu`, and fixed swapped `Action.THROW` / `Action.MELEE` animations + shoulder silhouette in `Soldier`.
- **LAN RPC ordering fix:** sent `_rpc_hit_confirm` before flushing victim health (and coalesced multi-pellet shotgun hits into 1 health RPC per victim) and sent `respawn_at` before `health.reset()`, eliminating intermittent client hitmarker/respawn races in `net_test`.
- **New `tests/new_systems_test` (33 checks)** wired into CI covering all 6 weapons, shotgun shell reload + interrupt, SMG auto, Marksman 1-shot headshots, wood/concrete penetration, smoke blocking `BotBrain.can_see()`, frag cover occlusion, melee finish, supply drops, pings, damage cues, and match edge cases.
- **All 14 test runs pass (0 failures):** `movement_test`, `gunplay_test`, `match_test`, `map_test` (Cinder Yard + Sluiceway), `bot_test`, `soldier_test` (54), `audio_test` (15), `ui_test` (24), `new_systems_test` (33), `bot_match_test` (Cinder Yard + Sluiceway), 2-process `net_test` (2/2 runs), `bot_net_test` (host + client + solo), and `--selftest`. Tagged `v0.6.0`.
