extends Control

const ICON := preload("res://icon.svg")
const CONFIG := "user://studio.cfg"
const GALLERY := "user://images"
const MODEL_DIR := "user://models"
const SIZE_PRESETS := [Vector2i(384, 384), Vector2i(384, 512), Vector2i(512, 384), Vector2i(512, 512)]
const COMPONENTS := {
	"clip_l_path": "clip_l.safetensors", "clip_g_path": "clip_g.safetensors",
	"vae_path": "sdxl_vae.safetensors",
}
const INK := Color("#f3f0ff")
const MUTED := Color("#acabc6")
const ACCENT := Color("#c3b4ff")
const BORDER := Color("#3c3558")
const PANEL := Color("#171629")

var config := ConfigFile.new()
var busy := false
var worker: Thread
var engine: Object
var external_models := ""
var model_paths: Array[String] = []
var working_seed := 0
var working_dimensions := Vector2i.ZERO
var working_steps := 0
var started_at := 0
var mode := ""
var cancelling := false
var prompt_box: TextEdit
var negative_box: TextEdit
var seed_field: LineEdit
var import_button: Button
var refresh_button: Button
var cancel_button: Button
var generate_button: Button
var previous_button: Button
var next_button: Button
var model_picker: OptionButton
var shape_picker: OptionButton
var steps_control: SpinBox
var guidance_control: SpinBox
var status: Label
var image_note: Label
var image_preview: TextureRect
var empty_preview: VBoxContainer
var gallery_paths: Array[String] = []
var gallery_index := -1


func _ready() -> void:
	theme = studio_theme()
	build_interface()
	config.load(CONFIG)
	DirAccess.make_dir_recursive_absolute(GALLERY)
	DirAccess.make_dir_recursive_absolute(MODEL_DIR)
	external_models = get_external_model_directory()
	if ClassDB.class_exists("InkframeEngine"):
		engine = ClassDB.instantiate("InkframeEngine")
	read_gallery()
	refresh_models()
	set_process(false)


func _exit_tree() -> void:
	if worker != null and worker.is_started():
		if mode == "render":
			engine.cancel()
		worker.wait_to_finish()


func get_external_model_directory() -> String:
	if not Engine.has_singleton("AndroidRuntime"):
		return ""
	var runtime := Engine.get_singleton("AndroidRuntime")
	var context: Variant = runtime.getApplicationContext()
	if context == null:
		return ""
	var files: Variant = context.getExternalFilesDir("models")
	if files == null:
		return ""
	return str(files.getAbsolutePath())


