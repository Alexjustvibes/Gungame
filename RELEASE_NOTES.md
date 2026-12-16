**Gungame**: a gritty, slow, scarce-ammo 2v2 third-person shooter for your home network. You and a friend vs bots, or solo vs bots.

## 0.6.1
- **Fixed weapon switching (mouse wheel & `1`/`2`):** latched one-shot gameplay inputs in `_unhandled_input()` so scrolling the mouse wheel (and fast `1`/`2`, reload, crouch, shoulder-swap, ping, melee, and throw-release taps) never gets dropped between 60 Hz physics ticks. Updated HUD prompt to `1 / 2 / Wheel`.
- **Fixed loadout weapons in matches:** added `Player.set_loadout()` so your chosen Primary, Sidearm, and Throwable from Main Menu or Lobby Pause Menu actually equip on spawn and on live lobby changes.

## 0.6.0
- **New map: Sluiceway.** A concrete canal lock at dawn with a raised pipe levee, a sluice gate in the middle, and a pump house — alongside a full visual overhaul of **Cinder Yard** and the **Practice Range**. The host picks the map on the main menu (**Match setup**), plus rounds to win (3–6), bots on/off, and bot skill.
- **Loadouts (6 weapons + throwables):** pick a primary (Drover Carbine, Barrow Pump shotgun with interruptible shell-by-shell reload, Kestrel 9mm full-auto SMG, or Vesper .308 marksman rifle), a sidearm (Tally Pistol or Anvil .357 revolver), and a throwable (Smoke or Frag). Available on the main menu, in the lobby pause menu, and live in the **Practice Range** (press **H** to refill ammo & gear).
- **Tactical gear & ballistics:** hold **G / R1** for a live throw trajectory preview (Smoke blocks sightlines & bots for 9 s; Frag explodes after ~2 s with cover occlusion), **V / ✕** melee bash, **Z / middle mouse / L1** 3D team pings, selective thin wood/metal cover penetration, and death supply drops.
- **Tactical HUD & menus:** live orbiting 3D dusk main menu backdrop, directional damage arcs, dynamic physics reticle with on-target tint & cover-obstruction cue, weapon cards with silhouettes & cartridge pips, segmented vitals/bleedout & teammate cards, spectator bar, team-colored kill feed, **Tab / touchpad** scoreboard with **Match MVP**, and pause-menu controls (Switch team, Host End match, Leave confirmation).
- **Procedural spatial audio:** 9-bus 44.1 kHz synth engine (distinct per-weapon gunshots, indoor/outdoor reverb, wall-slap echoes, surface footsteps, shell clinks, low-HP heartbeat/breathing, tiered hitmarkers) baked asynchronously on a background thread for instant startup.
- **Settings** (main menu or pause menu): sensitivity, invert look, hold or toggle for aim / crouch / sprint, FOV, crosshair style and colour, HUD size, volumes, and graphics. Saved between games.
- **Smarter bots & smoother LAN:** elevated cover peeking, flanking, pistol CQB swaps, smoke/frag awareness, plus reliable LAN hitmarker/respawn RPC ordering and late-join sync.

## 0.5.2
- **Real soldiers instead of capsules:** helmet, vest, backpack, a proper rifle and pistol, and team colours on the sleeves and armband (ASH slate blue, RUST rust brown).
- **Animated:** walking and running follow your movement, aiming raises the gun to your shoulder, plus crouching, reloading, healing, crawling when downed, and falling when dead. Your friend sees the same on her screen.
- **Play vs bots (solo)** starts the match by itself.
- The lobby says it: **bots wait there until the host starts the match** (hold Enter / D-pad →).

## Download
- **Windows:** `Gungame-…-windows.zip`. Unzip it and run `Gungame.exe`.
- **Mac** (Apple Silicon or Intel, macOS 11+): `Gungame-…-mac.zip`. Unzip it and drag **Gungame** into **Applications**.

## First launch
**Mac:** the app isn't from the App Store, so macOS blocks it the first time.
1. Open Gungame once. When macOS says it can't verify the app, click **Done**.
2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Gungame. Confirm.
3. When it asks to **find devices on your local network**, click **Allow** (this is how it finds the host).
- On older macOS you can instead **right-click the app → Open → Open**.
- If it still won't open, run this in Terminal: `xattr -dr com.apple.quarantine /Applications/Gungame.app`
- **PS5 controller:** pair it in Bluetooth settings (hold **PS + Create** until the light flashes) or plug in USB **before** starting the game.

**Windows:**
1. If **"Windows protected your PC"** appears, click **More info → Run anyway**.
2. When Windows Firewall asks, tick **Private networks** and click **Allow**.
3. Your Wi‑Fi must be set to **Private**: Settings → Network & internet → Wi‑Fi → your network → **Private network**.

## Playing together
1. Both computers on the **same Wi‑Fi**.
2. One person clicks **Host LAN game**. The other waits on the main menu: the game appears under **Games on your network**.
3. Not showing up? On the host's menu, read **This computer: 192.168.x.x**, then type that into **Join IP** on the other computer.
4. In the lobby, the host **holds Enter / D-pad →** to start. Bots fill the empty seats and **stand still until the match starts**.

**Controller:** L2 aim · R2 fire · □ reload · R1 throw (hold, release) · ✕ melee · L1 ping · △ hold to revive/finish · ○ crouch · L3 sprint · R3 swap shoulder · D-pad ↑ switch weapon · D-pad ↓ hold to heal · touchpad hold for scoreboard · D-pad ← switch team (lobby) · Options for menu, loadout and settings.
**In menus:** D-pad / left stick to move, ← → to change a choice, ✕ to press, ○ to go back, L1 / R1 to switch settings tabs.
