.pragma library

// Reads and edits the window rules in Hyprland's Lua configuration without
// running it. Rules are the calls o.window(match, rules) and
// hl.window_rule({ match = ..., ... }). An edit replaces only the characters of
// the value it changes, so comments, layout and everything else in the file
// stay as they were. Values that aren't plain literals (variables, function
// calls) are reported as locked and never touched.

// ------------------------------------------------------------------- reading

function longBracket(text, i) {
  var m = /^\[(=*)\[/.exec(text.substr(i, 40))
  if (!m) return null
  var close = text.indexOf("]" + m[1] + "]", i + m[0].length)
  return { open: m[0].length, close: close < 0 ? text.length : close, end: close < 0 ? text.length : close + m[0].length }
}

// The end of the comment or whitespace at i, or i itself.
function skipTrivia(text, i) {
  while (i < text.length) {
    if (/\s/.test(text[i])) { i++; continue }
    if (text.substr(i, 2) !== "--") break
    var long = longBracket(text, i + 2)
    if (long) { i = long.end; continue }
    var eol = text.indexOf("\n", i)
    i = eol < 0 ? text.length : eol
  }
  return i
}

function stringEnd(text, i) {
  if (text[i] === "[") {
    var long = longBracket(text, i)
    return long ? long.end : i
  }
  if (text[i] !== '"' && text[i] !== "'") return i
  var quote = text[i]
  for (var j = i + 1; j < text.length; j++) {
    if (text[j] === "\\") j++
    else if (text[j] === quote || text[j] === "\n") return j + 1
  }
  return text.length
}

function unquote(raw) {
  if (raw[0] === "[") {
    var long = longBracket(raw, 0)
    return raw.slice(long.open, long.close).replace(/^\n/, "")
  }
  var plain = { n: "\n", t: "\t", r: "\r", a: "\x07", b: "\b", f: "\f", v: "\v" }
  return raw.slice(1, -1).replace(/\\(x[0-9a-fA-F]{2}|\d{1,3}|[\s\S])/g, function(all, c) {
    if (/^x./.test(c)) return String.fromCharCode(parseInt(c.slice(1), 16))
    if (/^\d/.test(c)) return String.fromCharCode(Number(c))
    return plain[c] || c
  })
}

function quote(value) {
  return '"' + String(value).replace(/[\x00-\x1f\x7f]/g, "").replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"'
}

// Whatever stands at i up to the , ; } or ) that ends it.
function expressionEnd(text, i) {
  var depth = 0
  var end = i
  while (i < text.length) {
    i = skipTrivia(text, i)
    if (i >= text.length) break
    var after = stringEnd(text, i)
    var word = after > i ? null : /^[A-Za-z_]\w*/.exec(text.substr(i, 80))
    if (after > i) i = after
    else if (word) {
      if (/^(function|if|do|repeat)$/.test(word[0])) depth++
      else if (/^(end|until)$/.test(word[0])) depth--
      i += word[0].length
    } else {
      var c = text[i]
      if (depth === 0 && /[,;})]/.test(c)) break
      if (/[({[]/.test(c)) depth++
      else if (/[)}\]]/.test(c)) depth--
      i++
    }
    end = i
  }
  return end
}

function parseValue(text, start) {
  var node = null
  var end = stringEnd(text, start)
  if (end > start) {
    node = { type: "string", start: start, end: end, value: unquote(text.slice(start, end)) }
  } else if (text[start] === "{") {
    node = parseTable(text, start)
  } else {
    var m = /^(true|false|-?\d+(?:\.\d+)?)(?![\w.])/.exec(text.substr(start, 60))
    if (m) {
      var bool = m[1] === "true" || m[1] === "false"
      node = { type: bool ? "bool" : "number", start: start, end: start + m[1].length, value: bool ? m[1] === "true" : Number(m[1]) }
    }
  }
  if (node) {
    var next = skipTrivia(text, node.end)
    if (next >= text.length || /[,;})]/.test(text[next])) return node
  }
  return { type: "expr", start: start, end: expressionEnd(text, start) }
}

