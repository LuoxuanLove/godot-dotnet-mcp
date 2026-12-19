@tool
extends RefCounted
class_name MCPDebugBuffer

const MAX_EVENTS := 200
const REDACTED := "[redacted]"
static var _assignment := RegEx.create_from_string("(?i)(?<![a-z0-9])(?:(?:access|refresh)[ _.-]?token|client[ _.-]?secret|(?:x[ _.-]?)?api[ _.-]?key|private[ _.-]?key|password|token|secret|credential|authorization)(?:\\\\*[\"'])?\\s*[:=]\\s*([\"']?)")
static var _userinfo := RegEx.create_from_string("(?i)([a-z][a-z0-9+.\\-]*://)[^\\s/?#]*@")
static var _bearer := RegEx.create_from_string("(?i)\\bbearer\\s+[^\\s,;]+")
static var _record_prefix := RegEx.create_from_string("^(?:SCRIPT |USER )?(?:ERROR|WARNING):|^Parse Error:|^Invalid\\b")


static func redact_assignment(text: String) -> String:
	text = _userinfo.sub(text, "$1" + REDACTED + "@", true)
	text = _bearer.sub(text, "Bearer " + REDACTED, true)
	var match_result := _assignment.search(text)
	if match_result != null:
		text = text.left(match_result.get_start()) + REDACTED
	return text


static func editor_lines(text: String) -> PackedStringArray:
	var lines := text.split("\n")
	var quote := ""
	for index in range(lines.size()):
		var line := lines[index]
		# A new diagnostic prefix starts a fresh record even after an unmatched quote.
		var start := 0
		if not quote.is_empty() and _record_prefix.search(line.strip_edges()) == null:
			lines[index] = REDACTED
			var closing := _closing_quote(line, quote, 0)
			if closing < 0:
				continue
			start = closing + 1
		else:
			lines[index] = redact_assignment(line)
		quote = ""
		while start < line.length():
			var opening := _assignment.search(line, start)
			if opening == null:
				break
			start = opening.get_end()
			var delimiter := opening.get_string(1)
			if delimiter.is_empty():
				continue
			var closing := _closing_quote(line, delimiter, start)
			if closing < 0:
				quote = delimiter
				break
			start = closing + 1
	return lines


static func _closing_quote(line: String, quote: String, start: int) -> int:
	var index := start
	while index < line.length():
		if line[index] == quote:
			return index
		index += 2 if line[index] == "\\" else 1
	return -1


const LEVEL_ORDER := {
	"debug": 0,
	"info": 1,
	"warning": 2,
	"error": 3
}

static var _events: Array[Dictionary] = []
static var _minimum_level := "info"


static func record(level: String, source: String, message: String, tool_name: String = "", metadata: Dictionary = {}) -> void:
	if message.is_empty():
		return
	var normalized_level := _normalize_level(level)
	if not _should_record(normalized_level):
		return

	var event := {
		"timestamp_unix": int(Time.get_unix_time_from_system()),
		"timestamp_text": Time.get_datetime_string_from_system(true, true),
		"level": normalized_level,
		"source": source,
		"message": message,
		"tool_name": tool_name
	}

	if not metadata.is_empty():
		event["metadata"] = metadata.duplicate(true)

	_events.append(event)
	if _events.size() > MAX_EVENTS:
		_events = _events.slice(_events.size() - MAX_EVENTS)


static func get_recent(limit: int = 50) -> Array[Dictionary]:
	var resolved_limit := maxi(limit, 0)
	if resolved_limit == 0:
		return []
	var start_index := maxi(_events.size() - resolved_limit, 0)
	return _events.slice(start_index).duplicate(true)


static func get_by_levels(levels: Array[String], limit: int = 50) -> Array[Dictionary]:
	var filtered: Array[Dictionary] = []
	for event in _events:
		if levels.has(str(event.get("level", ""))):
			filtered.append(event.duplicate(true))

	var resolved_limit := maxi(limit, 0)
	if resolved_limit == 0 or filtered.size() <= resolved_limit:
		return filtered
	return filtered.slice(filtered.size() - resolved_limit)


static func clear() -> void:
	_events.clear()


static func size() -> int:
	return _events.size()


static func set_minimum_level(level: String) -> void:
	var normalized = _normalize_level(level)
	_minimum_level = normalized if LEVEL_ORDER.has(normalized) else "info"


static func get_minimum_level() -> String:
	return _minimum_level


static func get_available_levels() -> Array[String]:
	return ["debug", "info", "warning", "error"]


static func _should_record(level: String) -> bool:
	var normalized = _normalize_level(level)
	var current_rank = int(LEVEL_ORDER.get(normalized, LEVEL_ORDER["info"]))
	var threshold_rank = int(LEVEL_ORDER.get(_minimum_level, LEVEL_ORDER["info"]))
	return current_rank >= threshold_rank


static func _normalize_level(level: String) -> String:
	var normalized = str(level).to_lower()
	if normalized == "trace":
		return "debug"
	return normalized
