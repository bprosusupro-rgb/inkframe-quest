extends RefCounted

const DISPLAY_FONT := preload("res://ui/fonts/BricolageGrotesque.ttf")

const INK := Color("#eef5ef")
const MUTED := Color("#a9bbb4")
const ACCENT := Color("#cef975")
const BORDER := Color("#2d4039")
const PANEL := Color("#16231f")
const BASE := Color("#0e1715")
const FIELD := Color("#0f1b18")


static func row(parent: Node, gap: int) -> HBoxContainer:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", gap)
	parent.add_child(item)
	return item


static func stack(parent: Node, gap: int) -> VBoxContainer:
	var item := VBoxContainer.new()
	item.add_theme_constant_override("separation", gap)
	parent.add_child(item)
	return item


static func label(parent: Node, title: String, point_size: int, color: Color = INK) -> Label:
	var item := Label.new()
	item.text = title
	item.add_theme_font_size_override("font_size", point_size)
	if point_size >= 20:
		var display := FontVariation.new()
		display.base_font = DISPLAY_FONT
		display.variation_opentype = { "wght": 680 }
		item.add_theme_font_override("font", display)
	item.add_theme_color_override("font_color", color)
	parent.add_child(item)
	return item


static func button(parent: Node, title: String) -> Button:
	var item := Button.new()
	item.text = title
	item.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	item.custom_minimum_size.y = 42
	parent.add_child(item)
	return item


static func panel(parent: Node, background: Color, padding: int = 16) -> PanelContainer:
	var item := PanelContainer.new()
	item.add_theme_stylebox_override("panel", box(background, BORDER, 18, padding))
	parent.add_child(item)
	return item


static func box(background: Color, border: Color, radius: int, padding: int = 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = padding * 0.65
	style.content_margin_bottom = padding * 0.65
	return style


static func primary(item: Button) -> void:
	item.add_theme_stylebox_override("normal", box(ACCENT, ACCENT, 13))
	item.add_theme_stylebox_override("hover", box(Color("#e1ffa9"), ACCENT, 13))
	item.add_theme_stylebox_override("pressed", box(Color("#a9d353"), ACCENT, 13))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		item.add_theme_color_override(state, BASE)


static func make_theme() -> Theme:
	var skin := Theme.new()
	skin.default_font_size = 17
	var focus := box(Color.TRANSPARENT, ACCENT, 10)
	focus.draw_center = false
	for control in ["Button", "OptionButton", "CheckButton", "LineEdit", "TextEdit"]:
		skin.set_color("font_color", control, INK)
		skin.set_color("font_hover_color", control, INK)
		skin.set_color("font_pressed_color", control, ACCENT)
		skin.set_color("font_disabled_color", control, MUTED.darkened(0.35))
		skin.set_color("font_placeholder_color", control, MUTED)
		skin.set_stylebox("normal", control, box(FIELD, BORDER, 11))
		skin.set_stylebox("hover", control, box(Color("#233930"), Color("#547a63"), 11))
		skin.set_stylebox("pressed", control, box(Color("#304738"), Color("#789959"), 11))
		skin.set_stylebox("disabled", control, box(BASE, BORDER.darkened(0.3), 11))
		skin.set_stylebox("focus", control, focus)
	skin.set_stylebox("slider", "HSlider", box(Color("#223530"), BORDER, 4, 3))
	skin.set_stylebox("grabber_area", "HSlider", box(Color("#8cb957"), Color("#8cb957"), 4, 3))
	skin.set_stylebox("grabber_area_highlight", "HSlider", box(ACCENT, ACCENT, 4, 3))
	skin.set_stylebox("panel", "PopupMenu", box(PANEL, BORDER, 11, 6))
	skin.set_stylebox("hover", "PopupMenu", box(Color("#304738"), ACCENT, 7, 5))
	skin.set_color("font_color", "PopupMenu", INK)
	skin.set_stylebox("background", "ProgressBar", box(Color("#233730"), Color("#233730"), 4, 0))
	skin.set_stylebox("fill", "ProgressBar", box(ACCENT, ACCENT, 4, 0))
	return skin
