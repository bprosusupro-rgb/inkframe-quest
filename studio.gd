extends Control

const Style := preload("res://ui/studio_style.gd")
const Assets := preload("res://ui/local_assets.gd")
const AdapterRack := preload("res://ui/adapter_rack.gd")
const CONFIG := "user://studio.cfg"
const GALLERY := "user://images"
const MODEL_DIR := "user://models"
const ADAPTER_DIR := "user://loras"
const SIZE_PRESETS := [
	Vector2i(384, 384), Vector2i(384, 512), Vector2i(512, 384), Vector2i(512, 512),
	Vector2i(640, 640), Vector2i(512, 768), Vector2i(768, 512), Vector2i(768, 768),
]
const SAMPLERS := ["euler_a", "dpm++2m", "euler"]
const SCHEDULERS := ["auto", "karras", "discrete"]
const MUTED := Style.MUTED

var config := ConfigFile.new()
var busy := false
var worker: Thread
var engine: Object
var external_models := ""
var external_adapters := ""
var form_pages: Array[ScrollContainer] = []
var tab_buttons: Array[Button] = []
var page_tween: Tween
var image_tween: Tween
var canvas_material: ShaderMaterial
var canvas_caption: Label
var dimensions_note: Label
var progress_bar: ProgressBar
var rack: VBoxContainer
var import_adapter_button: Button
var scan_adapters_button: Button
var sampler_picker: OptionButton
var scheduler_picker: OptionButton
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
	theme = Style.make_theme()
	build_interface()
	config.load(CONFIG)
	DirAccess.make_dir_recursive_absolute(GALLERY)
	DirAccess.make_dir_recursive_absolute(MODEL_DIR)
	DirAccess.make_dir_recursive_absolute(ADAPTER_DIR)
	external_models = Assets.external_directory("models")
	external_adapters = Assets.external_directory("loras")
	if ClassDB.class_exists("InkframeEngine"):
		engine = ClassDB.instantiate("InkframeEngine")
	read_gallery()
	refresh_models()
	refresh_adapters()
	set_process(false)


func _exit_tree() -> void:
	if worker != null and worker.is_started():
		if mode == "render":
			engine.cancel()
		worker.wait_to_finish()


