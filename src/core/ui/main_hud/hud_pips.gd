# HudPips: ships the sensors see as color-coded squares [hostile, xenohive, allied, neutral],
# filled for hostile/xenohive/allied and outlined for neutral. Switches to spaced 2-digit counts on
# overflow or when Settings "ship_indicators" is "numbers". Drawn; it takes no input.

extends Control

export var size_px: float = 10.0
export var gap: float = 5.0
export var number_gap: float = 12.0
export var most: int = 12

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
	if UiScale and not UiScale.is_connected("changed", self, "_on_ui_scale_changed"):
		UiScale.connect("changed", self, "_on_ui_scale_changed")


func _on_settings_changed(key: String, _value) -> void:
	if key == "ship_indicators" or key == "hud_preset":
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


func max_pips_fitting() -> int:
	if rect_size.x <= 0.0:
		return most
	var scale: float = UiScale.layout_factor
	var step: float = (size_px + gap) * scale
	return int(min(most, floor((rect_size.x + gap * scale) / max(step, 1.0))))


func uses_numbers() -> bool:
	if str(Settings.get_option("ship_indicators")) == "numbers":
		return true
	return total_count() > max_pips_fitting()


static func format_count(count: int) -> String:
	return "%02d" % count if count <= 99 else "99+"


func _draw() -> void:
	var scale: float = UiScale.layout_factor  # Sizes are at UI scale 1.0: the HUD's
	if uses_numbers():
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
		return

	var size: float = size_px * scale
	var step: float = (size_px + gap) * scale
	var top: float = (rect_size.y - size) * 0.5
	var index := 0
	for i in range(min(bucket_counts.size(), bucket_colors.size())):
		var count: int = int(bucket_counts[i])
		var colour: Color = bucket_colors[i]
		var filled: bool = i < 3  # Hostile, xenohive, allied filled; neutral outlined
		for _n in range(count):
			var box := Rect2(index * step, top, size, size)
			if filled:
				draw_rect(box, colour)
			else:
				draw_rect(box, colour, false, 1.5 * scale)
			index += 1
