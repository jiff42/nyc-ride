class_name Bindings
## Input actions, their default keys and Chinese names. Keys are physical positions,
## so they stay in place on any keyboard layout.

const ACTIONS: Array[Dictionary] = [
	{id = &"pedal", name = "踩踏加速", key = KEY_W},
	{id = &"brake", name = "常规刹车（停车后倒推）", key = KEY_S},
	{id = &"steer_left", name = "左转", key = KEY_A},
	{id = &"steer_right", name = "右转", key = KEY_D},
	{id = &"sprint", name = "站立冲刺", key = KEY_SHIFT},
	{id = &"hard_brake", name = "强力刹车", key = KEY_SPACE},
	{id = &"front_brake", name = "仅前刹", key = KEY_NONE},
	{id = &"rear_brake", name = "仅后刹（可甩尾）", key = KEY_C},
	{id = &"gear_down", name = "降低挡位", key = KEY_Q},
	{id = &"gear_up", name = "提高挡位", key = KEY_E},
	{id = &"view", name = "切换视角", key = KEY_V},
	{id = &"bell", name = "车铃", key = KEY_B},
	{id = &"light", name = "车灯", key = KEY_L},
	{id = &"recover", name = "恢复到安全位置", key = KEY_R},
	{id = &"look_back", name = "向后看", key = KEY_X},
	{id = &"hide_hud", name = "隐藏界面（沉浸模式）", key = KEY_H},
	{id = &"diagnostics", name = "性能信息", key = KEY_F3},
]

## Keys that cannot be assigned because menus rely on them.
const RESERVED: Array[int] = [KEY_ESCAPE]


static func install() -> void:
	for action in ACTIONS:
		if not InputMap.has_action(action.id):
			InputMap.add_action(action.id, 0.2)
		assign(action.id, default_code(action.id))


static func default_code(id: StringName) -> int:
	for action in ACTIONS:
		if action.id == id:
			return action.key
	return KEY_NONE


## Positive codes are physical keys; negative codes are mouse buttons.
static func assign(id: StringName, code: int) -> void:
	InputMap.action_erase_events(id)
	if code > 0:
		var key := InputEventKey.new()
		key.physical_keycode = code as Key
		InputMap.action_add_event(id, key)
	elif code < 0:
		var button := InputEventMouseButton.new()
		button.button_index = -code as MouseButton
		InputMap.action_add_event(id, button)


static func code_of(id: StringName) -> int:
	for event in InputMap.action_get_events(id):
		if event is InputEventKey:
			return event.physical_keycode
		if event is InputEventMouseButton:
			return -event.button_index
	return KEY_NONE


static func code_from_event(event: InputEvent) -> int:
	if event is InputEventKey and event.pressed and not event.echo:
		return event.physical_keycode
	if event is InputEventMouseButton and event.pressed and event.button_index > MOUSE_BUTTON_WHEEL_RIGHT:
		return -event.button_index
	return KEY_NONE


static func used_by(code: int, except: StringName) -> StringName:
	for action in ACTIONS:
		if action.id != except and code != KEY_NONE and code_of(action.id) == code:
			return action.id
	return &""


static func action_name(id: StringName) -> String:
	for action in ACTIONS:
		if action.id == id:
			return action.name
	return String(id)


static func label(code: int) -> String:
	if code == KEY_NONE:
		return "未设置"
	if code < 0:
		return "鼠标键 %d" % -code
	var names := {KEY_SPACE: "空格", KEY_SHIFT: "Shift", KEY_CTRL: "Ctrl", KEY_ALT: "Alt", KEY_UP: "↑", KEY_DOWN: "↓", KEY_LEFT: "←", KEY_RIGHT: "→"}
	if names.has(code):
		return names[code]
	return OS.get_keycode_string(code)
