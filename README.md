# Expedition Horizon

> **Status: Sandbox Stage (Open Source — Active Development)**
> Expedition Horizon is currently in its **sandbox stage**, with new world systems, gameplay mechanics, and polish updates coming soon! Anyone on **Windows, macOS, or Linux** can clone, run, explore, and contribute.

An atmospheric, open-world planetary driving, third-person exploration, and zombie survival sandbox built with **Godot 4.7 (Forward+)** and pure **GDScript**.

Drive classic V8 muscle cars across a seamless 3,000-meter spherical planet spanning tropical coastlines, amber canyon foothills, alpine mountains, and glacial ice expanses—then hop out on foot with parkour movement and a 6-weapon arsenal to fight off roaming infected hordes.

---

## 📸 Screenshots

| Muscle Car Exploration | Sunset Drift |
| :---: | :---: |
| ![1971 Pontiac Firebird Trans Am 455 in Emerald Rainforest](screenshots/gameplay_firebird_driving.png) | ![1969 Dodge Charger R/T drifting at sunset](screenshots/gameplay_charger_sunset.png) |

| On-Foot & Seamless Vehicle Entry | Topographic Survey Radar (`M`) |
| :---: | :---: |
| ![On-foot exploration beside muscle car](screenshots/gameplay_on_foot_exploration.png) | ![Planetary Topographic Survey Radar](screenshots/gameplay_survey_map.png) |

| Weapon Aiming (`AK-74`) | Explosive Combat (`RPG-7`) & Zombies |
| :---: | :---: |
| ![AK-74 aiming down sights](screenshots/gameplay_combat_ak74.png) | ![RPG-7 explosive combat against zombies](screenshots/gameplay_combat_rpg.png) |

| Destructible Terrain & RPG Cratering | Persistent Tire Tracks & Drift Marks |
| :---: | :---: |
| ![RPG-7 cratering and ballistic surface chips](screenshots/gameplay_destructible_crater.png) | ![Realistic Firebird tire tracks and drift scuffing](screenshots/gameplay_tire_tracks.png) |

| Inter-Biome Highway & Bridge Network | Survey Map with 13 Routes & Settlements |
| :---: | :---: |
| ![Inter-biome highway and bridge crossing](screenshots/gameplay_v002_highway_bridge.png) | ![Survey radar showing highways, cities, villages and camps](screenshots/gameplay_v002_road_network_map.png) |

| Multi-Block Biome Capital City (`Verdant Harbor`) | Villages with Neutral & Helper NPCs |
| :---: | :---: |
| ![Multi-block city skyline with avenues and parks](screenshots/gameplay_v002_city_skyline.png) | ![Village intersection with roaming NPCs](screenshots/gameplay_v002_village_npcs.png) |

| Pre-Fractured Blender Building Destruction | Biome Looter Camps & Raider Combat |
| :---: | :---: |
| ![Localized RPG wall breach exposing walkable interior](screenshots/gameplay_v002_building_breach.png) | ![Biome Looter Camp firefight in Emerald Rainforest](screenshots/gameplay_v002_looter_camp_combat.png) |

| Lush Deformable Grass & Multi-Day Trails (`v0.0.3`) | Autonomous Ecosystem Radar (`v0.0.3`) |
| :---: | :---: |
| ![Lush grass parting and persistent tire trails](screenshots/gameplay_v003_lush_grass_trails.png) | ![Survey radar showing autonomous weather fronts, herds and hordes](screenshots/gameplay_v003_ecosystem_map.png) |

| Mesh2Motion Wildlife & Bird Flocks (`v0.0.3`) | Sunbaked Sandy Desert & Pot-Free Cacti (`v0.0.3`) |
| :---: | :---: |
| ![Rigged deer/elk wildlife herd with soaring birds](screenshots/gameplay_v003_wildlife_herd.png) | ![Sandy dune desert biome with pot-free cacti](screenshots/gameplay_v003_desert_biome.png) |

| Alpine Granite & Glacial Seracs (`v0.0.3`) | Terrain-Following Crater-Free Landmarks (`v0.0.3`) |
| :---: | :---: |
| ![Snow-dusted glacial seracs and pale ice boulders](screenshots/gameplay_v003_glacier_seracs.png) | ![Atmospheric Scrubber Alpha sitting cleanly on terrain](screenshots/gameplay_v003_scrubber_no_crater.png) |

