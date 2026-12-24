class_name EcosystemPersistence
extends RefCounted

## EcosystemPersistence
## Thread-safe ZSTD-compressed persistence for the Tier-0 autonomous ecosystem state.
## Stores weather fronts, settlement stats/garrisons, looter camps, roaming groups,
## and recent world event log in user://planet_save/ecosystem.bin.

const FORMAT_VERSION: int = 1
const SAVE_FILENAME: String = "ecosystem.bin"

var save_dir: String = "user://planet_save"
var persistence_enabled: bool = true
var _save_task_id: int = -1
var _mutex: Mutex = Mutex.new()

func _init(p_save_dir: String = "user://planet_save", p_enabled: bool = true) -> void:
	save_dir = p_save_dir
	persistence_enabled = p_enabled

func _get_save_path() -> String:
	return save_dir.path_join(SAVE_FILENAME)

func wait_pending_save() -> void:
	if _save_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1

func save_async(sim: RefCounted) -> void:
	if not persistence_enabled or sim == null:
		return
	if _save_task_id >= 0 and WorkerThreadPool.is_task_completed(_save_task_id):
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1
	if _save_task_id >= 0:
		return
	var payload: Dictionary = sim.serialize_state()
	payload["format_version"] = FORMAT_VERSION
	var path: String = _get_save_path()
	var dir_path: String = save_dir
	_save_task_id = WorkerThreadPool.add_task(func():
		_write_payload(dir_path, path, payload)
	)

func save_sync(sim: RefCounted) -> bool:
	if not persistence_enabled or sim == null:
		return false
	wait_pending_save()
	var payload: Dictionary = sim.serialize_state()
	payload["format_version"] = FORMAT_VERSION
	return _write_payload(save_dir, _get_save_path(), payload)

func load_into(sim: RefCounted, expected_seed: int) -> bool:
	if not persistence_enabled or sim == null:
		return false
	wait_pending_save()
	var path: String = _get_save_path()
	if not FileAccess.file_exists(path):
		return false
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var raw_len: int = f.get_32()
	var comp_len: int = f.get_32()
	if raw_len <= 0 or raw_len > 32 * 1024 * 1024 or comp_len <= 0:
		f.close()
		return false
	var comp_bytes: PackedByteArray = f.get_buffer(comp_len)
	f.close()
	var raw_bytes: PackedByteArray = comp_bytes.decompress(raw_len, FileAccess.COMPRESSION_ZSTD)
	if raw_bytes.size() != raw_len:
		return false
	var decoded = bytes_to_var(raw_bytes)
	if not (decoded is Dictionary):
		return false
	var d: Dictionary = decoded
	if int(d.get("format_version", -1)) != FORMAT_VERSION:
		return false
	if int(d.get("world_seed", -999999)) != expected_seed:
		return false
	var ok: bool = sim.deserialize_state(d)
	if ok and sim.has_method("upgrade_density_if_needed"):
		sim.upgrade_density_if_needed()
	return ok

func delete_save() -> void:
	wait_pending_save()
	var path: String = _get_save_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _write_payload(dir_path: String, path: String, payload: Dictionary) -> bool:
	_mutex.lock()
	var abs_dir: String = ProjectSettings.globalize_path(dir_path)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	var raw_bytes: PackedByteArray = var_to_bytes(payload)
	var comp_bytes: PackedByteArray = raw_bytes.compress(FileAccess.COMPRESSION_ZSTD)
	var tmp_path: String = path + ".tmp"
	var f: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		_mutex.unlock()
		return false
	f.store_32(raw_bytes.size())
	f.store_32(comp_bytes.size())
	f.store_buffer(comp_bytes)
	f.flush()
	f.close()
	var abs_tmp: String = ProjectSettings.globalize_path(tmp_path)
	var abs_dst: String = ProjectSettings.globalize_path(path)
	var err: int = DirAccess.rename_absolute(abs_tmp, abs_dst)
	if err != OK:
		var old_abs := abs_dst
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(old_abs)
		err = DirAccess.rename_absolute(abs_tmp, abs_dst)
	_mutex.unlock()
	return err == OK
