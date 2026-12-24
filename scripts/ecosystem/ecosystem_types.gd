class_name EcosystemTypes
extends RefCounted

## EcosystemTypes
## Shared enums, biome carrying-capacity tables, faction compatibility rules,
## and species stats for the data-only Tier-0 global A-Life simulator.

enum Faction {
	WILDLIFE_HERBIVORE = 0,
	WILDLIFE_PREDATOR = 1,
	WILDLIFE_BIRD = 2,
	ZOMBIE = 3,
	SETTLEMENT = 4,
	LOOTER = 5,
}

enum GroupIntent {
	IDLE = 0,
	GRAZE = 1,
	DRINK = 2,
	MIGRATE = 3,
	PATROL = 4,
	TRADE = 5,
	SCAVENGE = 6,
	RAID = 7,
	SIEGE = 8,
	HUNT = 9,
	FLEE = 10,
	SHELTER = 11,
	RETURN_HOME = 12,
	RECOVER = 13,
}

enum WeatherCellType {
	CLEAR = 0,
	RAINSTORM = 1,
	BLIZZARD = 2,
	FOG_BANK = 3,
	AURORA_BAND = 4,
}

enum SpeciesId {
	DEER = 0,
	ELK = 1,
	CARIBOU = 2,
	BOAR = 3,
	WOLF = 4,
	COYOTE = 5,
	BIRD_HAWK = 6,
	BIRD_TERN = 7,
}

const SPECIES_CONFIG: Dictionary = {
	SpeciesId.DEER: {
		"key": "deer",
		"name": "Forest Deer",
		"faction": Faction.WILDLIFE_HERBIVORE,
		"model_path": "res://assets/models/wildlife/animal_deer.glb",
		"rig": "horse",
		"max_hp": 65.0,
		"walk_speed": 2.4,
		"run_speed": 8.6,
		"attack_damage": 6.0,
		"attack_range": 1.6,
		"sense_radius": 32.0,
		"herd_min": 3,
		"herd_max": 5,
		"capsule_r": 0.42,
		"capsule_h": 1.35,
		"proxy_scale": Vector3(0.75, 1.15, 1.65),
		"proxy_color": Color(0.64, 0.46, 0.28),
		"biomes": [0, 1], # Jungle, Foothills
	},
	SpeciesId.ELK: {
		"key": "elk",
		"name": "Alpine Elk",
		"faction": Faction.WILDLIFE_HERBIVORE,
		"model_path": "res://assets/models/wildlife/animal_elk.glb",
		"rig": "horse",
		"max_hp": 105.0,
		"walk_speed": 2.2,
		"run_speed": 7.8,
		"attack_damage": 12.0,
		"attack_range": 1.85,
		"sense_radius": 36.0,
		"herd_min": 2,
		"herd_max": 4,
		"capsule_r": 0.50,
		"capsule_h": 1.65,
		"proxy_scale": Vector3(0.88, 1.45, 2.0),
		"proxy_color": Color(0.52, 0.36, 0.24),
		"biomes": [2], # Mountain
	},
	SpeciesId.CARIBOU: {
		"key": "caribou",
		"name": "Tundra Caribou",
		"faction": Faction.WILDLIFE_HERBIVORE,
		"model_path": "res://assets/models/wildlife/animal_caribou.glb",
		"rig": "horse",
		"max_hp": 90.0,
		"walk_speed": 2.3,
		"run_speed": 7.5,
		"attack_damage": 10.0,
		"attack_range": 1.75,
		"sense_radius": 34.0,
		"herd_min": 3,
		"herd_max": 5,
		"capsule_r": 0.48,
		"capsule_h": 1.50,
		"proxy_scale": Vector3(0.82, 1.32, 1.85),
		"proxy_color": Color(0.76, 0.72, 0.66),
		"biomes": [3], # Glacier
	},
	SpeciesId.BOAR: {
		"key": "boar",
		"name": "Wild Boar",
		"faction": Faction.WILDLIFE_HERBIVORE,
		"model_path": "res://assets/models/wildlife/animal_boar.glb",
		"rig": "fox",
		"max_hp": 80.0,
		"walk_speed": 2.1,
		"run_speed": 6.8,
		"attack_damage": 13.0,
		"attack_range": 1.6,
		"sense_radius": 24.0,
		"herd_min": 2,
		"herd_max": 4,
		"capsule_r": 0.40,
		"capsule_h": 0.95,
		"proxy_scale": Vector3(0.68, 0.80, 1.30),
		"proxy_color": Color(0.36, 0.27, 0.21),
		"biomes": [0, 1], # Jungle, Foothills
	},
	SpeciesId.WOLF: {
		"key": "wolf",
		"name": "Timber Wolf",
		"faction": Faction.WILDLIFE_PREDATOR,
		"model_path": "res://assets/models/wildlife/animal_wolf.glb",
		"rig": "fox",
		"max_hp": 85.0,
		"walk_speed": 2.6,
		"run_speed": 8.8,
		"attack_damage": 16.0,
		"attack_range": 1.75,
		"sense_radius": 44.0,
		"herd_min": 2,
		"herd_max": 3,
		"capsule_r": 0.36,
		"capsule_h": 1.05,
		"proxy_scale": Vector3(0.55, 0.88, 1.45),
		"proxy_color": Color(0.38, 0.40, 0.44),
		"biomes": [2, 3], # Mountain, Glacier
	},
	SpeciesId.COYOTE: {
		"key": "coyote",
		"name": "Canyon Fox",
		"faction": Faction.WILDLIFE_PREDATOR,
		"model_path": "res://assets/models/wildlife/animal_coyote.glb",
		"rig": "fox",
		"max_hp": 60.0,
		"walk_speed": 2.8,
		"run_speed": 9.2,
		"attack_damage": 11.0,
		"attack_range": 1.60,
		"sense_radius": 42.0,
		"herd_min": 1,
		"herd_max": 3,
		"capsule_r": 0.32,
		"capsule_h": 0.88,
		"proxy_scale": Vector3(0.45, 0.72, 1.25),
		"proxy_color": Color(0.76, 0.42, 0.20),
		"biomes": [0, 1], # Jungle, Foothills
	},
	SpeciesId.BIRD_HAWK: {
		"key": "bird_hawk",
		"name": "Canyon Hawk",
		"faction": Faction.WILDLIFE_BIRD,
		"model_path": "res://assets/models/wildlife/animal_bird_hawk.glb",
		"rig": "bird",
		"max_hp": 25.0,
		"walk_speed": 8.5,
		"run_speed": 14.0,
		"attack_damage": 0.0,
		"attack_range": 0.0,
		"sense_radius": 0.0,
		"herd_min": 5,
		"herd_max": 8,
		"capsule_r": 0.25,
		"capsule_h": 0.50,
		"proxy_scale": Vector3(1.15, 0.5, 0.9),
		"proxy_color": Color(0.35, 0.26, 0.20),
		"biomes": [0, 1, 2],
	},
	SpeciesId.BIRD_TERN: {
		"key": "bird_tern",
		"name": "Arctic Tern",
		"faction": Faction.WILDLIFE_BIRD,
		"model_path": "res://assets/models/wildlife/animal_bird_tern.glb",
		"rig": "bird",
		"max_hp": 20.0,
		"walk_speed": 9.5,
		"run_speed": 15.0,
		"attack_damage": 0.0,
		"attack_range": 0.0,
		"sense_radius": 0.0,
		"herd_min": 6,
		"herd_max": 9,
		"capsule_r": 0.22,
		"capsule_h": 0.45,
		"proxy_scale": Vector3(1.0, 0.45, 0.8),
		"proxy_color": Color(0.90, 0.93, 0.97),
		"biomes": [2, 3],
	},
}

