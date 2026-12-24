# SPDX-FileCopyrightText: 2026 jedace07
# SPDX-License-Identifier: Apache-2.0

@tool
class_name AppImagePacker
extends RefCounted
## Resolves static FUSE2-free VHSgunzo/uruntime AppImage runtimes, packs an AppDir
## into a SquashFS or DwarFS payload, and assembles a Type 2 AppImage.

enum FilesystemKind {
	SQUASHFS = 0,
	DWARFS = 1,
}

enum CompressionKind {
	ZSTD = 0,
	GZIP = 1,
	XZ = 2,
}

const URUNTIME_LATEST_PAGE := "https://github.com/VHSgunzo/uruntime/releases/latest"
const URUNTIME_RELEASE_URL := "https://github.com/VHSgunzo/uruntime/releases/download/%s/%s"
const URUNTIME_LATEST_DOWNLOAD_URL := "https://github.com/VHSgunzo/uruntime/releases/latest/download/%s"

static var _latest_tag_checked := false
static var _latest_tag := ""

const GODOT_TO_APPIMAGE_ARCH := {
	"x86_64": "x86_64",
	"arm64": "aarch64",
	"rv64": "riscv64",
}

const EXEC_PERMS := (
	FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER | FileAccess.UNIX_EXECUTE_OWNER
	| FileAccess.UNIX_READ_GROUP | FileAccess.UNIX_EXECUTE_GROUP
	| FileAccess.UNIX_READ_OTHER | FileAccess.UNIX_EXECUTE_OTHER
)

const CHUNK_SIZE := 1024 * 1024


static func map_arch(godot_arch: String) -> String:
	return GODOT_TO_APPIMAGE_ARCH.get(godot_arch, "")


static func cache_dir() -> String:
	var xdg_cache := OS.get_environment("XDG_CACHE_HOME")
	if xdg_cache.is_empty():
		xdg_cache = OS.get_environment("HOME").path_join(".cache")
	return xdg_cache.path_join("godot-appimage-export")


static func user_runtime_dir() -> String:
	var xdg_data := OS.get_environment("XDG_DATA_HOME")
	if xdg_data.is_empty():
		xdg_data = OS.get_environment("HOME").path_join(".local/share")
	return xdg_data.path_join("appimage")


static func _fs_tag(fs_kind: int) -> String:
	return "dwarfs" if fs_kind == FilesystemKind.DWARFS else "squashfs"


static func target_runtime_filename(fs_kind: int, arch: String) -> String:
	return "uruntime-appimage-%s-lite-%s" % [_fs_tag(fs_kind), arch]


static func resolve_target_runtime(fs_kind: int, arch: String, custom_path: String) -> String:
	if not custom_path.is_empty():
		var resolved := ProjectSettings.globalize_path(custom_path)
		if FileAccess.file_exists(resolved):
			return resolved
		push_error("AppImage Export: configured runtime_file does not exist: %s" % resolved)
		return ""

	var filename := target_runtime_filename(fs_kind, arch)
	var user_copy := user_runtime_dir().path_join(filename)
	if FileAccess.file_exists(user_copy):
		return user_copy

	return _resolve_cached_or_download(filename)


