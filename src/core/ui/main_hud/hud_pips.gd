# HudPips: ships the sensors see as spaced 2-digit counts [hostile, xenohive, allied, neutral].
# Drawn; it takes no input.

extends Control

export var number_gap: float = 12.0

var bucket_counts: Array = [0, 0, 0, 0]  # [hostile, xenohive, allied, neutral]
var bucket_colors: Array = [
	Constants.COLOR_UI_TARGET_HOSTILE,
	Constants.COLOR_UI_XENOHIVE,
	Constants.COLOR_UI_TARGET_ALLIED,
	Constants.COLOR_UI_TARGET_SIDE_NEUTRAL,
]


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	if Settings and not Settings.is_connected("changed", self, "_on_settings_changed"):
		Settings.connect("changed", self, "_on_settings_changed")
	if UiScale and not UiScale.is_connected("hud_changed", self, "_on_ui_scale_changed"):
		UiScale.connect("hud_changed", self, "_on_ui_scale_changed")


func _on_settings_changed(key: String, _value) -> void:
	if key == "hud_preset":
		update()


func _on_ui_scale_changed(_scale: float) -> void:
	update()


func set_counts(new_counts: Array, new_colors: Array) -> void:
	if bucket_counts == new_counts and bucket_colors == new_colors:
		return
	bucket_counts = new_counts.duplicate()
	bucket_colors = new_colors.duplicate()
	update()


func total_count() -> int:
	var total := 0
	for count in bucket_counts:
		total += int(count)
	return total


func uses_numbers() -> bool:
	return true


static func format_count(count: int) -> String:
	return "%02d" % count if count <= 99 else "99+"


func _draw() -> void:
	var scale: float = UiScale.hud_layout_factor  # Sizes are at UI scale 1.0: the HUD's
	var font: Font = get_font("font", "Label")
	if font == null:
		return
	var x := 0.0
	var y: float = (rect_size.y + font.get_ascent() - font.get_descent()) * 0.5
	for i in range(min(bucket_counts.size(), bucket_colors.size())):
		var count: int = int(bucket_counts[i])
		if count <= 0:
			continue
		var text: String = format_count(count)
		draw_string(font, Vector2(x, y), text, bucket_colors[i])
		x += font.get_string_size(text).x + number_gap * scale
