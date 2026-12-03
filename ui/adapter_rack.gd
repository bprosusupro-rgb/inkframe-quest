extends VBoxContainer

const Style := preload("res://ui/studio_style.gd")

var preferences: ConfigFile
var entries: VBoxContainer
var paths: Array[String] = []
var locked := false
var enable_controls: Array[CheckButton] = []
var strength_controls: Array[HSlider] = []


func setup(config: ConfigFile) -> void:
	preferences = config
	add_theme_constant_override("separation", 8)
	entries = Style.stack(self, 9)


func populate(found_paths: Array[String]) -> void:
	paths = found_paths
	enable_controls.clear()
	strength_controls.clear()
	for child in entries.get_children():
		entries.remove_child(child)
		child.queue_free()
	if paths.is_empty():
		var hint := Style.label(entries, "Import an SDXL LoRA (.safetensors) or copy it to the loras folder over USB.", 15, Style.MUTED)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		return
	for path in paths:
		add_adapter_row(path)


func add_adapter_row(path: String) -> void:
	var card := Style.stack(Style.panel(entries, Style.FIELD, 12), 6)
	var header := Style.row(card, 6)
	var name_label := Style.label(header, path.get_file().get_basename().replace("_", " "), 16)
	name_label.tooltip_text = path.get_file()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var enabled := CheckButton.new()
	enabled.button_pressed = bool(saved(path).get("enabled", false))
	enabled.tooltip_text = "Enable " + path.get_file()
	header.add_child(enabled)
	var controls := Style.row(card, 8)
	Style.label(controls, "Strength", 14, Style.MUTED)
	var strength := HSlider.new()
	strength.min_value = 0.05
	strength.max_value = 1.5
	strength.step = 0.05
	strength.value = float(saved(path).get("strength", 0.75))
	strength.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strength.custom_minimum_size.y = 28
	controls.add_child(strength)
	var reading := Style.label(controls, "%.2f" % strength.value, 14)
	reading.custom_minimum_size.x = 40
	enabled.toggled.connect(func(active: bool):
		strength.editable = active and not locked
		update_setting(path, active, strength.value))
	strength.value_changed.connect(func(value: float):
		reading.text = "%.2f" % value
		update_setting(path, enabled.button_pressed, value))
	enabled.disabled = locked
	strength.editable = enabled.button_pressed and not locked
	enable_controls.append(enabled)
	strength_controls.append(strength)


func saved(path: String) -> Dictionary:
	return preferences.get_value("adapters", path.sha256_text(), {})


func update_setting(path: String, enabled: bool, strength: float) -> void:
	preferences.set_value("adapters", path.sha256_text(), {"enabled": enabled, "strength": strength})
	preferences.save("user://studio.cfg")


func active_adapters() -> Array[Dictionary]:
	var selected: Array[Dictionary] = []
	for path in paths:
		var choice := saved(path)
		if choice.get("enabled", false):
			selected.append({"path": ProjectSettings.globalize_path(path), "strength": choice.get("strength", 0.75)})
	return selected


func set_locked(value: bool) -> void:
	if locked == value:
		return
	locked = value
	for index in enable_controls.size():
		var enabled := enable_controls[index]
		enabled.disabled = locked
		strength_controls[index].editable = enabled.button_pressed and not locked
