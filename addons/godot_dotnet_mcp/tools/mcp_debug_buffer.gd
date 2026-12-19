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
	var match_result := _assignment.search(text)
	while match_result != null and _parser_token(text, match_result):
		match_result = _assignment.search(text, match_result.get_end())
	if match_result != null:
		text = text.left(match_result.get_start()) + REDACTED
	return _bearer.sub(text, "Bearer " + REDACTED, true)


static func _parser_token(text: String, found: RegExMatch) -> bool:
	if not found.get_string().to_lower().begins_with("token:"):
		return false
	var prefix := text.left(found.get_start()).strip_edges().to_lower()
	if prefix in ["parse error: unexpected", "script error: parse error: unexpected"]:
		return true
	var message_key := prefix.rfind("\"message\"")
	if message_key < 0:
		return false
	var value := prefix.substr(message_key + "\"message\"".length()).strip_edges()
	return value.begins_with(":") and value.substr(1).strip_edges() == "\"parse error: unexpected"


static func editor_lines(text: String) -> PackedStringArray:
	var lines := text.split("\n")
	var quote := ""
	var pending := false
	var last_quote := {}
	for index in range(lines.size()):
		var line := lines[index]
		var start := 0
		var marker := _record_prefix.search(line.strip_edges())
		var new_record := marker != null
		var masked_record := false
		if new_record:
			pending = false
			# The next assignment owns its opening delimiter, even after a truncated record.
			if not quote.is_empty():
				var end := _closing_quote(line, quote, 0)
				for assignment in _assignment.search_all(line):
					if end >= 0 and assignment.get_start() >= end:
						break
					var delimiter := assignment.get_string(1)
					if delimiter.is_empty():
						continue
					if delimiter != quote and _closing_quote(line, delimiter, assignment.get_end()) >= 0:
						continue
					# The prefix might still contain part of the old secret.
					lines[index] = marker.get_string() + " " + REDACTED
					masked_record = true
					quote = ""
					break
		if pending:
			lines[index] = REDACTED
			var value := line.strip_edges()
			if value.is_empty():
				continue
			pending = false
			if value[0] in ["\"", "'"]:
				quote = value[0]
				start = line.find(quote) + 1
		# Resynchronize on diagnostics only if the quoted value never closes.
		if not quote.is_empty() and start == 0 and new_record:
			if not last_quote.has(quote):
				last_quote[quote] = -1
				for tail in range(lines.size() - 1, index - 1, -1):
					if _has_free_delimiter(lines[tail], quote):
						last_quote[quote] = tail
						break
			if last_quote[quote] < index:
				quote = ""
			elif _structured_record(line, marker):
				lines[index] = redact_assignment(line)
				continue
		if not quote.is_empty():
			lines[index] = REDACTED
			if marker != null and marker.get_string().ends_with(":"):
				lines[index] = marker.get_string() + " " + REDACTED
			var closing := _closing_quote(line, quote, start)
			if closing < 0:
				continue
			start = closing + 1
		elif not masked_record and lines[index] != REDACTED:
			lines[index] = redact_assignment(line)
		quote = ""
		while start < line.length():
			var opening := _assignment.search(line, start)
			if opening == null:
				break
			start = opening.get_end()
			if _parser_token(line, opening):
				continue
			var delimiter := opening.get_string(1)
			if delimiter.is_empty():
				pending = start == line.length()
				continue
			var closing := _closing_quote(line, delimiter, start)
			if closing < 0:
				quote = delimiter
				break
			start = closing + 1
	return lines


static func _structured_record(line: String, marker: RegExMatch) -> bool:
	var payload := line.strip_edges().substr(marker.get_end()).strip_edges()
	return payload.begins_with("{") and payload.ends_with("}") and JSON.new().parse(payload) == OK


static func _has_free_delimiter(line: String, quote: String) -> bool:
	if not line.contains(quote):
		return false
	var record := line.strip_edges()
	var marker := _record_prefix.search(record)
	if marker != null and _structured_record(line, marker):
		return false
	var cursor := 0
	for assignment in _assignment.search_all(line):
		if assignment.get_start() < cursor or assignment.get_string(1) != quote:
			continue
		var opening := assignment.get_end() - 1
		if _closing_quote(line, quote, cursor) < opening:
			return true
		var closing := _closing_quote(line, quote, opening + 1)
		if closing < 0:
			# A lone quote may terminate an earlier value even when fields follow.
			# Structured records have already been excluded above.
			return true
		cursor = closing + 1
	return _closing_quote(line, quote, cursor) >= 0


static func _closing_quote(line: String, quote: String, start: int) -> int:
	var index := start
	while index < line.length():
		if line[index] == quote:
			if quote == "'" and index > 0 and index + 1 < line.length() and line[index - 1].is_valid_identifier() and line[index + 1].is_valid_identifier():
				index += 1
				continue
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
