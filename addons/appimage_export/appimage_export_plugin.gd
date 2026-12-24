# SPDX-FileCopyrightText: 2026 jedace07
# SPDX-License-Identifier: Apache-2.0

@tool
class_name AppImageExportPlugin
extends EditorExportPlugin
## Exports Godot 4 Linux builds as standalone, FUSE2-free Type 2 AppImages using
## VHSgunzo/uruntime (FUSE3 + automatic extract-and-run fallback).
## Supports x86_64, arm64 (aarch64), and rv64 (riscv64) without appimagetool.

const ICON_SIZES := [16, 32, 48, 64, 128, 256, 512]

var _executable_path := ""


func _get_name() -> String:
	return "AppImageExport"


func _get_export_options(platform: EditorExportPlatform) -> Array[Dictionary]:
	if platform.get_os_name() != "Linux":
		return []
	return [
		{
			"option": {
				"name": "appimage/enabled",
				"type": TYPE_BOOL,
			},
			"default_value": false,
		},
		{
			"option": {
				"name": "appimage/filesystem",
				"type": TYPE_INT,
				"hint": PROPERTY_HINT_ENUM,
				"hint_string": "SquashFS (Universal),DwarFS (Smaller/Faster)",
			},
			"default_value": AppImagePacker.FilesystemKind.SQUASHFS,
		},
		{
			"option": {
				"name": "appimage/squashfs_compression",
				"type": TYPE_INT,
				"hint": PROPERTY_HINT_ENUM,
				"hint_string": "Zstd,Gzip,XZ",
			},
			"default_value": AppImagePacker.CompressionKind.ZSTD,
		},
		{
			"option": {
				"name": "appimage/app_name",
				"type": TYPE_STRING,
			},
			"default_value": str(ProjectSettings.get_setting("application/config/name", "Godot Game")),
		},
		{
			"option": {
				"name": "appimage/app_description",
				"type": TYPE_STRING,
			},
			"default_value": str(ProjectSettings.get_setting("application/config/description", "")),
		},
		{
			"option": {
				"name": "appimage/categories",
				"type": TYPE_STRING,
			},
			"default_value": "Game;",
		},
		{
			"option": {
				"name": "appimage/icon",
				"type": TYPE_STRING,
				"hint": PROPERTY_HINT_FILE,
				"hint_string": "*.png,*.webp,*.svg",
			},
			"default_value": str(ProjectSettings.get_setting("application/config/icon", "")),
		},
		{
			"option": {
				"name": "appimage/runtime_file",
				"type": TYPE_STRING,
				"hint": PROPERTY_HINT_GLOBAL_FILE,
			},
			"default_value": "",
		},
		{
			"option": {
				"name": "appimage/keep_raw_binary",
				"type": TYPE_BOOL,
			},
			"default_value": false,
		},
	]


func _export_begin(_features: PackedStringArray, _is_debug: bool, path: String, _flags: int) -> void:
	_executable_path = ProjectSettings.globalize_path(path)


func _export_end() -> void:
	var exe_path := _executable_path
	_executable_path = ""
	if get_export_platform().get_os_name() != "Linux":
		return
	if not bool(get_option("appimage/enabled")):
		return
	if exe_path.is_empty() or exe_path.ends_with(".pck") or exe_path.ends_with(".zip"):
		return
	if not FileAccess.file_exists(exe_path):
		push_error("AppImage Export: exported binary not found at %s" % exe_path)
		return

	var godot_arch := str(get_option("binary_format/architecture"))
	if godot_arch.is_empty():
		godot_arch = "x86_64"
	var arch := AppImagePacker.map_arch(godot_arch)
	if arch.is_empty():
		push_error("AppImage Export: unsupported architecture '%s' (uruntime supports x86_64, arm64, rv64)." % godot_arch)
		return

	var fs_kind := int(get_option("appimage/filesystem"))
	var compression := int(get_option("appimage/squashfs_compression"))
	var custom_runtime := str(get_option("appimage/runtime_file"))

	var runtime_path := AppImagePacker.resolve_target_runtime(fs_kind, arch, custom_runtime)
	if runtime_path.is_empty():
		return

	var base_dir := exe_path.get_base_dir()
	var exe_file := exe_path.get_file()
	var stem := exe_file.get_basename()
	var appdir := base_dir.path_join(stem + ".AppDir")
	var payload_path := base_dir.path_join(stem + (".dwarfs" if fs_kind == AppImagePacker.FilesystemKind.DWARFS else ".sqfs"))
	var output_path := base_dir.path_join(stem + ".AppImage")

	AppImagePacker.remove_dir_recursive(appdir)
	DirAccess.remove_absolute(payload_path)

	print("AppImage Export: building %s (%s)..." % [output_path.get_file(), arch])
	var ok := _populate_appdir(appdir, exe_path, exe_file, stem)
	if ok:
		ok = AppImagePacker.pack_filesystem(appdir, payload_path, fs_kind, compression)
	if ok:
		ok = AppImagePacker.assemble_appimage(runtime_path, payload_path, output_path)

	AppImagePacker.remove_dir_recursive(appdir)
	DirAccess.remove_absolute(payload_path)

	if not ok:
		return

	if not bool(get_option("appimage/keep_raw_binary")):
		DirAccess.remove_absolute(exe_path)
		if not bool(get_option("binary_format/embed_pck")):
			DirAccess.remove_absolute(exe_path.get_basename() + ".pck")

	print("AppImage Export: created %s" % output_path)