func build_interface() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	add_child(margin)
	var shell := Style.stack(margin, 13)
	var header := Style.row(shell, 12)
	var logo := Style.panel(header, Style.ACCENT, 8)
	logo.add_theme_stylebox_override("panel", Style.box(Style.ACCENT, Style.ACCENT, 12, 8))
	var monogram := Style.label(logo, "✦", 25, Style.BASE)
	monogram.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	monogram.custom_minimum_size.x = 34
	var brand := Style.stack(header, 0)
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Style.label(brand, "Inkframe", 30)
	Style.label(brand, "Image studio", 14, MUTED)
	var device := Style.label(header, "●  ON DEVICE", 13, Style.ACCENT)
	device.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	var content := Style.row(shell, 14)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var controls_panel := Style.panel(content, Style.PANEL)
	controls_panel.custom_minimum_size.x = 440
	var left := Style.stack(controls_panel, 14)
	var tabs := Style.row(left, 6)
	var group := ButtonGroup.new()
	for tab_title in ["Prompt", "Checkpoint", "LoRAs"]:
		var tab := Style.button(tabs, tab_title)
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.toggle_mode = true
		tab.button_group = group
		tab.pressed.connect(show_page.bind(tab_buttons.size()))
		tab_buttons.append(tab)

	var forms := Control.new()
	forms.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(forms)
	build_prompt_page(add_form_page(forms))
	build_checkpoint_page(add_form_page(forms))
	build_adapter_page(add_form_page(forms))
	tab_buttons[0].button_pressed = true
	show_page(0)

	var result_panel := Style.panel(content, Style.PANEL)
	result_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var result := Style.stack(result_panel, 10)
	var result_header := Style.row(result, 7)
	var result_title := Style.label(result_header, "Canvas", 25)
	result_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	previous_button = Style.button(result_header, "‹")
	previous_button.tooltip_text = "Previous image"
	previous_button.custom_minimum_size.x = 48
	previous_button.pressed.connect(func(): show_image(gallery_index - 1))
	next_button = Style.button(result_header, "›")
	next_button.tooltip_text = "Next image"
	next_button.custom_minimum_size.x = 48
	next_button.pressed.connect(func(): show_image(gallery_index + 1))

	var canvas := Style.panel(result, Style.BASE, 1)
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.clip_contents = true
	var motion := ColorRect.new()
	motion.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas_material = ShaderMaterial.new()
	canvas_material.shader = preload("res://ui/canvas_motion.gdshader")
	motion.material = canvas_material
	canvas.add_child(motion)

	image_preview = TextureRect.new()
	image_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(image_preview)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(center)
	empty_preview = Style.stack(center, 6)
	empty_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := Style.label(empty_preview, "✦", 60, Style.ACCENT)
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	canvas_caption = Style.label(empty_preview, "Ready when you are", 22)
	canvas_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var info := Style.row(result, 6)
	image_note = Style.label(info, "Gallery is empty", 15, MUTED)
	image_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dimensions_note = Style.label(info, "", 15, Style.ACCENT)
	sync_dimensions()

	var footer := Style.row(shell, 12)
	var readout := Style.stack(footer, 5)
	readout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status = Style.label(readout, "", 16, MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	progress_bar = ProgressBar.new()
	progress_bar.custom_minimum_size.y = 5
	progress_bar.show_percentage = false
	progress_bar.hide()
	readout.add_child(progress_bar)
	cancel_button = Style.button(footer, "Cancel")
	cancel_button.hide()
	cancel_button.pressed.connect(cancel_generation)
	generate_button = Style.button(footer, "✦  Generate image")
	generate_button.custom_minimum_size = Vector2(220, 49)
	Style.primary(generate_button)
	generate_button.disabled = true
	generate_button.pressed.connect(generate)


func add_form_page(parent: Control) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)
	form_pages.append(scroll)
	var form := Style.stack(scroll, 10)
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return form


func show_page(index: int) -> void:
	for i in form_pages.size():
		form_pages[i].visible = i == index
	var current := form_pages[index]
	if page_tween and page_tween.is_running():
		page_tween.kill()
	current.modulate.a = 0.72
	page_tween = create_tween()
	page_tween.tween_property(current, "modulate:a", 1.0, 0.16).set_ease(Tween.EASE_OUT)


func build_prompt_page(form: VBoxContainer) -> void:
	var title_line := Style.row(form, 8)
	var heading := Style.label(title_line, "Describe your image", 20)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Style.button(title_line, "Example").pressed.connect(use_example)
	prompt_box = text_box(form, "Subject, setting, composition, and style…", 137)
	Style.label(form, "Negative prompt", 15, MUTED)
	negative_box = text_box(form, "Things to leave out…", 75)
	negative_box.text = "low quality, blurry, watermark, text"
	var settings := Style.row(form, 10)
	var canvas_column := settings_field(settings, "Canvas size")
	shape_picker = OptionButton.new()
	for index in SIZE_PRESETS.size():
		var dimensions: Vector2i = SIZE_PRESETS[index]
		shape_picker.add_item("%d × %d" % [dimensions.x, dimensions.y])
	canvas_column.add_child(shape_picker)
	shape_picker.item_selected.connect(func(_index: int): sync_dimensions())
	var seed_column := settings_field(settings, "Seed")
	seed_field = LineEdit.new()
	seed_field.placeholder_text = "Random"
	seed_field.max_length = 10
	seed_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	seed_column.add_child(seed_field)
	var quality := settings_field(form, "Render preset")
	var qualities := Style.row(quality, 7)
	for preset in ["Draft", "Illustration", "Detail"]:
		var quality_button := Style.button(qualities, preset)
		quality_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		quality_button.pressed.connect(apply_quality.bind(qualities.get_child_count() - 1))


