extends RefCounted
## Snapshot undo/redo (JSON strings of the whole model state).

const MAX := 100
var stack: Array = []
var index := -1
var _last_key := ""
var _last_time := 0


func reset(state: String) -> void:
	stack = [state]
	index = 0
	_last_key = ""


func commit(state: String, key := "") -> void:
	if index >= 0 and stack[index] == state:
		return
	var now := Time.get_ticks_msec()
	if key != "" and key == _last_key and now - _last_time < 700 and index > 0 and index == stack.size() - 1:
		stack[index] = state
	else:
		stack.resize(index + 1)
		stack.append(state)
		if stack.size() > MAX:
			stack.pop_front()
		index = stack.size() - 1
	_last_key = key
	_last_time = now


func can_undo() -> bool:
	return index > 0


func can_redo() -> bool:
	return index < stack.size() - 1


func undo() -> String:
	if not can_undo():
		return ""
	index -= 1
	_last_key = ""
	return stack[index]


func redo() -> String:
	if not can_redo():
		return ""
	index += 1
	_last_key = ""
	return stack[index]