function parseTable(text, start) {
  var node = { type: "table", start: start, end: start, entries: [] }
  var i = start + 1
  while (true) {
    i = skipTrivia(text, i)
    if (i >= text.length) return null
    if (text[i] === "}") { node.end = i + 1; return node }
    if (text[i] === "," || text[i] === ";") { i++; continue }
    var entry = { key: null, start: i }
    var m = /^([A-Za-z_]\w*)\s*=(?!=)/.exec(text.substr(i, 200))
    var q = /^\[\s*(["'])(\w+)\1\s*\]\s*=(?!=)/.exec(text.substr(i, 200))
    if (m || q) {
      entry.key = m ? m[1] : q[2]
      i = skipTrivia(text, i + (m || q)[0].length)
    }
    entry.value = parseValue(text, i)
    if (entry.value.end <= entry.start) return null
    node.entries.push(entry)
    i = entry.value.end
  }
}

function entryOf(table, key) {
  if (!table || table.type !== "table") return null
  // Lua keeps the last of a repeated key.
  for (var i = table.entries.length - 1; i >= 0; i--)
    if (table.entries[i].key === key) return table.entries[i]
  return null
}

function parseRules(text) {
  text = String(text || "")
  var rules = []
  var i = 0
  var previous = ""
  while (i < text.length) {
    i = skipTrivia(text, i)
    if (i >= text.length) break
    var after = stringEnd(text, i)
    if (after > i) { i = after; previous = "string"; continue }
    var word = /^[A-Za-z_]\w*/.exec(text.substr(i, 80))
    if (!word) { previous = text[i]; i++; continue }
    var call = /^(?:(o)\s*\.\s*window|(hl)\s*\.\s*window_rule)\s*(?=[({])/.exec(text.substr(i, 120))
    if (call && !/^(function|\.|:)$/.test(previous)) {
      var rule = parseCall(text, i, i + call[0].length, call[1] ? "o" : "hl")
      if (rule) {
        rule.index = rules.length
        rules.push(rule)
        i = rule.end
        previous = ")"
        continue
      }
    }
    previous = word[0]
    i += word[0].length
  }
  return rules
}

function parseCall(text, start, open, kind) {
  var args = []
  var i = open
  if (text[i] === "{") {
    var only = parseTable(text, i)
    if (!only) return null
    args.push(only)
    i = only.end
  } else {
    i++
    while (true) {
      i = skipTrivia(text, i)
      if (i >= text.length) return null
      if (text[i] === ")") { i++; break }
      if (text[i] === ",") { i++; continue }
      var value = parseValue(text, i)
      if (value.end <= i) return null
      args.push(value)
      i = value.end
    }
  }
  var table = kind === "o" ? args[1] : args[0]
  var matchEntry = kind === "hl" ? entryOf(table, "match") : null
  var lineStart = text.lastIndexOf("\n", start - 1) + 1
  var tail = /^[ \t]*;?[ \t]*(--[^\n]*)?(?=\n|$)/.exec(text.slice(i))
  return {
    kind: kind,
    start: start,
    end: i,
    line: text.slice(0, start).split("\n").length,
    source: text.slice(start, i),
    match: kind === "o" ? (args[0] || null) : (matchEntry ? matchEntry.value : null),
    table: table && table.type === "table" ? table : null,
    // Only a call alone on its lines can be taken out safely.
    removable: /^\s*$/.test(text.slice(lineStart, start)) && !!tail
  }
}

function numberText(node) { return node.type === "number" ? String(node.value) : node.value }

function describePair(text, node) {
  if (node.type === "string") {
    var words = node.value.trim().split(/\s+/)
    if (words.length === 2) return words
  }
  if (node.type !== "table" || node.entries.length !== 2) return null
  var out = []
  for (var i = 0; i < 2; i++) {
    var entry = node.entries[i]
    if (entry.key !== null || (entry.value.type !== "number" && entry.value.type !== "string")) return null
    out.push(numberText(entry.value))
  }
  return out
}

// The file's plain constants, local NAME = "text" or a number, by name. One
// that is assigned anywhere else as well is left out: its value isn't certain.
function constants(text) {
  var found = {}
  var i = 0
  while (i < text.length) {
    i = skipTrivia(text, i)
    if (i >= text.length) break
    var after = stringEnd(text, i)
    if (after > i) { i = after; continue }
    var word = /^[A-Za-z_]\w*/.exec(text.substr(i, 80))
    if (!word) { i++; continue }
    var local = /^local\s+([A-Za-z_]\w*)\s*=(?!=)/.exec(text.substr(i, 200))
    if (!local) { i += word[0].length; continue }
    i = skipTrivia(text, i + local[0].length)
    var end = stringEnd(text, i)
    var number = /^-?\d+(?:\.\d+)?(?![\w.])/.exec(text.substr(i, 60))
    if (end === i && !number) continue
    var value = end > i ? unquote(text.slice(i, end)) : number[0]
    i = end > i ? end : i + number[0].length
    var assigned = text.match(new RegExp("\\b" + local[1] + "\\s*=(?!=)", "g")) || []
    if (assigned.length === 1 && !/[.+\-*\/%^:\[]/.test(text[skipTrivia(text, i)] || "")) found[local[1]] = value
  }
  return found
}

// A rule as the editor shows it. Every field is { on, locked, raw, value },
// and resolved: the value of the constant a locked one names, or null.
// matchers holds every condition as { key, pattern }, null when unknown.
function describe(text, rule, known) {
  var names = known || constants(text)
  function resolve(node) {
    if (node.type === "string") return node.value
    var raw = text.slice(node.start, node.end)
    return node.type === "expr" && Object.prototype.hasOwnProperty.call(names, raw) ? names[raw] : null
  }
  function field(key, read) {
    var entry = entryOf(rule.table, key)
    if (!entry) return { on: false, locked: !rule.table, raw: "", value: null }
    var value = read(entry.value)
    return { on: true, locked: value === null, raw: text.slice(entry.value.start, entry.value.end), value: value, resolved: resolve(entry.value) }
  }
  function scalar(node) { return node.type === "string" || node.type === "number" ? String(node.value) : null }
  function bool(node) { return node.type === "bool" ? node.value : null }
  function pair(node) { return describePair(text, node) }
  function pattern(key) {
    var m = rule.match
    if (m && m.type === "string" && rule.kind === "o") return { on: key === "class", locked: false, raw: "", value: key === "class" ? m.value : null }
    if (m && m.type === "expr" || !m && !rule.table) return { on: key === "class", locked: true, raw: m ? text.slice(m.start, m.end) : "", value: null }
    var entry = entryOf(m, key)
    if (!entry) return { on: false, locked: false, raw: "", value: null }
    return { on: true, locked: entry.value.type !== "string", raw: text.slice(entry.value.start, entry.value.end),
      value: entry.value.type === "string" ? entry.value.value : null }
  }

  var floating = field("float", bool)
  var tiled = field("tile", bool)
  var mode = { on: floating.on || tiled.on, locked: floating.locked || tiled.locked, raw: floating.raw || tiled.raw, value: null }
  if (mode.on && !mode.locked) mode.value = (floating.on ? floating.value : !tiled.value) ? "float" : "tile"

  var shown = { workspace: 1, float: 1, tile: 1, size: 1, move: 1, match: 1, name: 1 }
  var others = []
  if (rule.table) rule.table.entries.forEach(function(e) {
    if (e.key !== null && !shown[e.key]) others.push(text.slice(e.start, e.value.end).replace(/\s+/g, " "))
  })
  var otherMatches = []
  var matchers = []
  if (rule.match && rule.match.type !== "table") matchers.push({ key: "class", pattern: resolve(rule.match) })
  if (rule.match && rule.match.type === "table") matchers = rule.match.entries.map(function(e) { return { key: e.key, pattern: resolve(e.value) } })
  if (rule.match && rule.match.type === "table") rule.match.entries.forEach(function(e) {
    if (e.key !== "class" && e.key !== "title") otherMatches.push(text.slice(e.start, e.value.end).replace(/\s+/g, " "))
  })
  var name = entryOf(rule.table, "name")
  return {
    "class": pattern("class"),
    title: pattern("title"),
    workspace: field("workspace", scalar),
    mode: mode,
    size: field("size", pair),
    move: field("move", pair),
    others: others,
    otherMatches: otherMatches,
    matchers: matchers,
    name: name && name.value.type === "string" ? name.value.value : ""
  }
}

// ------------------------------------------------------------------- editing

function splice(text, start, end, replacement) {
  return text.slice(0, start) + replacement + text.slice(end)
}

function setEntry(text, table, key, source) {
  var entry = entryOf(table, key)
  if (entry) return splice(text, entry.value.start, entry.value.end, source)
  if (table.entries.length === 0) return splice(text, table.start, table.end, "{ " + key + " = " + source + " }")
  var first = table.entries[0]
  if (text.slice(table.start, first.start).indexOf("\n") >= 0) {
    // One entry per line: goes in as the new first line, clear of any comment.
    var indent = /[^\n]*$/.exec(text.slice(0, first.start))[0]
    if (/^\s*$/.test(indent)) return splice(text, first.start, first.start, key + " = " + source + ",\n" + indent)
    return splice(text, first.start, first.start, key + " = " + source + ", ")
  }
  var last = table.entries[table.entries.length - 1]
  return splice(text, last.value.end, last.value.end, ", " + key + " = " + source)
}

function removeEntry(text, table, key) {
  var at = -1
  for (var i = 0; i < table.entries.length; i++) if (table.entries[i].key === key) at = i
  if (at < 0) return text
  var start = table.entries[at].start
  var end = table.entries[at].value.end
  var next = skipTrivia(text, end)
  if (text[next] === "," || text[next] === ";") end = next + 1
  else if (at > 0 && text.slice(table.entries[at - 1].value.end, start).indexOf("\n") < 0) start = table.entries[at - 1].value.end
  end += /^[ \t]*/.exec(text.slice(end))[0].length
  var lineStart = text.lastIndexOf("\n", start - 1) + 1
  if (/^\s*$/.test(text.slice(lineStart, start)) && text[end] === "\n") { start = lineStart; end++ }
  return splice(text, start, end, "")
}

function edit(text, index, change) {
  return change(text, parseRules(text)[index])
}

function putEntry(text, index, key, source) {
  return edit(text, index, function(t, rule) { return setEntry(t, rule.table, key, source) })
}

// Every occurrence: Lua would fall back to an earlier one left behind.
function dropEntry(text, index, key) {
  while (true) {
    var rule = parseRules(text)[index]
    if (!entryOf(rule.table, key)) return text
    text = removeEntry(text, rule.table, key)
  }
}

function putPattern(text, index, key, value) {
  return edit(text, index, function(t, rule) {
    var m = rule.match
    if (rule.kind === "o" && m.type === "string") {
      if (key === "class") return value ? splice(t, m.start, m.end, quote(value)) : t
      return value ? splice(t, m.start, m.end, "{ class = " + t.slice(m.start, m.end) + ", " + key + " = " + quote(value) + " }") : t
    }
    if (!m) return value ? setEntry(t, rule.table, "match", "{ " + key + " = " + quote(value) + " }") : t
    return value ? setEntry(t, m, key, quote(value)) : removeEntry(t, m, key)
  })
}

function pairSource(pair) {
  return "{ " + pair.map(function(v) {
    v = String(v).trim()
    return /^-?\d+(\.\d+)?$/.test(v) ? v : quote(v)
  }).join(", ") + " }"
}

function same(a, b) { return JSON.stringify(a) === JSON.stringify(b) }

// What is wrong with the form, as a translation key, or "".
// A draft is { class, title, workspace, mode, size, move }, each null when off.
function problem(draft, base) {
  var matches = !!draft["class"] || !!draft.title
  if (base) matches = matches || base["class"].locked || base.title.locked || base.otherMatches.length > 0
  if (!matches) return "problem.match"
  if (draft.workspace !== null && !String(draft.workspace).trim()) return "problem.workspace"
  var number = /^[\w\s.+\-*\/()%]+$/
  for (var k = 0; k < 2; k++) {
    var pair = k ? draft.move : draft.size
    if (pair === null) continue
    for (var i = 0; i < 2; i++) {
      var v = String(pair[i]).trim()
      if (!number.test(v) || (!k && /^(-.*|0+)$/.test(v))) return k ? "problem.move" : "problem.size"
    }
  }
  if (!base && draft.workspace === null && draft.mode === null && draft.size === null && draft.move === null) return "problem.nothing"
  return ""
}

function newRule(draft) {
  var match = []
  if (draft["class"]) match.push("class = " + quote(draft["class"]))
  if (draft.title) match.push("title = " + quote(draft.title))
  var rules = []
  if (draft.workspace !== null) rules.push("workspace = " + quote(String(draft.workspace).trim()))
  if (draft.mode !== null) rules.push((draft.mode === "float" ? "float" : "tile") + " = true")
  if (draft.size !== null) rules.push("size = " + pairSource(draft.size))
  if (draft.move !== null) rules.push("move = " + pairSource(draft.move))
  return "o.window({ " + match.join(", ") + " }, { " + rules.join(", ") + " })"
}

// The file with the draft in it, as { text, rule, index }. index -1 adds a rule.
function applyDraft(text, index, draft) {
  text = String(text || "")
  if (index < 0) {
    var source = newRule(draft)
    var glue = text === "" || /\n$/.test(text) ? "" : "\n"
    return { text: text + glue + source + "\n", rule: source, index: parseRules(text).length }
  }
  var base = describe(text, parseRules(text)[index])
  function changed(key) { return !base[key].locked && !same(draft[key], base[key].on ? base[key].value : null) }

  if (changed("title")) text = putPattern(text, index, "title", draft.title)
  if (changed("class")) text = putPattern(text, index, "class", draft["class"])
  if (changed("workspace")) text = draft.workspace === null ? dropEntry(text, index, "workspace")
    : putEntry(text, index, "workspace", quote(String(draft.workspace).trim()))
  if (changed("mode")) {
    if (draft.mode !== "float") text = dropEntry(text, index, "float")
    if (draft.mode !== "tile") text = dropEntry(text, index, "tile")
    if (draft.mode !== null) text = putEntry(text, index, draft.mode, "true")
  }
  if (changed("size")) text = draft.size === null ? dropEntry(text, index, "size") : putEntry(text, index, "size", pairSource(draft.size))
  if (changed("move")) {
    if (draft.move === null) text = dropEntry(text, index, "move")
    else {
      text = putEntry(text, index, "move", pairSource(draft.move))
      text = dropEntry(text, index, "center") // It would fight the position.
    }
  }
  return { text: text, rule: parseRules(text)[index].source, index: index }
}

function removeRule(text, index) {
  var rule = parseRules(text)[index]
  if (!rule || !rule.removable) return null
  var start = text.lastIndexOf("\n", rule.start - 1) + 1
  var end = text.indexOf("\n", rule.end)
  return text.slice(0, start) + (end < 0 ? "" : text.slice(end + 1))
}

// ------------------------------------------------------------------- windows

function exactPattern(value) {
  return value ? "^" + String(value).replace(/[\\^$.|?*+()[\]{}]/g, "\\$&") + "$" : ""
}

function plainPattern(pattern) {
  return String(pattern || "").replace(/^\^/, "").replace(/\$$/, "").replace(/\\(.)/g, "$1")
}

// Hyprland matches the whole value. Patterns JavaScript can't read don't match.
function patternMatches(pattern, value) {
  try { return new RegExp("^(?:" + pattern + ")$").test(value) } catch (e) { return false }
}

// What a rule can say about an open window, from hyprctl clients and monitors.
function windowDraft(client, monitors) {
  var monitor = (monitors || []).filter(function(m) { return m.id === client.monitor })[0] || { x: 0, y: 0 }
  var ws = client.workspace || {}
  var name = String(ws.name || "")
  return {
    "class": exactPattern(client.initialClass || client["class"]),
    title: exactPattern(client.initialTitle || client.title),
    workspace: ws.id > 0 ? String(ws.id) : (/^special/.test(name) ? name : "name:" + name),
    mode: client.floating ? "float" : "tile",
    size: [String(client.size[0]), String(client.size[1])],
    // Rules place a window from its monitor's corner, hyprctl from the layout's.
    move: [String(client.at[0] - monitor.x), String(client.at[1] - monitor.y)]
  }
}

// Values that put a window at the start, middle or end of the screen, across
// and down. Hyprland works them out from the size the window opens with.
// The edges keep clear of the bar, gaps and border, as tiled windows do.
function placements(monitor, gaps, border) {
  var reserved = (monitor && monitor.reserved) || [0, 0, 0, 0] // left, top, right, bottom
  var gap = String(gaps || "0").trim().split(/\s+/).map(Number) // as in CSS: top, right, bottom, left
  var top = gap[0] || 0
  var right = gap.length > 1 ? gap[1] || 0 : top
  var bottom = gap.length > 2 ? gap[2] || 0 : top
  var left = gap.length > 3 ? gap[3] || 0 : right
  var edge = Number(border) || 0
  function end(axis, margin) { return "monitor_" + axis + "-window_" + axis + (margin > 0 ? "-" + margin : "") }
  return [
    [String(reserved[0] + left + edge), "(monitor_w-window_w)/2", end("w", reserved[2] + right + edge)],
    [String(reserved[1] + top + edge), "(monitor_h-window_h)/2", end("h", reserved[3] + bottom + edge)]
  ]
}

// The position after choosing a spot, column and row being 0, 1 or 2. The
// middle of a side only sets the coordinate of that side; the other one stays,
// or is centered when there is none yet.
function place(move, column, row, spots) {
  var x = spots[0][column]
  var y = spots[1][row]
  if (column === 1 && row !== 1 && String(move[0]).trim()) x = move[0]
  if (row === 1 && column !== 1 && String(move[1]).trim()) y = move[1]
  return [x, y]
}

// The position centered across (axis 0) or down (axis 1) only. The other
// coordinate stays, or is centered when there is none yet.
function center(move, axis, spots) {
  return [0, 1].map(function(i) { return i === axis || !String(move[i]).trim() ? spots[i][1] : move[i] })
}

// The spot a position is at, as [column, row], or null.
function spotOf(move, spots) {
  var column = spots[0].indexOf(String(move[0]).trim())
  var row = spots[1].indexOf(String(move[1]).trim())
  if (column < 0 && row < 0 || column < 0 && row === 1 || row < 0 && column === 1) return null
  return [column < 0 ? 1 : column, row < 0 ? 1 : row]
}

function className(client) { return client.initialClass || client["class"] || "" }

// Whether a rule applies to a window as it opens, judging by class and title.
// A rule with any other condition, or one set by code, is not judged.
function affects(info, client) {
  var values = { "class": className(client), title: client.initialTitle || client.title || "" }
  values.initial_class = values["class"]
  values.initial_title = values.title
  return info.matchers.length > 0 && info.matchers.every(function(m) {
    return typeof m.pattern === "string" && values.hasOwnProperty(m.key) && patternMatches(m.pattern, values[m.key])
  })
}

// Whether a rule is about this window's application in particular, so a pick
// should open it instead of adding another. One that also takes other open
// applications, or a made-up one, is a general rule.
function isFor(info, client, clients) {
  if (!affects(info, client)) return false
  var made = "no-such-application-0"
  if (affects(info, { initialClass: made, initialTitle: made })) return false
  return !(clients || []).some(function(c) { return className(c) !== className(client) && affects(info, c) })
}