func build_checkpoint_page(form: VBoxContainer) -> void:
	Style.label(form, "Checkpoint", 20)
	model_picker = OptionButton.new()
	model_picker.add_item("No GGUF checkpoint")
	model_picker.disabled = true
	model_picker.clip_text = true
	model_picker.fit_to_longest_item = false
	form.add_child(model_picker)
	model_picker.item_selected.connect(remember_model)
	var actions := Style.row(form, 8)
	refresh_button = Style.button(actions, "Scan files")
	refresh_button.pressed.connect(refresh_models)
	import_button = Style.button(actions, "Import GGUF")
	import_button.pressed.connect(open_model_picker)
	var advanced := Style.row(form, 10)
	steps_control = number_field(settings_field(advanced, "Steps"), 1, 40, 12, 1)
	guidance_control = number_field(settings_field(advanced, "Guidance (CFG)"), 1, 15, 5.5, 0.5)

	var sampling := Style.row(form, 10)
	sampler_picker = OptionButton.new()
	for sampler in ["Euler a", "DPM++ 2M", "Euler"]:
		sampler_picker.add_item(sampler)
	settings_field(sampling, "Sampler").add_child(sampler_picker)
	scheduler_picker = OptionButton.new()
	for scheduler in ["Auto", "Karras", "Discrete"]:
		scheduler_picker.add_item(scheduler)
	settings_field(sampling, "Scheduler").add_child(scheduler_picker)
	var tip := Style.label(form, "Higher resolutions and more steps take longer on the headset.", 15, MUTED)
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func build_adapter_page(form: VBoxContainer) -> void:
	var title_line := Style.row(form, 8)
	var heading := Style.label(title_line, "LoRA stack", 20)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scan_adapters_button = Style.button(title_line, "Scan")
	scan_adapters_button.pressed.connect(refresh_adapters)
	import_adapter_button = Style.button(title_line, "Import LoRA")
	import_adapter_button.pressed.connect(open_model_picker.bind("safetensors"))
	var description := Style.label(form, "Mix styles or details from SDXL LoRAs. Set each strength independently.", 15, MUTED)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rack = AdapterRack.new()
	form.add_child(rack)
	rack.setup(config)


func apply_quality(preset: int) -> void:
	var choices := [[0, 12, 5.5, 0, 0], [3, 20, 5.0, 1, 1], [4, 28, 5.0, 1, 1]]
	var choice: Array = choices[preset]
	shape_picker.select(choice[0])
	steps_control.value = choice[1]
	guidance_control.value = choice[2]
	sampler_picker.select(choice[3])
	scheduler_picker.select(choice[4])
	sync_dimensions()
	if not busy:
		status.text = ["Draft settings applied", "Illustration settings applied", "Detail settings applied"][preset]


func sync_dimensions() -> void:
	var dimensions: Vector2i = SIZE_PRESETS[shape_picker.selected]
	dimensions_note.text = "%d × %d" % [dimensions.x, dimensions.y]


func refresh_models() -> void:
	if busy:
		return
	model_picker.clear()
	model_paths = Assets.scan(MODEL_DIR, external_models, "gguf")
	for path in model_paths:
		model_picker.add_item(path.get_file())
	if model_paths.is_empty():
		model_picker.add_item("No GGUF checkpoint")
		status.text = "Import an all-in-one SDXL GGUF checkpoint to get started."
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


func open_model_picker(extension: String = "gguf") -> void:
	if busy:
		return
	if Engine.has_singleton("AndroidRuntime") and not android_has_file_picker():
		status.text = "File picker unavailable. Copy the file over USB and tap Scan."
		return
	var title := "Choose an SDXL checkpoint" if extension == "gguf" else "Choose an SDXL LoRA"
	var started := DisplayServer.file_dialog_show(title,
		OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS), "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(["*." + extension]), import_model.bind(extension))
	if started != OK:
		status.text = "File picker unavailable. Copy the file over USB and tap Scan."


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


