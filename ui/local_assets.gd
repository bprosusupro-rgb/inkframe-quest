extends RefCounted


static func external_directory(directory: String) -> String:
	if not Engine.has_singleton("AndroidRuntime"):
		return ""
	var runtime := Engine.get_singleton("AndroidRuntime")
	var context: Variant = runtime.getApplicationContext()
	if context == null:
		return ""
	var files: Variant = context.getExternalFilesDir(directory)
	if files == null:
		return ""
	return str(files.getAbsolutePath())


static func scan(internal: String, external: String, extension: String) -> Array[String]:
	var paths: Array[String] = []
	for directory: String in [internal, external]:
		if directory.is_empty():
			continue
		for filename in DirAccess.get_files_at(directory):
			if filename.get_extension().to_lower() == extension:
				paths.append(directory.path_join(filename))
	return paths


static func copy(source: String, destination: String, extension: String) -> Dictionary:
	var input := FileAccess.open(source, FileAccess.READ)
	if input == null:
		return {"error": "Couldn’t open the selected file. Try copying it over USB."}
	var file_size := input.get_length()
	if extension == "gguf":
		if input.get_buffer(4).get_string_from_ascii() != "GGUF":
			return {"error": "Choose an all-in-one GGUF checkpoint."}
	else:
		var header_size := input.get_64()
		if header_size < 2 or header_size > 16 * 1024 * 1024 or header_size > file_size - 8:
			return {"error": "Choose an SDXL LoRA in safetensors format."}
		if not JSON.parse_string(input.get_buffer(header_size).get_string_from_utf8()) is Dictionary:
			return {"error": "The LoRA’s safetensors header couldn’t be read."}
	input.seek(0)
	var temporary := destination + ".part"
	var output := FileAccess.open(temporary, FileAccess.WRITE)
	if output == null:
		return {"error": "Couldn’t create the destination file."}
	var remaining := file_size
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
