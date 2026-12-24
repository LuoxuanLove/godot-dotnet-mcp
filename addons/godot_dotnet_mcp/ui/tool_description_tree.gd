@tool
extends Tree


func _make_custom_tooltip(for_text: String) -> Object:
	var font := get_theme_font("font", "TooltipLabel")
	var font_size := get_theme_font_size("font_size", "TooltipLabel")
	var margins := get_theme_stylebox("panel", "TooltipPanel").get_minimum_size().x
	var width := floorf(minf(32.0 * font_size, get_viewport_rect().size.x * 0.6 - margins))
	if width <= 0 or font.get_string_size(for_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width:
		return null

	var label := Label.new()
	label.theme_type_variation = "TooltipLabel"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.custom_minimum_size.x = width
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = for_text
	return label