func build_interface() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	add_child(margin)
	var shell := stack(margin, 14)
	var header := row(shell, 12)
	var logo := TextureRect.new()
	logo.texture = ICON
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(48, 48)
	header.add_child(logo)
	var brand := stack(header, 0)
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label(brand, "Inkframe", 28)
	label(brand, "Offline SDXL", 14, MUTED)
	refresh_button = button(header, "Scan for models")
	refresh_button.pressed.connect(refresh_models)
	import_button = button(header, "Import GGUF")
	import_button.pressed.connect(open_model_picker)

	var content := row(shell, 14)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var controls_panel := panel(content, PANEL)
	controls_panel.custom_minimum_size.x = 390
	var form_scroll := ScrollContainer.new()
	form_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	controls_panel.add_child(form_scroll)
	var form := stack(form_scroll, 8)
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label(form, "Your prompt", 19)
	prompt_box = text_box(form, "Describe what you want to draw…", 108)
	var example := button(form, "Try an example")
	example.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	example.pressed.connect(use_example)
	label(form, "Negative prompt", 16, MUTED)
	negative_box = text_box(form, "Things to leave out", 60)
	negative_box.text = "low quality, blurry, watermark, text"
	label(form, "SDXL checkpoint", 16, MUTED)
	model_picker = OptionButton.new()
	model_picker.add_item("No GGUF checkpoint")
	model_picker.disabled = true
	model_picker.clip_text = true
	model_picker.fit_to_longest_item = false
	form.add_child(model_picker)
	model_picker.item_selected.connect(remember_model)

	var settings := row(form, 10)
	var canvas_column := settings_field(settings, "Canvas")
	shape_picker = OptionButton.new()
	for name_and_size in ["Square · 384 × 384", "Portrait · 384 × 512", "Landscape · 512 × 384", "Square · 512 × 512"]:
		shape_picker.add_item(name_and_size)
	canvas_column.add_child(shape_picker)
	var seed_column := settings_field(settings, "Seed")
	seed_field = LineEdit.new()
	seed_field.placeholder_text = "Random"
	seed_field.max_length = 10
	seed_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	seed_field.custom_minimum_size.x = 110
	seed_column.add_child(seed_field)

	var advanced := row(form, 10)
	steps_control = number_field(settings_field(advanced, "Steps"), 1, 32, 12, 1)
	guidance_control = number_field(settings_field(advanced, "Guidance"), 1, 15, 5.5, 0.5)

	var result_panel := panel(content, PANEL)
	result_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var result := stack(result_panel, 9)
	var result_header := row(result, 8)
	var result_title := label(result_header, "Canvas", 22)
	result_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	previous_button = button(result_header, "‹")
	previous_button.tooltip_text = "Previous image"
	previous_button.custom_minimum_size.x = 48
	previous_button.pressed.connect(func(): show_image(gallery_index - 1))
	next_button = button(result_header, "›")
	next_button.tooltip_text = "Next image"
	next_button.custom_minimum_size.x = 48
	next_button.pressed.connect(func(): show_image(gallery_index + 1))

	var canvas := panel(result, Color("#0e0e1c"), 2)
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	image_preview = TextureRect.new()
	image_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(image_preview)
	var center := CenterContainer.new()
	canvas.add_child(center)
	empty_preview = stack(center, 7)
	var mark := TextureRect.new()
	mark.texture = ICON
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(76, 76)
	empty_preview.add_child(mark)
	var empty_title := label(empty_preview, "Your images appear here", 20, MUTED)
	empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	image_note = label(result, "Gallery is empty", 15, MUTED)

	var footer := row(shell, 12)
	status = label(footer, "", 16, MUTED)
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cancel_button = button(footer, "Cancel")
	cancel_button.hide()
	cancel_button.pressed.connect(cancel_generation)
	generate_button = button(footer, "Generate image")
	generate_button.custom_minimum_size = Vector2(208, 48)
	generate_button.add_theme_stylebox_override("normal", box(Color("#a38dfc"), Color("#a38dfc"), 10))
	generate_button.add_theme_stylebox_override("hover", box(ACCENT, ACCENT, 10))
	generate_button.add_theme_stylebox_override("pressed", box(Color("#9279f0"), ACCENT, 10))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		generate_button.add_theme_color_override(state, Color("#18102a"))
	generate_button.disabled = true
	generate_button.pressed.connect(generate)


func refresh_models() -> void:
	if busy:
		return
	model_picker.clear()
	model_paths.clear()
	var directories := [MODEL_DIR]
	if not external_models.is_empty():
		directories.append(external_models)
	for directory: String in directories:
		for filename in DirAccess.get_files_at(directory):
			if filename.get_extension().to_lower() == "gguf":
				model_paths.append(directory.path_join(filename))
				model_picker.add_item(filename)
	if model_paths.is_empty():
		model_picker.add_item("No GGUF checkpoint")
		status.text = "Import a quantized SDXL GGUF checkpoint to get started."
	else:
		var selected := model_paths.find(str(config.get_value("model", "path", "")))
		model_picker.select(maxi(0, selected))
		status.text = "%d checkpoints available" % model_paths.size()
	if engine == null:
		status.text = "The native SDXL renderer is unavailable on this build."
	set_busy(false)


