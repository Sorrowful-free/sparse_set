class_name PGDECSDebuggerSchema
extends RefCounted


static func _sorted_keys(dictionary: Dictionary) -> Array:
	var keys: Array = dictionary.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
	return keys


static func _add_candidate(candidates: Dictionary, id: int, qualified_name: String) -> void:
	if not candidates.has(id):
		candidates[id] = []
	var names: Array = candidates[id]
	if not names.has(qualified_name):
		names.append(qualified_name)


## Collects integer constants, including named nested enum dictionaries,
## as id -> Array[qualified_name].
static func collect_constant_candidates(
	constant_map: Dictionary, prefix: String = "", out_candidates: Dictionary = {}
) -> Dictionary:
	for key_variant in _sorted_keys(constant_map):
		var key: String = str(key_variant)
		var value: Variant = constant_map[key_variant]
		var qualified_name: String = key if prefix.is_empty() else "%s.%s" % [prefix, key]
		if value is int:
			_add_candidate(out_candidates, int(value), qualified_name)
		elif value is Dictionary:
			collect_constant_candidates(value, qualified_name, out_candidates)
	return out_candidates


static func _name_sort_less(a: String, b: String) -> bool:
	if a.length() != b.length():
		return a.length() < b.length()
	return a < b


## Picks one deterministic name per id. Ambiguity is resolved by shortest, then lexicographic name.
static func choose_names(candidates: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for id_variant in candidates.keys():
		var names: Array = (candidates[id_variant] as Array).duplicate()
		names.sort_custom(func(a: Variant, b: Variant) -> bool: return _name_sort_less(str(a), str(b)))
		if not names.is_empty():
			result[int(id_variant)] = str(names[0])
	return result


static func merge_missing_candidates(base: Dictionary, extra: Dictionary) -> Dictionary:
	var merged: Dictionary = base.duplicate(true)
	for id_variant in extra.keys():
		if merged.has(id_variant):
			continue
		merged[id_variant] = (extra[id_variant] as Array).duplicate()
	return merged


## Lazy scan of globally registered script classes. When wanted_ids is non-empty,
## only those ids are collected and scanning stops once all of them are resolved.
static func scan_global_class_constant_candidates(wanted_ids: Array = []) -> Dictionary:
	var result: Dictionary = {}
	var wanted: Dictionary[int, bool] = {}
	for id_variant in wanted_ids:
		wanted[int(id_variant)] = true
	var entries: Array = ProjectSettings.get_global_class_list()
	entries.sort_custom(func(a: Variant, b: Variant) -> bool:
		return str((a as Dictionary).get("path", "")) < str((b as Dictionary).get("path", ""))
	)
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		var path: String = str(entry.get("path", ""))
		if path.is_empty() or not path.ends_with(".gd"):
			continue
		var script: Script = load(path) as Script
		if script == null:
			continue
		var script_candidates: Dictionary = collect_constant_candidates(script.get_script_constant_map())
		for id_variant in script_candidates.keys():
			var id: int = int(id_variant)
			if result.has(id):
				continue
			if not wanted.is_empty() and not wanted.has(id):
				continue
			result[id] = script_candidates[id_variant]
		if not wanted.is_empty():
			var all_resolved: bool = true
			for wanted_id in wanted.keys():
				if not result.has(wanted_id):
					all_resolved = false
					break
			if all_resolved:
				break
	return result


static func fallback_name(id: int, kind: String) -> String:
	return "%s %d" % [kind, id]


## Resolves component/tag numeric ids to human names.
## Registry strategy constants win over the global class scan.
static func resolve_names_for_ids(
	registry_strategy: ECSComponentRegistryStrategy, ids: Array
) -> Dictionary:
	var candidates: Dictionary = {}
	if registry_strategy != null:
		var registry_script: Script = registry_strategy.get_script() as Script
		if registry_script != null:
			candidates = collect_constant_candidates(registry_script.get_script_constant_map())
	var unresolved_ids: Array[int] = []
	for id_variant in ids:
		var id: int = int(id_variant)
		if not candidates.has(id) and not unresolved_ids.has(id):
			unresolved_ids.append(id)
	if not unresolved_ids.is_empty():
		var scanned: Dictionary = scan_global_class_constant_candidates(unresolved_ids)
		candidates = merge_missing_candidates(candidates, scanned)
	return choose_names(candidates)


static func display_name_for_id(names: Dictionary, id: int, kind: String) -> String:
	if names.has(id):
		return str(names[id])
	return fallback_name(id, kind)


## Programmatic enum lookup; no hand-maintained storage type table.
static func component_type_name(type_value: int) -> String:
	for key_variant in ECSComponent.Type.keys():
		if int(ECSComponent.Type[key_variant]) == type_value:
			return str(key_variant)
	return "UNKNOWN(%d)" % type_value