static func pack_filesystem(appdir_path: String, payload_path: String, fs_kind: int, compression: int) -> bool:
	var tool_name := "mkdwarfs" if fs_kind == FilesystemKind.DWARFS else "mksquashfs"
	var args := _packer_args(appdir_path, payload_path, fs_kind, compression)

	var host_tool := _find_host_command(tool_name)
	if not host_tool.is_empty():
		return _run_tool(host_tool, args, tool_name)

	if OS.get_name() != "Linux":
		push_error("AppImage Export: '%s' not found on PATH. Install %s to build AppImages on %s." % [
			tool_name,
			"dwarfs" if fs_kind == FilesystemKind.DWARFS else "squashfs-tools",
			OS.get_name(),
		])
		return false

	# Self-bootstrap via full host uruntime, which embeds static mksquashfs/mkdwarfs.
	var host_arch := map_arch(Engine.get_architecture_name())
	if host_arch.is_empty():
		push_error("AppImage Export: '%s' not found on PATH and no prebuilt host uruntime exists for '%s'." % [tool_name, Engine.get_architecture_name()])
		return false

	var host_runtime_name := "uruntime-appimage-%s-%s" % [_fs_tag(fs_kind), host_arch]
	var host_runtime := _resolve_cached_or_download(host_runtime_name)
	if host_runtime.is_empty():
		return false
	FileAccess.set_unix_permissions(host_runtime, EXEC_PERMS)

	var embedded_flag := "--uruntime-mkdwarfs" if fs_kind == FilesystemKind.DWARFS else "--uruntime-mksquashfs"
	var full_args: Array[String] = [embedded_flag]
	full_args.append_array(args)
	return _run_tool(host_runtime, full_args, "%s %s" % [host_runtime_name, embedded_flag])


static func _packer_args(appdir_path: String, payload_path: String, fs_kind: int, compression: int) -> Array[String]:
	if fs_kind == FilesystemKind.DWARFS:
		return ["-i", appdir_path, "-o", payload_path, "-l", "5", "--no-progress"]
	var comp_name := "zstd"
	match compression:
		CompressionKind.GZIP:
			comp_name = "gzip"
		CompressionKind.XZ:
			comp_name = "xz"
	var args: Array[String] = [appdir_path, payload_path, "-root-owned", "-noappend", "-no-xattrs", "-comp", comp_name, "-b", "1M"]
	if compression == CompressionKind.ZSTD:
		args.append_array(["-Xcompression-level", "15"])
	return args


static func assemble_appimage(runtime_path: String, payload_path: String, output_path: String) -> bool:
	var out := FileAccess.open(output_path, FileAccess.WRITE)
	if out == null:
		push_error("AppImage Export: failed to open output AppImage for writing: %s" % output_path)
		return false
	var ok := _append_file(out, runtime_path) and _append_file(out, payload_path)
	out.close()
	if not ok:
		DirAccess.remove_absolute(output_path)
		return false
	FileAccess.set_unix_permissions(output_path, EXEC_PERMS)
	return true


static func _append_file(target: FileAccess, source_path: String) -> bool:
	var src := FileAccess.open(source_path, FileAccess.READ)
	if src == null:
		push_error("AppImage Export: failed to read file: %s" % source_path)
		return false
	var remaining := src.get_length()
	while remaining > 0:
		var step := mini(remaining, CHUNK_SIZE)
		var buf := src.get_buffer(step)
		if buf.size() != step:
			src.close()
			push_error("AppImage Export: short read from %s" % source_path)
			return false
		target.store_buffer(buf)
		remaining -= step
	src.close()
	return true