func remember_model(index: int) -> void:
	config.set_value("model", "path", model_paths[index])
	config.save(CONFIG)


func open_model_picker() -> void:
	if busy:
		return
	if Engine.has_singleton("AndroidRuntime") and not android_has_file_picker():
		status.text = "File picker unavailable. Copy the checkpoint with USB and tap Scan for models."
		return
	var started := DisplayServer.file_dialog_show("Choose an SDXL checkpoint",
		OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS), "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(["*.gguf"]), import_model)
	if started != OK:
		status.text = "File picker unavailable. Copy the checkpoint with USB and tap Scan for models."


func android_has_file_picker() -> bool:
	var runtime := Engine.get_singleton("AndroidRuntime")
	var java := Engine.get_singleton("JavaClassWrapper")
	var activity: Variant = runtime.getActivity()
	if activity == null or java == null:
		return false
	var intent_class: Variant = java.wrap("android.content.Intent")
	var intent: Variant = intent_class.Intent("android.intent.action.OPEN_DOCUMENT")
	intent.setType("*/*")
	intent.addCategory("android.intent.category.OPENABLE")
	return intent.resolveActivity(activity.getPackageManager()) != null


func import_model(success: bool, files: PackedStringArray, _filter: int) -> void:
	if not success or files.is_empty() or busy:
		return
	var source := files[0]
	var filename := source.uri_decode().get_file().get_slice("?", 0).split(":")[-1]
	if filename.get_extension().to_lower() != "gguf":
		filename = "Imported-%d.gguf" % Time.get_unix_time_from_system()
	var destination := MODEL_DIR.path_join(filename.validate_filename())
	if FileAccess.file_exists(destination):
		status.text = "A checkpoint with that filename is already installed."
		return
	start_job("import", copy_model.bind(source, destination))


func copy_model(source: String, destination: String) -> Dictionary:
	var input := FileAccess.open(source, FileAccess.READ)
	if input == null:
		return {"error": "Couldn’t open the selected file. Try copying it over USB."}
	if input.get_buffer(4).get_string_from_ascii() != "GGUF":
		return {"error": "Choose a GGUF checkpoint."}
	var temporary := destination + ".part"
	var output := FileAccess.open(temporary, FileAccess.WRITE)
	if output == null:
		return {"error": "Couldn’t create the model file."}
	output.store_string("GGUF")
	var file_size := input.get_length()
	var remaining := file_size - 4
	while remaining > 0 and output.get_error() == OK:
		var chunk := input.get_buffer(mini(1024 * 1024, remaining))
		if chunk.is_empty():
			break
		output.store_buffer(chunk)
		remaining -= chunk.size()
	output.flush()
	var copied := remaining == 0 and output.get_position() == file_size and output.get_error() == OK
	output.close()
	if not copied or DirAccess.rename_absolute(temporary, destination) != OK:
		DirAccess.remove_absolute(temporary)
		return {"error": "Import was incomplete. Check free space on the headset."}
	return {"path": destination}


func use_example() -> void:
	prompt_box.text = "A tiny fox curled up beside a glowing lantern in a floating library, stacks of old books, moonlight through tall arched windows, richly detailed anime illustration, lilac and amber palette"
	prompt_box.grab_focus()