func refresh_adapters() -> void:
	if not busy:
		rack.populate(Assets.scan(ADAPTER_DIR, external_adapters, "safetensors"))


func import_model(success: bool, files: PackedStringArray, _filter: int, extension: String = "gguf") -> void:
	if not success or files.is_empty() or busy:
		return
	var source := files[0]
	var filename := source.uri_decode().get_file().get_slice("?", 0).split(":")[-1]
	if filename.get_extension().to_lower() != extension:
		filename = "Imported-%d.%s" % [Time.get_unix_time_from_system(), extension]
	var dir := MODEL_DIR if extension == "gguf" else ADAPTER_DIR
	var destination := dir.path_join(filename.validate_filename())
	if FileAccess.file_exists(destination):
		status.text = "A file with that name is already installed."
		return
	start_job("import", Assets.copy.bind(source, destination, extension))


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
	working_seed = randi() if seed_text.is_empty() else seed_text.to_int()
	working_dimensions = SIZE_PRESETS[shape_picker.selected]
	working_steps = int(steps_control.value)
	var adapters: Array[Dictionary] = rack.active_adapters()
	for adapter in adapters:
		if not FileAccess.file_exists(adapter.path):
			refresh_adapters()
			status.text = "A selected LoRA is missing. Check the stack before generating."
			return
	var settings := {"sampler": SAMPLERS[sampler_picker.selected], "scheduler": SCHEDULERS[scheduler_picker.selected], "adapters": adapters}
	engine.prepare()
	start_job("render", engine.render.bind(ProjectSettings.globalize_path(checkpoint),
		prompt, negative_box.text, working_dimensions.x, working_dimensions.y, working_seed,
		working_steps, guidance_control.value, settings))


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
			status.text = "Copying to the headset · %ds" % elapsed
		elif cancelling:
			status.text = "Stopping generation…"
		else:
			var step: int = engine.get_sampling_step()
			progress_bar.indeterminate = step < 0 or step >= working_steps
			progress_bar.value = maxf(step, 0)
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
		if str(reply.path).get_extension().to_lower() == "gguf":
			refresh_models()
			var index := model_paths.find(reply.path)
			if index >= 0:
				model_picker.select(index)
				remember_model(index)
			status.text = "Checkpoint imported and selected."
		else:
			refresh_adapters()
			show_page(2)
			tab_buttons[2].button_pressed = true
			status.text = "LoRA imported. Enable it in the stack."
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
	import_adapter_button.disabled = busy
	scan_adapters_button.disabled = busy
	rack.set_locked(busy)
	progress_bar.visible = busy
	progress_bar.indeterminate = busy
	progress_bar.max_value = maxi(working_steps, 1)
	progress_bar.value = 0.0
	canvas_material.set_shader_parameter("activity", 1.0 if busy else 0.0)
	canvas_caption.text = "Rendering locally" if busy and mode == "render" else "Ready when you are"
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
	if image_tween and image_tween.is_running():
		image_tween.kill()
	image_preview.texture = ImageTexture.create_from_image(image)
	image_preview.modulate.a = 0.22
	image_tween = create_tween()
	image_tween.tween_property(image_preview, "modulate:a", 1.0, 0.34).set_ease(Tween.EASE_OUT)
	empty_preview.hide()
	image_note.text = "%s  ·  %d × %d" % [caption, image.get_width(), image.get_height()]
	update_gallery_buttons()


func update_gallery_buttons() -> void:
	previous_button.disabled = gallery_index <= 0
	next_button.disabled = gallery_index + 1 >= gallery_paths.size()


func settings_field(parent: Node, title: String) -> VBoxContainer:
	var column := Style.stack(parent, 5)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Style.label(column, title, 15, MUTED)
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