static func remove_dir_recursive(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.include_hidden = true
	dir.include_navigational = false
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		var full_path := dir_path.path_join(entry)
		if dir.current_is_dir() and not _is_symlink(full_path):
			remove_dir_recursive(full_path)
		else:
			DirAccess.remove_absolute(full_path)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(dir_path)


static func _is_symlink(path: String) -> bool:
	if OS.get_name() == "Windows":
		return false
	return OS.execute("test", PackedStringArray(["-L", path])) == 0


static func _find_host_command(command: String) -> String:
	if command.is_empty():
		return ""
	var sep := ";" if OS.get_name() == "Windows" else ":"
	for dir in OS.get_environment("PATH").split(sep, false):
		var candidate := dir.path_join(command)
		if FileAccess.file_exists(candidate):
			return candidate
		if OS.get_name() == "Windows" and FileAccess.file_exists(candidate + ".exe"):
			return candidate + ".exe"
	return ""


static func _run_tool(executable: String, args: Array[String], label: String) -> bool:
	var output: Array = []
	var code := OS.execute(executable, PackedStringArray(args), output, true)
	if code != 0:
		push_error("AppImage Export: %s failed (exit %d):\n%s" % [label, code, "\n".join(output)])
		return false
	return true


static func _download_file(url: String, destination: String) -> bool:
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	var part_path := destination + ".part"
	DirAccess.remove_absolute(part_path)
	print("AppImage Export: downloading %s ..." % url)
	var output: Array = []
	var code := -1
	var curl := _find_host_command("curl")
	var wget := _find_host_command("wget")
	if not curl.is_empty():
		code = OS.execute(curl, PackedStringArray(["-fsSL", "-o", part_path, url]), output, true)
	elif not wget.is_empty():
		code = OS.execute(wget, PackedStringArray(["-q", "-O", part_path, url]), output, true)
	else:
		push_error("AppImage Export: neither 'curl' nor 'wget' is available to download %s" % url)
		return false
	if code != 0 or not FileAccess.file_exists(part_path):
		DirAccess.remove_absolute(part_path)
		push_error("AppImage Export: download failed for %s (exit %d):\n%s" % [url, code, "\n".join(output)])
		return false
	if DirAccess.rename_absolute(part_path, destination) != OK:
		DirAccess.remove_absolute(part_path)
		push_error("AppImage Export: could not move downloaded file into %s" % destination)
		return false
	return true


static func _resolve_cached_or_download(filename: String) -> String:
	var tag := _resolve_latest_tag()
	if not tag.is_empty():
		var tagged_path := cache_dir().path_join(tag).path_join(filename)
		if FileAccess.file_exists(tagged_path):
			return tagged_path
		var url := URUNTIME_RELEASE_URL % [tag, filename]
		if _download_file(url, tagged_path):
			return tagged_path
		var fallback := _find_newest_cached(filename)
		if not fallback.is_empty():
			push_warning("AppImage Export: falling back to cached %s" % fallback)
			return fallback
		return ""

	var cached := _find_newest_cached(filename)
	if not cached.is_empty():
		print("AppImage Export: offline or unreachable; using cached %s" % cached)
		return cached

	var latest_path := cache_dir().path_join(filename)
	if _download_file(URUNTIME_LATEST_DOWNLOAD_URL % filename, latest_path):
		return latest_path
	return ""


static func _resolve_latest_tag() -> String:
	if _latest_tag_checked:
		return _latest_tag
	_latest_tag_checked = true
	var output: Array = []
	var curl := _find_host_command("curl")
	var wget := _find_host_command("wget")
	if not curl.is_empty():
		OS.execute(curl, PackedStringArray(["-fsSI", "--max-time", "5", URUNTIME_LATEST_PAGE]), output, true)
	elif not wget.is_empty():
		OS.execute(wget, PackedStringArray(["--spider", "-S", "--max-redirect=0", "--timeout=5", URUNTIME_LATEST_PAGE]), output, true)
	else:
		return ""
	for chunk in output:
		for raw_line in str(chunk).split("\n"):
			var line := raw_line.strip_edges()
			if line.to_lower().begins_with("location:"):
				var idx := line.find("/releases/tag/")
				if idx != -1:
					var tag := line.substr(idx + "/releases/tag/".length()).strip_edges()
					if not tag.is_empty() and not "/" in tag and not ".." in tag:
						_latest_tag = tag
						return _latest_tag
	return ""


static func _find_newest_cached(filename: String) -> String:
	var base := cache_dir()
	var best := ""
	var best_mtime := -1
	var flat := base.path_join(filename)
	if FileAccess.file_exists(flat):
		best = flat
		best_mtime = FileAccess.get_modified_time(flat)
	var dir := DirAccess.open(base)
	if dir == null:
		return best
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir() and not entry.begins_with("."):
			var candidate := base.path_join(entry).path_join(filename)
			if FileAccess.file_exists(candidate):
				var mtime := FileAccess.get_modified_time(candidate)
				if mtime > best_mtime:
					best = candidate
					best_mtime = mtime
		entry = dir.get_next()
	dir.list_dir_end()
	return best