const WEATHER_CELL_NAMES: Dictionary = {
	WeatherCellType.CLEAR: "Clear High-Pressure",
	WeatherCellType.RAINSTORM: "Tropical Rainstorm",
	WeatherCellType.BLIZZARD: "Alpine Blizzard",
	WeatherCellType.FOG_BANK: "Valley Inversion Fog",
	WeatherCellType.AURORA_BAND: "Aurora Borealis",
}

const INTENT_NAMES: Dictionary = {
	GroupIntent.IDLE: "Idle",
	GroupIntent.GRAZE: "Grazing",
	GroupIntent.DRINK: "Drinking",
	GroupIntent.MIGRATE: "Migrating",
	GroupIntent.PATROL: "Patrolling",
	GroupIntent.TRADE: "Trade Convoy",
	GroupIntent.SCAVENGE: "Scavenging",
	GroupIntent.RAID: "Raiding",
	GroupIntent.SIEGE: "Sieging",
	GroupIntent.HUNT: "Hunting",
	GroupIntent.FLEE: "Fleeing",
	GroupIntent.SHELTER: "Sheltering",
	GroupIntent.RETURN_HOME: "Returning",
	GroupIntent.RECOVER: "Recovering",
}

static func are_factions_hostile(fa: int, fb: int) -> bool:
	if fa == fb:
		return false
	if fa == Faction.WILDLIFE_BIRD or fb == Faction.WILDLIFE_BIRD:
		return false
	if fa == Faction.ZOMBIE or fb == Faction.ZOMBIE:
		return true
	if fa == Faction.LOOTER and (fb == Faction.SETTLEMENT or fb == Faction.WILDLIFE_HERBIVORE or fb == Faction.WILDLIFE_PREDATOR):
		return true
	if fb == Faction.LOOTER and (fa == Faction.SETTLEMENT or fa == Faction.WILDLIFE_HERBIVORE or fa == Faction.WILDLIFE_PREDATOR):
		return true
	if fa == Faction.WILDLIFE_PREDATOR and fb == Faction.WILDLIFE_HERBIVORE:
		return true
	if fb == Faction.WILDLIFE_PREDATOR and fa == Faction.WILDLIFE_HERBIVORE:
		return true
	return false

static func weather_cell_to_legacy_type(cell_type: int) -> int:
	match cell_type:
		WeatherCellType.RAINSTORM: return 1
		WeatherCellType.BLIZZARD: return 2
		WeatherCellType.FOG_BANK: return 3
		WeatherCellType.AURORA_BAND: return 4
		_: return 0

static func legacy_type_to_weather_cell(w_type: int) -> int:
	match w_type:
		1: return WeatherCellType.RAINSTORM
		2: return WeatherCellType.BLIZZARD
		3: return WeatherCellType.FOG_BANK
		4: return WeatherCellType.AURORA_BAND
		_: return WeatherCellType.CLEAR
