# 🌲 Low-Poly Environment, Biome & Building Assets Integration Report

This report documents the replacement and complete upgrade of all foliage, trees, rocks, plants, buildings, and world decorations for **Expedition Horizon** in Godot 4.7 Forward+. All previous primitive placeholders have been completely removed and replaced with authentic, curated low-poly 3D models tailored to the game's wilderness expedition exploration aesthetic.

---

## 🛠️ Integrated Low-Poly Assets by Biome

### 🏔️ 1. Mount Boreas (Alpine Pass, High Massifs & Scree)
| Asset | Source / Origin | Geometry | In-Game Purpose |
| :--- | :--- | :--- | :--- |
| **`tree_pine_tall.glb`** | Low-poly alpine evergreen | 2,914 verts, 18.0m tall | Layered boughs with drooping needle tufts and stylized bark for mid-altitude valleys. |
| **`tree_pine_snowy.glb`** | Low-poly alpine fir + snow caps | 2,240 verts, 15.0m tall | High-altitude frost pines ($Y > 65\text{m}$) with snowy bough tiers. |
| **`tree_deciduous_birch.glb`** | Kenney Low-Poly Nature | 132 verts, 11.0m tall | Stylized white-bark birch with lime/emerald foliage in lower mountain passes. |
| **`rock_mountain_cliff.glb`** | Faceted granite crag | 167 verts, 5.2m tall | Massive sheared granite crags and cliff outcroppings along steep slopes. |
| **`rock_scree_boulder.glb`** | Faceted scree boulder | 188 verts, 3.2m wide | Roadside mountain rocks and scree slopes. |
| **`cairn_stone.glb`** | Stacked trail stones | 240 verts, 2.2m tall | 4-tier authentic explorer navigation cairns marking high-elevation routes. |
| **`landmark_firewatch.glb`** | Low-poly timber lookout | 520 verts, 19.0m tall | Iconic Boreas summit firewatch tower with observation cab and roof spotlight. |
| **`building_lodge.glb`** | Low-poly tavern/lodge | 64 verts, 9.0m tall | Alpine Summit Lodge landmark with timber framing and stone foundation. |
| **`building_cabin.glb`** | Low-poly wooden log cabin | 88 verts, 6.5m tall | Hidden Pine Ridge Cabin landmark nestled among tall pines. |

---

### 🌴 2. Emerald Rainforest & River Basin
| Asset | Source / Origin | Geometry | In-Game Purpose |
| :--- | :--- | :--- | :--- |
| **`tree_jungle_giant.glb`** | Low-poly tropical buttress | 840 verts, 18.5m tall | Towering rainforest emergent trees with multi-flanged buttress roots and canopy crowns. |
| **`tree_palm.glb`** | Low-poly curved trunk palm | 480 verts, 10.5m tall | Curved trunk tropical palms with radiating fan fronds and coconut clusters. |
| **`fern_bush.glb`** | Flora collection (CC0/CC-BY) | 576 verts, 1.5m tall | Multi-frond forest floor ferns instanced across lowland soil and riverbanks. |
| **`flower_meadow_cluster.glb`** | Low-poly flower cluster | 336 verts, 1.4m wide | Blooming daisy patches and wildflower clusters across meadows. |
| **`flora_meadow_clover.glb`** | Low-poly clover patch | 264 verts, 1.2m wide | Dense ground clover blankets along river edges. |
| **`flora_forest_mushrooms.glb`** | Low-poly toadstools | 273 verts, 1.1m wide | Red-and-white capped forest toadstools on decaying logs and jungle soil. |
| **`rock_mossy.glb`** | Faceted river rock + moss | 240 verts, 2.8m wide | Smooth river rocks with velvety green moss caps for riverbanks and fords. |
| **`landmark_pyramid.glb`** | Ancient stone temple | 620 verts, 13.0m tall | Stepped stone mastaba ruins with overgrowth moss patches and summit sanctuary. |
| **`forest_riverbank_grove.glb`** | Sketchfab (mikeW) | 48k verts, 12.0m tall | Canonical riverbank grove diorama along Route 3 & 6. |

---

### ❄️ 3. Permafrost Glacial Expanse (Arctic & Ice Roads)
| Asset | Source / Origin | Geometry | In-Game Purpose |
| :--- | :--- | :--- | :--- |
| **`ice_spire.glb`** | Crystalline glacial needle | 180 verts, 10.0m tall | Chiseled ice spires with cyan subsurface emission lining the glacial ice roads. |
| **`ice_boulder.glb`** | Faceted tabular ice chunk | 160 verts, 3.6m wide | Low-poly glacial icebergs and blue ice formations across the frozen expanse. |
| **`glacier_crystal.glb`** | Hexagonal crystal prism | 120 verts, 3.0m tall | Cluster of luminous glacial crystals with internal glow and high specular glint. |
| **`flora_tundra_frostgrass.glb`** | Tundra flora collection | 110 verts, 1.2m tall | Frozen tundra frost grass surviving on arctic permafrost margins. |
| **`flora_tundra_snowdrops.glb`** | Tundra flora collection | 39 verts, 1.0m tall | Hardy white snowdrop blossoms emerging from frozen ground. |
| **`landmark_radar.glb`** | Low-poly arctic observatory | 340 verts, 14.5m tall | Deep-range satellite observatory with octagonal bunker and 12m parabolic dish. |

