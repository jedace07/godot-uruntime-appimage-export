# SPDX-FileCopyrightText: 2026 jedace07
# SPDX-License-Identifier: Apache-2.0

@tool
extends EditorPlugin

var _export_plugin: AppImageExportPlugin


func _enter_tree() -> void:
	_export_plugin = AppImageExportPlugin.new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	if _export_plugin != null:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