func generate() -> void:
	if busy or engine == null or model_paths.is_empty():
		return
	var prompt := prompt_box.text.strip_edges()
	if prompt.is_empty():
		status.text = "Enter a prompt to generate an image."
		prompt_box.grab_focus()
		return
	var seed_text := seed_field.text.strip_edges()
	if not seed_text.is_empty() and (not seed_text.is_valid_int() or seed_text.to_int() < 0
			or seed_text.to_int() > 4294967295):
		status.text = "Use a seed from 0 to 4,294,967,295, or leave it blank."
		return
	var checkpoint := model_paths[model_picker.selected]
	if not FileAccess.file_exists(checkpoint):
		refresh_models()
		status.text = "Checkpoint missing. Scan for models and select another file."
		return
	var components := {}
	for key: String in COMPONENTS:
		var path := checkpoint.get_base_dir().path_join(COMPONENTS[key])
		if FileAccess.file_exists(path):
			components[key] = ProjectSettings.globalize_path(path)
	working_seed = randi() if seed_text.is_empty() else seed_text.to_int()
	working_dimensions = SIZE_PRESETS[shape_picker.selected]
	working_steps = int(steps_control.value)
	engine.prepare()
	start_job("render", engine.render.bind(ProjectSettings.globalize_path(checkpoint), components,
		prompt, negative_box.text, working_dimensions.x, working_dimensions.y, working_seed,
		working_steps, guidance_control.value))


func start_job(kind: String, task: Callable) -> void:
	var thread := Thread.new()
	if thread.start(task) != OK:
		status.text = "Couldn’t start a background task."
		return
	worker = thread
	mode = kind
	cancelling = false
	started_at = Time.get_ticks_msec()
	set_busy(true)
	set_process(true)
	DisplayServer.screen_set_keep_on(true)


func cancel_generation() -> void:
	if mode == "render" and busy:
		cancelling = true
		cancel_button.disabled = true
		engine.cancel()


func _process(_delta: float) -> void:
	if worker == null:
		return
	if worker.is_alive():
		var elapsed := int((Time.get_ticks_msec() - started_at) / 1000.0)
		if mode == "import":
			status.text = "Copying checkpoint to the headset · %ds" % elapsed
		elif cancelling:
			status.text = "Stopping generation…"
		else:
			var step: int = engine.get_sampling_step()
			if step < 0:
				status.text = "Loading checkpoint · %ds" % elapsed
			elif step >= working_steps:
				status.text = "Decoding image · %ds" % elapsed
			else:
				status.text = "Generating on Quest · Step %d / %d · %ds" % [step, working_steps, elapsed]
		return
	var reply: Dictionary = worker.wait_to_finish()
	worker = null
	set_process(false)
	DisplayServer.screen_set_keep_on(false)
	set_busy(false)
	if reply.has("error"):
		status.text = str(reply.error).left(190)
		return
	if mode == "import":
		refresh_models()
		model_picker.select(model_paths.find(reply.path))
		remember_model(model_picker.selected)
		status.text = "Checkpoint imported and selected."
		return
	if reply.has("cancelled"):
		status.text = "Generation cancelled."
		return
	var generated := Image.create_from_data(working_dimensions.x, working_dimensions.y,
		false, Image.FORMAT_RGB8, reply.pixels)
	var filename := "%s/%d-%d-%d.png" % [GALLERY, Time.get_unix_time_from_system() * 1000.0, working_seed, randi()]
	if generated.save_png(filename) != OK:
		gallery_index = -1
		display_image(generated, "Unsaved image")
		status.text = "Image generated, but couldn’t save it to the headset gallery."
		return
	gallery_paths.append(filename)
	show_image(gallery_paths.size() - 1)
	status.text = "Saved to gallery · Seed %s" % working_seed


func set_busy(value: bool) -> void:
	busy = value
	cancel_button.visible = busy and mode == "render"
	cancel_button.disabled = false
	import_button.disabled = busy
	refresh_button.disabled = busy
	generate_button.disabled = busy or engine == null or model_paths.is_empty()
	model_picker.disabled = busy or model_paths.is_empty()


func read_gallery() -> void:
	for filename in DirAccess.get_files_at(GALLERY):
		if filename.ends_with(".png"):
			gallery_paths.append(GALLERY.path_join(filename))
	if gallery_paths.is_empty():
		update_gallery_buttons()
	else:
		show_image(gallery_paths.size() - 1)