func _populate_appdir(appdir: String, exe_path: String, exe_file: String, stem: String) -> bool:
	var bin_dir := appdir.path_join("usr/bin")
	if DirAccess.make_dir_recursive_absolute(bin_dir) != OK:
		push_error("AppImage Export: failed to create %s" % bin_dir)
		return false

	var dest_exe := bin_dir.path_join(exe_file)
	if DirAccess.copy_absolute(exe_path, dest_exe) != OK:
		push_error("AppImage Export: failed to copy executable to %s" % dest_exe)
		return false
	FileAccess.set_unix_permissions(dest_exe, AppImagePacker.EXEC_PERMS)

	if not bool(get_option("binary_format/embed_pck")):
		var pck_path := exe_path.get_basename() + ".pck"
		if FileAccess.file_exists(pck_path):
			if DirAccess.copy_absolute(pck_path, bin_dir.path_join(stem + ".pck")) != OK:
				push_error("AppImage Export: failed to copy sidecar .pck")
				return false

	_copy_sidecar_shared_libs(exe_path.get_base_dir(), bin_dir)

	var icon_name := stem
	var icon_path := str(get_option("appimage/icon"))
	if not icon_path.is_empty():
		_install_icons(appdir, icon_path, icon_name)

	if not _write_desktop_file(appdir, stem, exe_file, icon_name):
		return false
	return _write_apprun(appdir, exe_file)


func _copy_sidecar_shared_libs(export_dir: String, bin_dir: String) -> void:
	var dir := DirAccess.open(export_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and (entry.ends_with(".so") or ".so." in entry):
			DirAccess.copy_absolute(export_dir.path_join(entry), bin_dir.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()


func _install_icons(appdir: String, icon_path: String, icon_name: String) -> void:
	var global_icon := ProjectSettings.globalize_path(icon_path)
	var image := Image.load_from_file(global_icon)
	if image == null or image.is_empty():
		push_warning("AppImage Export: could not load icon '%s'" % icon_path)
		return
	var root_icon := appdir.path_join(icon_name + ".png")
	image.save_png(root_icon)

	# .DirIcon at the AppDir root lets file managers and AppImage managers show the icon.
	var dir_icon := appdir.path_join(".DirIcon")
	if OS.get_name() == "Windows" or OS.execute("ln", PackedStringArray(["-s", icon_name + ".png", dir_icon])) != 0:
		DirAccess.copy_absolute(root_icon, dir_icon)

	var max_dim := maxi(image.get_width(), image.get_height())
	for size in ICON_SIZES:
		if size > max_dim:
			continue
		var scaled: Image = image.duplicate()
		scaled.resize(size, size, Image.INTERPOLATE_LANCZOS)
		var folder := appdir.path_join("usr/share/icons/hicolor/%dx%d/apps" % [size, size])
		DirAccess.make_dir_recursive_absolute(folder)
		scaled.save_png(folder.path_join(icon_name + ".png"))


func _write_desktop_file(appdir: String, stem: String, exe_file: String, icon_name: String) -> bool:
	var app_name := str(get_option("appimage/app_name")).strip_edges()
	var app_desc := str(get_option("appimage/app_description")).strip_edges()
	var categories := str(get_option("appimage/categories")).strip_edges()
	if categories.is_empty():
		categories = "Game;"
	elif not categories.ends_with(";"):
		categories += ";"
	var wm_class := str(ProjectSettings.get_setting("application/config/name", app_name))
	var exec_entry := '"%s"' % exe_file if " " in exe_file else exe_file

	var lines := PackedStringArray([
		"[Desktop Entry]",
		"Type=Application",
		"Name=" + app_name,
		"Comment=" + app_desc,
		"Exec=" + exec_entry,
		"Icon=" + icon_name,
		"Categories=" + categories,
		"StartupWMClass=" + wm_class,
		"Terminal=false",
	])
	var desktop_path := appdir.path_join(stem + ".desktop")
	var file := FileAccess.open(desktop_path, FileAccess.WRITE)
	if file == null:
		push_error("AppImage Export: failed to write %s" % desktop_path)
		return false
	file.store_string("\n".join(lines) + "\n")
	file.close()
	return true


func _write_apprun(appdir: String, exe_file: String) -> bool:
	var escaped_exe := exe_file.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")
	var script := (
		"#!/bin/sh\n"
		+ 'SELF="$(readlink -f -- "$0" 2>/dev/null || printf \'%s\' "$0")"\n'
		+ 'HERE="$(CDPATH= cd -- "$(dirname -- "$SELF")" && pwd)"\n'
		+ 'exec "${HERE}/usr/bin/' + escaped_exe + '" "$@"\n'
	)
	var apprun_path := appdir.path_join("AppRun")
	var file := FileAccess.open(apprun_path, FileAccess.WRITE)
	if file == null:
		push_error("AppImage Export: failed to write %s" % apprun_path)
		return false
	file.store_string(script)
	file.close()
	FileAccess.set_unix_permissions(apprun_path, AppImagePacker.EXEC_PERMS)
	return true
