# World Topography, Biomes & Asset Pipeline Report — Expedition Horizon

## Overview
Redesigned the planetary topography, biome geology shaders, spherical Cube-Sphere terrain/water streaming, MultiMesh ecological scattering, Cartographic Topographic Survey Radar (`M`), and low-poly 3D biome/rock asset pipeline on the `R = 3000.0m` (`WATER_LEVEL = 14.0m`) Cube-Sphere planet.

## Key Engineering & Visual Improvements

### 1. Planetary Geology & Hydrography ([biome_manager.gd](scripts/world/biome_manager.gd))
- **High-Relief Spherical Terrain**: Multi-octave domain-warped continental shelves, deep ocean basins (`Min H: -6.75m`), terraced arid sandstone canyon mesas, ridged Alpine mountain massifs (`Max H: 113.19m` safely below the `235.0m` cloud shell ceiling), and glacial ice shelves.
- **Winding Rivers & Landmarks**: Implemented `get_river_factor_3d()` carving continuous river valleys and estuaries (`6.0%` river coverage, `25.6%` oceans) plus quintic-flattened dry plazas for all 16 canonical `PLANET_LANDMARKS` and dry scenic valley spawn (`get_scenic_start_location()`).
- **Sub-Biome Diversity**: Added `get_sub_biome_name_3d()` resolving 14 distinct sub-biome regions across Emerald Rainforest, Amber Ridge Foothills, Mount Boreas High Pass, and Permafrost Glacial Expanse.

### 2. High-Resolution Spherical Streaming & Shaders
- **Cube-Sphere Resolution** ([terrain_chunk.gd](scripts/world/terrain_chunk.gd), [world_streamer.gd](scripts/world/world_streamer.gd)): Upgraded from coarse terrain quads to `16x16` chunks per face (`1536` sectors total) with `24` subdivisions (`0.000000m` edge seam gap verified across shared boundary vertices), chunk-local faceted `water_mesh_instance` overlays, recessed `GlobalOceanSphere`, and async `VegUpgradeWorkerTask` horizon loading/unloading.
- **Stylized Low-Poly Shaders**:
  - [terrain_biome.gdshader](assets/shaders/terrain_biome.gdshader): Flat-faceted polygon normals (`dFdy`/`dFdx`), smoothed biome geological cliff strata (`altitude * 0.30`), coastal beach sand transitions, riverbed mud darkening, alpine snowlines, and weather wetness.
  - [water.gdshader](assets/shaders/water.gdshader): Spherical radial Gerstner wave motion, crisp low-poly wave normals, shallow coastal turquoise gradients, and foam fringes.
  - [grass_wind.gdshader](assets/shaders/grass_wind.gdshader): Spherical radial wind displacement with per-biome color palettes.

### 3. Ecological Scattering & Landmark Ownership ([vegetation_spawner.gd](scripts/world/vegetation_spawner.gd))
- Resolved prior sparse/broken flora placement with a `26x26` jittered ecological scatter grid per chunk, exact barycentric chunk surface projection, upright spherical radial colliders (`CylinderShape3D` / `SphereShape3D`), tiered LOD shadow separation (`SHADOW_CASTING_SETTING_OFF` on ground flora `<= 110m`, shadows `ON` on canopy trees & ice spires `>= 270m`), and `_sanitize_scene_materials()` ensuring vertex-color albedo activation across low-poly rocks.
- Implemented `_project_dir_to_cube_face()` and `get_chunk_landmarks_spherical()` guaranteeing exact **1:1 chunk ownership** for all 16 `PLANET_LANDMARKS` across all 1,536 planetary chunks.

### 4. Topographic Survey Radar ([expedition_map.gd](scripts/ui/expedition_map.gd))
- Upgraded the `M`-key survey disc from a blank overlay to a cached `112x112` geodesic spherical `ImageTexture` displaying ocean bathymetry, blended biome terrain colors, NW hillshading, 10m/20m topographic elevation contour lines, coastlines, and river channels aligned 1:1 with landmark POIs and player heading.

### 5. 3D Biome & Geology Assets ([process_sketchfab_biomes.py](blender_scripts/process_sketchfab_biomes.py), [process_world_biome_assets.py](blender_scripts/process_world_biome_assets.py))
Downloaded, processed, normalized (`Base at Y=0`, `Metallic=0.0`, proper alpha-cutout vs opaque sorting), and reimported into `assets/models/` in Blender 5.2.1 LTS:
- **Authenticated Sketchfab Downloads** (fetched via local `sketchfabkey` token using [download_sketchfab_biomes.py](scratch/download_sketchfab_biomes.py) and normalized single-specimen in [process_sketchfab_biomes.py](blender_scripts/process_sketchfab_biomes.py)):
  - **Hero Landmarks & Structures**: `landmark_firewatch.glb` (Watch tower), `building_cabin.glb` (Wooden Log Cabin), `building_lodge.glb` (Snowy North American Chalet Cabin), `landmark_bridge.glb` (Stone Bridge, low-profile 14m arch span), `ruin_stone_arch.glb` (Arch), plus optimized `forest_riverbank_grove.glb` (`mikeW`).
  - **Biome Trees & Foliage**: `tree_pine_tall.glb` & `tree_pine_sketchfab.glb` (Pine Trees Pack T2/T1), `tree_deciduous_birch.glb` (Birch Trees Pack T1), `tree_palm.glb` & `tree_palm_bend.glb` (Low Poly Palms Pack Palms 1 & 4), `fern_bush.glb` (Low Poly Fern), `flora_forest_mushrooms.glb` (Low poly mushroom), `flower_meadow_cluster.glb` (Flowers pack 2 reclustered), `flora_desert_cactus.glb` (Cactus), `flora_cactus_cluster.glb` (Cactus Pack `cactus_5`).
  - **Geology & Glacier Formations**: `rock_canyon_sandstone.glb` (Low Poly Canyon/Desert Block), `rock_desert_spire.glb` (Low-poly White Sandstone), `rock_scree_boulder.glb` (Rock), `rock_mountain_cliff.glb` (Realistic Rocks `SM_LittleRock_04`), `ice_boulder.glb` (Iceberg), `glacier_crystal.glb` (Low poly Crystal).
- **Poly Haven CC0, Kenney Nature Kit CC0 & Procedural Complements**: `landmark_arch.glb`, `rock_desert_boulder.glb`, `rock_coastal_cliff.glb`, `rock_mossy.glb`, `ice_spire.glb`, `tree_jungle_giant.glb`, `tree_savanna_plateau.glb`, `tree_autumn_oak.glb`, `tree_pine_detailed.glb`, `tree_pine_round.glb`, `fallen_log.glb`, `tree_stump.glb`, `water_lily.glb`, `campfire_stones.glb`, `ruin_obelisk.glb`, `ruin_column.glb`, and `bush_jungle.glb`.