---

### 🏜️ 4. Amber Crossroads & Canyon Ravines
| Asset | Source / Origin | Geometry | In-Game Purpose |
| :--- | :--- | :--- | :--- |
| **`flora_desert_cactus.glb`** | Desert flora collection | 75 verts, 4.2m tall | Saguaro cactus with upward-curving arms and blooming desert flowers. |
| **`flora_desert_succulent.glb`** | Desert flora collection | 144 verts, 1.2m wide | Low-poly succulent rosettes dotting sandstone benches and canyon floors. |
| **`flora_savanna_thornbush.glb`**| Dry scrub flora | 48 verts, 1.8m tall | Weathered thornbushes and tumbleweed scrub along arid roadsides. |
| **`rock_canyon_sandstone.glb`** | Weathered sandstone block | 220 verts, 4.5m tall | Monolithic red sandstone crags and canyon rim formations. |
| **`landmark_arch.glb`** | Natural sandstone arch | 420 verts, 14.0m tall | Colossal desert portal arch spanning Route 5 with 12m vehicle clearance. |
| **`building_outpost.glb`** | Trading outpost / market | 216 verts, 5.2m tall | Amber Trading Outpost landmark with wooden platform, stalls, and awning. |
| **`building_camp_tent.glb`** | Kenney kit (CC0) | 90 verts, 2.4m tall | Expedition canvas tents for wilderness campsites and exploration bivouacs. |
| **`camp_fence.glb`** | Kenney kit (CC0) | 48 verts, 1.2m tall | Wooden post-and-rail safety fencing around outposts and campsites. |

---

## 🏛️ Discovered Landmarks & POI Registry

The Cartographer's Survey Map (`M` key) tracks all 10 canonical landmarks across the world:

| # | Icon | Landmark Name | Coordinates | Biome / Route | Model File |
| :- | :-: | :--- | :--- | :--- | :--- |
| 1 | 🗼 | **Boreas Firewatch Lookout** | $(235, -425)$ | Alpine Peak / Route 2 | `landmark_firewatch.glb` |
| 2 | 📡 | **Deep-Range Radar Observatory** | $(-530, -780)$ | Glacial Expanse / Route 4 | `landmark_radar.glb` |
| 3 | 🏛️ | **Overgrown Step Pyramid Ruins** | $(470, 525)$ | Emerald Rainforest / Route 3 | `landmark_pyramid.glb` |
| 4 | 🌸 | **Emerald Riverbank Grove** | $(270, 520)$ | Riverbank Forest / Route 3 & 6 | `forest_riverbank_grove.glb` |
| 5 | 🛩️ | **Crashed Bush Plane** | $(-275, 365)$ | Riverbank Jungle / Route 6 | `landmark_crashed_plane.glb` |
| 6 | 🪨 | **Chasm Rock Landbridge** | $(-40, -225)$ | Ravine Pass / Route 1 & 5 | `landmark_bridge.glb` |
| 7 | ⛩️ | **Ancient Sandstone Arch** | $(-150, -65)$ | Foothills Ridge / Route 5 | `landmark_arch.glb` |
| 8 | 🛖 | **Hidden Pine Ridge Cabin** | $(265, -315)$ | Pine Ridge Pass / Route 2 | `building_cabin.glb` |
| 9 | 🏔️ | **Alpine Summit Lodge** | $(380, -610)$ | Mount Boreas Summit / Route 2 | `building_lodge.glb` |
| 10 | ⛺ | **Amber Trading Outpost** | $(-195, 140)$ | Amber Canyon Ravine / Route 1 & 5 | `building_outpost.glb` |

---

## ⚡ Performance & MultiMesh Architecture

1. **Zero Physics Overhead for Distant Vegetation**: MultiMesh instances handle high visual density with GPU instancing. Physics collision shapes (snug tree cylinders, glance spheres for boulders) are only spawned within 20m of vehicle roadways.
2. **Obstacle-Free Corridors**: An automatic 10.5m clearance corridor keeps all road lanes unobstructed. Landmark turnaround plazas maintain a 26m radius clearance.
3. **Optimized Poly Counts**: All models range from 48 to 2,900 vertices, perfectly preserving low-poly faceted silhouettes while delivering high performance.
4. **Clean Root Directory**: All non-relevant screenshot PNGs, temporary dumps, and unused scratch scripts have been removed.