func show_image(index: int) -> void:
	if index < 0 or index >= gallery_paths.size():
		return
	var saved := Image.load_from_file(gallery_paths[index])
	if saved == null or saved.is_empty():
		gallery_index = index
		image_preview.texture = null
		empty_preview.show()
		image_note.text = "Image %d couldn’t be opened" % (index + 1)
		update_gallery_buttons()
		return
	gallery_index = index
	display_image(saved, "%d of %d" % [index + 1, gallery_paths.size()])


func display_image(image: Image, caption: String) -> void:
	image_preview.texture = ImageTexture.create_from_image(image)
	empty_preview.hide()
	image_note.text = "%s  ·  %d × %d" % [caption, image.get_width(), image.get_height()]
	update_gallery_buttons()


func update_gallery_buttons() -> void:
	previous_button.disabled = gallery_index <= 0
	next_button.disabled = gallery_index + 1 >= gallery_paths.size()


func settings_field(parent: Node, title: String) -> VBoxContainer:
	var column := stack(parent, 5)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label(column, title, 15, MUTED)
	return column


func number_field(parent: Node, low: float, high: float, start: float, increment: float) -> SpinBox:
	var field := SpinBox.new()
	field.min_value = low
	field.max_value = high
	field.step = increment
	field.value = start
	field.get_line_edit().virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	parent.add_child(field)
	return field


func text_box(parent: Node, placeholder: String, height: int) -> TextEdit:
	var field := TextEdit.new()
	field.placeholder_text = placeholder
	field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	field.custom_minimum_size.y = height
	parent.add_child(field)
	return field


func label(parent: Node, title: String, font_size: int, color: Color = INK) -> Label:
	var item := Label.new()
	item.text = title
	item.add_theme_font_size_override("font_size", font_size)
	item.add_theme_color_override("font_color", color)
	parent.add_child(item)
	return item


func button(parent: Node, title: String) -> Button:
	var item := Button.new()
	item.text = title
	parent.add_child(item)
	return item


func row(parent: Node, gap: int) -> HBoxContainer:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", gap)
	parent.add_child(item)
	return item


func stack(parent: Node, gap: int) -> VBoxContainer:
	var item := VBoxContainer.new()
	item.add_theme_constant_override("separation", gap)
	parent.add_child(item)
	return item


func panel(parent: Node, background: Color, padding: int = 14) -> PanelContainer:
	var item := PanelContainer.new()
	item.add_theme_stylebox_override("panel", box(background, BORDER, 14, padding))
	parent.add_child(item)
	return item


func box(background: Color, border: Color, radius: int, padding: int = 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = padding * 0.7
	style.content_margin_bottom = padding * 0.7
	return style


func studio_theme() -> Theme:
	var skin := Theme.new()
	skin.default_font_size = 17
	var focus := box(Color.TRANSPARENT, ACCENT, 9)
	focus.draw_center = false
	for control in ["Button", "OptionButton", "LineEdit", "TextEdit"]:
		skin.set_color("font_color", control, INK)
		skin.set_color("font_disabled_color", control, MUTED)
		skin.set_color("font_placeholder_color", control, MUTED)
		skin.set_stylebox("normal", control, box(Color("#211e36"), BORDER, 9))
		skin.set_stylebox("hover", control, box(Color("#302747"), ACCENT, 9))
		skin.set_stylebox("pressed", control, box(Color("#393054"), ACCENT, 9))
		skin.set_stylebox("disabled", control, box(Color("#1b192c"), BORDER, 9))
		skin.set_stylebox("focus", control, focus)
	skin.set_stylebox("panel", "PopupMenu", box(PANEL, BORDER, 9, 6))
	skin.set_stylebox("hover", "PopupMenu", box(Color("#302747"), ACCENT, 5, 4))
	skin.set_color("font_color", "PopupMenu", INK)
	skin.set_stylebox("panel", "PopupPanel", box(PANEL, BORDER, 14))
	return skin