---

## 🚀 Quick Start (Windows, macOS & Linux)

### Option 1: Direct Standalone Executables (Recommended — No Godot Required)

Standalone self-contained executables are configured for **Windows (`x86_64`)**, **Linux (`x86_64`)**, and **macOS (`Universal` — Apple Silicon & Intel)** with all 3D models, audio banks, shaders, and scenes embedded.

Download the archive for your OS from **[GitHub Releases](https://github.com/Mrvab/expedition-horizon/releases)** (or export locally into `builds/` with `./build_executables.sh`):

| Platform | Direct Executable | Release Archive | Launch |
| :--- | :--- | :--- | :--- |
| **Windows (`x86_64`)** | `builds/windows/ExpeditionHorizon.exe` | `ExpeditionHorizon-Windows-x86_64.zip` | Double-click `ExpeditionHorizon.exe` |
| **Linux (`x86_64`)** | `builds/linux/ExpeditionHorizon.x86_64` | `ExpeditionHorizon-Linux-x86_64.tar.gz` | `chmod +x ExpeditionHorizon.x86_64 && ./ExpeditionHorizon.x86_64` |
| **macOS (`Universal`)** | `builds/macos/ExpeditionHorizon.app` | `ExpeditionHorizon-macOS-universal.zip` | Open the `.app` bundle *(right-click → **Open** on first launch if prompted by Gatekeeper for ad-hoc signed builds)* |

---

### Option 2: Run from Source (Contributors & Developers)

This repository is pure GDScript + cross-platform `.glb` / `.ogg` / `.gdshader` assets with **zero platform-specific engine binaries or hardcoded OS paths**.

#### Prerequisites
- **[Git](https://git-scm.com/)**
- **[Godot Engine 4.7 (Standard / GDScript edition)](https://godotengine.org/download)** — compatible with Windows, macOS, and Linux (Forward+ renderer).

#### 1. Clone the Repository
```bash
git clone https://github.com/Mrvab/expedition-horizon.git
cd expedition-horizon
```

#### 2. Run from Source

##### Linux / macOS
```bash
./run_game.sh
```
*(Fallback source launcher: finds `godot4`/`godot` on `PATH`, `/Applications/Godot.app` on macOS, or `$GODOT_BIN`, automatically imports assets on first launch, and starts the game.)*

##### Windows
Double-click **`run_game.bat`** in File Explorer, or run from Command Prompt / PowerShell:
```bat
run_game.bat
```
*(You can also install Godot via `winget install GodotEngine.GodotEngine`, place `godot.exe` in the repo root, or set `GODOT_BIN`.)*

##### Or via Godot Editor (Any OS)
1. Open **Godot 4.7** and click **Import**.
2. Select `project.godot` inside the cloned folder.
3. Let Godot finish the initial asset import (`.godot/`), then press **`F5`** to play!

#### 3. Export Direct Executables Locally
With Godot 4.7 export templates installed (`Editor → Manage Export Templates`), export all three OS builds into `builds/` (gitignored):
```bash
# Export direct executables into builds/linux/, builds/windows/, builds/macos/
./build_executables.sh

# Export + create release archives & SHA256SUMS.txt in builds/packages/
./build_executables.sh --package
```
Tagging a release (`git tag v0.0.3 && git push origin v0.0.3`) also triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) to build and publish all three OS packages automatically.

---

## 🌟 Sandbox Features

### 1. Continuous & Destructible 3,000m Spherical Cube-Sphere World
- **Seamless Cube-Sphere Planet (`R = 3000m`, `WATER_LEVEL = 14m`)**: 1,536 streamed sectors (`16x16` chunks per cube face) with background async chunk, sub-tile, and vegetation loading (`WorldStreamer`).
- **Destructible Terrain & Sparse `ZSTD` Persistence (`PlanetDestructionManager`)**:
  - **Adaptive `8x8` Multi-LOD Sub-Tiles**: Nearby macro chunks expand dynamically into `48x48` vertex grids (`~0.77m` resolution) with `128x128` RGBA8 `surface_mask` textures (`~0.29m/texel`) and power-of-2 neighbor edge stitching.
  - **Biome-Calibrated Ground Firmness**: Rocky mountain scree resists deformation while packed foothills soil, snow, and damp rainforest terrain respond realistically to RPG-7 craters, tire ruts/berms during drifting or wheelspin, sniper/bullet impacts, Fire Axe chops, and heavy landings.
  - **Geological Strata, Floodwater & Landmarks**: Deep sustained blasting exposes rock/basalt strata and `-68m` bedrock magma glow, triggers chunk floodwater below `WATER_LEVEL`, clears vegetation MultiMesh slots + colliders cleanly, and protects all 16 canonical landmark building pads.
  - **Incremental Disk Save & Planet Regeneration**: Saves sparse modified sectors incrementally as `ZSTD`-compressed `.bin` files + `meta.json` in `user://planet_save/`. Press **`G`** to restore the current planet seed or **`Shift+G`** to roll a brand-new procedural planet.
- **4 Blended Biomes**:
  - **Emerald Rainforest**: Tropical beaches, swaying palms, giant buttress trees, mushrooms, and winding rivers.
  - **Amber Ridge Foothills**: Terraced sandstone plateaus, desert cacti, succulents, and dry scrub.
  - **Mount Boreas High Pass**: Ridged alpine massifs, pine ridges, and mountain crags.
  - **Permafrost Glacial Expanse**: Frozen ice fields, crystal prisms, and glacial spires.
- **16 Canonical Planetary Landmarks (`v0.0.3` Terrain-Following)**: Including *Boreas Firewatch Lookout*, *Deep-Range Radar Observatory*, *Overgrown Step Pyramid Ruins*, *Crashed Bush Plane*, *Ancient Sandstone Arch*, *Hidden Pine Ridge Cabin*, *Alpine Summit Lodge*, *Atmospheric Scrubber Alpha*, *Exodus Ark Launch Cradle*, and more — dynamically elevated to match surrounding terrain rims (`max |target - rim| = 3.76m` on seed `42`, eliminating crater walls).
- **Planetary Topographic Survey Radar (`M`)**: Cached spherical elevation map displaying coastlines, river channels, biome terrain colors, elevation contours, GPS coordinates, and landmark discovery markers.

### 2. Multi-Block Cities, Villages & Inter-Biome Road Network (`v0.0.2`)
- **4 Biome Capital Cities & 8 Villages (`SettlementManager`, `SettlementLayout`)**: Distinct urban layouts (`CITY_GRID_RING`, `CITY_BOULEVARD_DISTRICTS`, `CITY_RADIAL_HUB`, `VILLAGE_ORGANIC_CLUSTER`) featuring multi-block avenues, crosswalks, parks, MultiMesh street furniture, and 140+ structures streamed dynamically within frame budgets.
- **Geodesic Inter-Biome Road Network (`RoadNetwork`)**: 13 slope-aware A* / Catmull-Rom routes (`2,941` segments, `5` water-crossing bridges, `105` roadside furniture clusters) connecting every city and village with paved driving traction and Survey Radar (`M`) polyline overlays.

### 3. Real-Time Building & Tree Destruction + Safe-House Fortification (`v0.0.2`)
- **Blender-to-Godot Pre-Fractured Buildings (`EnterableBuilding`, `DestructibleBuilding`)**: 23 validated enterable Sketchfab buildings with UV2 piece-id bitmasks, single-pass shaders, and per-piece `ConcavePolygonShape3D` colliders — enabling localized wall breaches into walkable lit interiors, cascading structural collapse into `rubble_sketchfab`, and incremental `ZSTD` partial-damage persistence.
- **Destructible Trees, Explosive Barrels & Pooled FX (`DestructionFXPool`, `WeaponFX`)**: RPG-7 and combat impacts fell MultiMesh trees (`spawn_fallen_tree`), trigger explosive red barrel chains, and recycle pooled rigid slabs and debris shards.
- **Safe-House Base-Building (`BaseBuildManager`, `[B]`)**: Snap doors, reinforced doors, window barricades, firing-port walls, stair ramps, spike barriers, beds (heal + advance to dawn), workbenches (repair + ammo refill), storage crates, and shadow-free lanterns onto building opening sockets.

### 4. Living World NPCs & Biome Looter Camps (`v0.0.2` / `v0.0.3`)
- **3 Mixamo-Retargeted Humanoid NPC Archetypes (`NPCManager`, `NPCCharacter`)**:
  - **Neutral Settlers**: Civilian men and women patrolling towns peacefully unless provoked (City `8C/6G`, Village `5C/3G` targets).
  - **Helper Peacekeepers**: Armed town guards with per-settlement tolerance (`AVOID_CONFLICT` warnings before turning hostile) and outgoing patrols/convoys.
  - **Hostile Looter Raiders**: Guard **16 Biome Looter Camps** (4 per biome with tents, watchtowers, campfires, barricades, and palisades, 5 raiders per camp) plus **20 autonomous roaming highway looter scout squads**, engaging players, neutrals, helpers, wildlife, and zombies on sight.

### 5. Autonomous Tier-0/1/2 Ecosystem, Wildlife & 60 FPS Governor (`v0.0.3`)
- **Planetary A-Life That Does Not Revolve Around the Player (`EcosystemSimulator`, `EcosystemSpatialHash`, `EcosystemPersistence`)**: A zero-node, O(1) spatial-hashed simulation ticks the entire 3,000m sphere autonomously — drifting weather fronts, **96 roaming zombie hordes**, **118 wildlife herds**, **24 bird flocks**, **20 roaming highway looter scouts**, **16 fortified looter camps**, and settlement patrols/convoys, even while the player stands still.
- **Mesh2Motion Wildlife & Zero-Skeleton GPU Proxies (`WildlifeManager`, `AnimalCharacter`, `EcosystemProxyRenderer`)**: 6 rigged mammal species (*Deer, Elk, Caribou, Boar, Wolf, Coyote*) plus soaring *Hawk* and *Tern* bird flocks (`bird_flap.gdshader` vertex flapping). Distant groups (`128–430m`) render as zero-skeleton faceted MultiMesh proxies; nearby groups (`≤145m`) hydrate strictly from existing Tier-0 groups at `1 actor/frame`.
- **Lush Deformable Grass & Persistent Multi-Day Trails (`LushGrassSystem`, `GrassTrailManager`, `grass_lush.gdshader`)**: Opaque curved tapered blade clumps (`12 tris` LOD0, `3 tris` LOD1, zero alpha discard for hardware Early-Z) with wind sway, live player/car parting, and sparse `ZSTD`-saved `128x128` directional trail maps that bend under tires/feet and regrow over in-game days (faster in rain).
- **Sunbaked Sand Desert & Asset Polish**: True moisture-driven sandy dunes with grass suppression (`desert_factor`), pot-free cacti, brightened weathered granite alpine rocks, low snow-dusted glacial seracs, shoreline-only coastal cliffs, and `455–465m` horizon-matched culling (eliminating pop-in).
- **60 FPS `PerformanceMonitor` FrameBudgetGovernor & VRAM Compression**: Calibrated for integrated laptop GPUs (**Intel Iris Xe 1366×768**: `59.3–61.2 FPS`, `p95 17.3–22.0ms`, `242–647` draw calls, `~283µs` sim step) via joint actor caps, shadow/animation LOD tiers, weather particle scaling, optional dynamic render scale (`0.85–1.0×`), and S3TC/ETC2 VRAM-compressed textures.

### 5. Three Curated V8 Muscle Cars
Cycle anytime with **`V`** and enter/exit with **`E`**:
1. **1971 Pontiac Firebird Trans Am 455** (`205 km/h` top speed)
2. **1969 Dodge Charger R/T** (`212 km/h` top speed)
3. **1967 Shelby GT500** (`218 km/h` top speed)

- **Vehicle Physics (`VehicleController`)**: Rate-limited Ackermann steering (`VehicleInput`), dynamic weight transfer, anti-roll bars, aerodynamic downforce/drag, multi-surface traction modulation, nitro boost (`Shift`), handbrake drifting (`Space`), and live telemetry diagnostics (`F3` / `` ` ``).

### 6. On-Foot Parkour, 6-Weapon Arsenal & Zombie Encounters
- **Third-Person Mechanic Character (`PlayerCharacter`)**: Seamless enter/exit (`E`), walking/running, variable-height & running jumps (`Space`), ground and air dashes (`Q`), slope-boosted slides & crouch (`Ctrl`), and water wading.
- **6-Weapon Combat System (`WeaponCatalog`, `WeaponFX`, `WeaponPoseModifier`)**:
  - `[1]` **Fire Axe** (melee cleave)
  - `[2]` **M1911 Pistol**
  - `[3]` **AK-74 Assault Rifle** (full-auto hitscan)
  - `[4]` **SPAS-12 Shotgun** (8-pellet spread)
  - `[5]` **L118A1 Sniper Rifle** (high-zoom circular scope overlay & one-shot lethal)
  - `[6]` **RPG-7 Rocket Launcher** (flying rocket + custom explosion fireball, shockwave ring, smoke puff & ground crack shaders)
  - `[0]` / `[X]` **Unarmed** (shove)
- **3 Streaming Zombie Archetypes (`ZombieManager`, `ZombieCharacter`)**:
  - **Infected Walker**, **Cyber Stalker (Runner)**, and **Hazmat Brute** with Mixamo animations, patrol/chase/attack AI, high-speed vehicle ramming, and player dash/combat knockdowns.

### 7. Dynamic Atmosphere, Cameras & Multi-Channel Audio
- **24-Hour Day/Night Cycle (`T`)**: Rayleigh/Mie planetary sky shader, sun/moon shadows, twinkling starfield, Milky Way, and 330 GPU-instanced low-poly clouds.
- **5 Dynamic Weather Presets (`Y`)**: *Clear & Sunny*, *Tropical Rainstorm* (with storm lightning & wet terrain), *Alpine Blizzard*, *Valley Inversion Fog*, and *Aurora Borealis*.
- **Multi-Mode Cameras (`C` / `P`)**: Dynamic Chase Camera (with RMB 360° orbit), Hood Camera, Cockpit Camera, and Scenic Drone Photo Mode (`P`).
- **Audio Engine & In-Car Radio (`N`)**: 7-band per-car V8 RPM engine crossfader, turbo/brake/tire/surface audio, per-shot pitch-randomized weapon banks, spatial zombie & footstep audio, and 3 procedural radio stations (*Horizon Chillout*, *Synthwave Ridge*, *Ambient Wilderness*).

---

## 🎮 Controls Reference

| Action | On Foot | In Vehicle |
| :--- | :--- | :--- |
| **Move / Drive & Steer** | `W` `A` `S` `D` or `Arrow Keys` | `W` `A` `S` `D` or `Arrow Keys` |
| **Enter / Exit Vehicle** | `E` (when near car) | `E` |
| **Switch Muscle Car** | `V` | `V` |
| **Jump / Handbrake** | `Spacebar` | `Spacebar` |
| **Sprint / Nitro Boost** | `Left Shift` | `Left Shift` |
| **Ground / Air Dash / Lock Door** | `Q` | — |
| **Safe-House Build Mode** | `B` (Click Place / `R` Rotate / Scroll Cycle) | — |
| **Slide / Crouch** | `Ctrl` | — |
| **Attack / Shoot** | `Left Click` or `F` | — |
| **Aim / Scope / Orbit Camera** | `Right Click` (Hold) or `Z` (Toggle) | `Right Click + Drag` (360° Orbit) |
| **Select Weapon** | `1`–`6` / `Mouse Wheel` (`0` or `X` Unarmed) | — |
| **Reload / Reset Vehicle** | `R` (Reload) | `R` (Recover Vehicle) |
| **Headlights** | — | `H` |
| **Camera View** | `C` | `C` (Chase / Hood / Cockpit) |
| **Drone Photo Mode** | `P` (`WASD`, `E`/`Q`, `Shift`, `Esc`) | `P` |
| **Topographic Survey Map** | `M` (`Esc` to close) | `M` (`Esc` to close) |
| **Radio / Weather / Time** | `N` / `Y` / `T` | `N` / `Y` / `T` |
| **Regenerate Planet** | `G` (Reset Seed) / `Shift+G` (New Seed) | `G` / `Shift+G` |
| **Telemetry Overlay** | `F3` or `` ` `` | `F3` or `` ` `` |

*(Gamepad triggers/sticks/buttons are also mapped in `project.godot` for driving and vehicle actions.)*

---

## 🧪 Running Automated Verification Suites

You can verify physics, world streaming, character locomotion, weapons, zombies, audio, and shaders headlessly on any OS with Godot 4.7:

```bash
# Ensure assets are imported once first if .godot/ does not exist yet
godot --headless --path . --import

# Run verification suites
godot --headless --path . -s res://scripts/test_muscle_cars.gd
godot --headless --path . -s res://scripts/test_driving_physics.gd
godot --headless --path . -s res://scripts/test_playable_character.gd
godot --headless --path . -s res://scripts/test_weapons_combat.gd
godot --headless --path . -s res://scripts/test_zombies.gd
godot --headless --path . -s res://scripts/test_audio_and_vfx_shaders.gd
godot --headless --path . -s res://scripts/test_world_topography_and_biomes.gd
godot --headless --path . -s res://scripts/test_destructible_planet.gd
godot --headless --path . -s res://scripts/test_sky_day_night_visuals.gd
godot --headless --path . -s res://scripts/test_road_network_and_cities.gd
godot --headless --path . -s res://scripts/test_settlements_and_destruction.gd
godot --headless --path . -s res://scripts/test_enterable_buildings_and_safehouse.gd
godot --headless --path . -s res://scripts/test_realtime_sketchfab_destruction.gd
godot --headless --path . -s res://scripts/test_npcs_and_camps.gd
godot --headless --path . -s res://scripts/test_autonomous_ecosystem.gd
godot --headless --path . -s res://scripts/test_grass_trails.gd
godot --headless --path . -s res://scripts/test_phase3_performance_culling.gd
godot --headless --path . -s res://scripts/test_phase4_asset_pipeline.gd
godot --headless --path . -s res://tools/road_auditor.gd
```

---

## 🗺️ Roadmap (Sandbox Stage -> Upcoming Updates)

Expedition Horizon is actively evolving from its current open-source **sandbox foundation**. Planned upcoming updates include:
- Additional vehicles, world regions, and interactive landmarks
- Deeper mission/objective loops & world interactions
- Combat balance, enemy variety, and performance optimizations
- Automated CI release builds & standalone cross-platform executables (`export_presets.cfg`, `build_executables.sh`, GitHub Releases)

Contributions, bug reports, and ideas are welcome via GitHub Issues & Pull Requests!

---

## 📜 License & Asset Attributions

- **Source Code & Project Scripts**: Licensed under the **[MIT License](LICENSE)**.
- **3D Models, Audio & Third-Party Shaders**: Distributed under their respective Creative Commons / MIT licenses (`CC0`, `CC-BY 3.0/4.0`, `MIT`). Full attributions are documented in:
  - [`ATTRIBUTION.md`](ATTRIBUTION.md)
  - [`assets/audio/CREDITS.md`](assets/audio/CREDITS.md)
  - [`assets/shaders/CREDITS.md`](assets/shaders/CREDITS.md)
  - [`assets/models/player/ATTRIBUTION.md`](assets/models/player/ATTRIBUTION.md)
  - [`assets/models/weapons/ATTRIBUTION.md`](assets/models/weapons/ATTRIBUTION.md)
  - [`assets/models/zombies/ATTRIBUTION.md`](assets/models/zombies/ATTRIBUTION.md)
  - [`assets/models/npcs/ATTRIBUTION.md`](assets/models/npcs/ATTRIBUTION.md)
  - [`assets/models/camps/ATTRIBUTION.md`](assets/models/camps/ATTRIBUTION.md)
  - [`assets/models/base_building/ATTRIBUTION.md`](assets/models/base_building/ATTRIBUTION.md)
  - [`assets/models/wildlife/ATTRIBUTION.md`](assets/models/wildlife/ATTRIBUTION.md)
  - [`SKETCHFAB_ASSETS_REPORT.md`](SKETCHFAB_ASSETS_REPORT.md)
