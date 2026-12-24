// Run: node tests/rule-store-test.js
const fs = require("fs")
const path = require("path")
const assert = require("assert")
const { execFileSync } = require("child_process")

// RuleStore.js is a QML JS library; drop its pragma and load it as a script.
const src = fs.readFileSync(path.join(__dirname, "..", "RuleStore.js"), "utf8").replace(".pragma library", "")
const S = new Function(src + "; return { parseRules, describe, applyDraft, removeRule, problem, windowDraft, affects, constants, isFor, exactPattern, quote, placements, place, center, spotOf }")()

const off = { class: null, title: null, workspace: null, mode: null, size: null, move: null }
const infoAt = (text, i) => S.describe(text, S.parseRules(text)[i])
// The draft the editor would start from for a rule left as it is.
const draftOf = info => Object.fromEntries(Object.keys(off).map(k => [k, info[k].on && !info[k].locked ? info[k].value : null]))
const change = (text, i, fields) => S.applyDraft(text, i, { ...draftOf(infoAt(text, i)), ...fields }).text

const file = `-- o.window("commented", { float = true })
--[[ o.window("commented", { float = true }) ]]
local s = "o.window('string', {})"
function o.window(match, rules) end
o.window({ class = "^mpv$" }, { workspace = "10" }) -- video
o.window("vesktop", {workspace=6})
hl.window_rule({
  name = "strip",
  match = { initial_class = YTM },
  -- where it opens
  workspace = YTM_WS, -- silent
  float = true,
  size = { "monitor_w-" .. (2 * GAP), tostring(H) },
  move = { 10, "monitor_h-20" },
  center = true
})
if x then o.window(name, rules) end
`
const rules = S.parseRules(file)
assert.deepStrictEqual(rules.map(r => r.line), [5, 6, 7, 17], "finds calls, not comments, strings or definitions")
assert.deepStrictEqual(rules.map(r => r.removable), [true, true, true, false])

assert.equal(infoAt(file, 0).class.value, "^mpv$")
assert.equal(infoAt(file, 0).workspace.value, "10")
assert.equal(infoAt(file, 1).class.value, "vesktop")
assert.equal(infoAt(file, 1).workspace.value, "6")
const strip = infoAt(file, 2)
assert(strip.workspace.locked && strip.size.locked && !strip.move.locked && !strip.mode.locked)
assert.deepStrictEqual(strip.move.value, ["10", "monitor_h-20"])
assert.deepStrictEqual(strip.others, ["center = true"])
assert.deepStrictEqual(strip.otherMatches, ["initial_class = YTM"])
assert(infoAt(file, 3).class.locked && infoAt(file, 3).size.locked, "a rule built elsewhere is read only")

// Leaving the form alone leaves the file alone.
for (let i = 0; i < 4; i++) assert.equal(change(file, i, {}), file)

const line = (text, n) => text.split("\n")[n - 1]
assert.equal(line(change(file, 0, { workspace: "3 silent" }), 5), 'o.window({ class = "^mpv$" }, { workspace = "3 silent" }) -- video')
assert.equal(line(change(file, 0, { mode: "float", size: ["800", "600"], move: ["-5", "monitor_h/2"] }), 5),
  'o.window({ class = "^mpv$" }, { workspace = "10", float = true, size = { 800, 600 }, move = { -5, "monitor_h/2" } }) -- video')
assert.equal(line(change(file, 0, { workspace: null, mode: "tile" }), 5), 'o.window({ class = "^mpv$" }, { tile = true }) -- video')
assert.equal(line(change(file, 1, { title: "^A \"b\"$" }), 6), 'o.window({ class = "vesktop", title = "^A \\"b\\"$" }, {workspace=6})')
assert.equal(line(change(file, 1, { title: "^T$", class: null }), 6), 'o.window({ title = "^T$" }, {workspace=6})')

// Multi-line tables, with comments; a new position replaces center.
const moved = change(file, 2, { move: ["1", "2"], mode: null })
assert(moved.includes("  workspace = YTM_WS, -- silent\n  size = {") && moved.includes("move = { 1, 2 },\n})"), moved)
const tiled = change(file, 2, { mode: "tile", move: null })
assert(tiled.includes('hl.window_rule({\n  tile = true,\n  name = "strip",') && !tiled.includes("move") && !tiled.includes("float = true,\n  size"), tiled)

// Adding and removing.
const draft = { ...off, class: "^a\\.b$", workspace: "2", mode: "float" }
const added = S.applyDraft("-- x", -1, draft)
assert.equal(added.text, '-- x\no.window({ class = "^a\\\\.b$" }, { workspace = "2", float = true })\n')
assert.equal(infoAt(added.text, added.index).class.value, "^a\\.b$", "patterns survive the round trip")
assert.equal(S.removeRule(added.text, 0), "-- x\n")
assert.equal(S.parseRules(S.removeRule(file, 2)).length, 3)
assert.equal(S.removeRule(file, 3), null)

// Text can't break out of its string.
const hostile = S.applyDraft("", -1, { ...draft, workspace: '1" }) os.execute("x\\' + "\n" })
assert.equal(S.parseRules(hostile.text).length, 1)
assert.equal(infoAt(hostile.text, 0).workspace.value, '1" }) os.execute("x\\')

assert.equal(S.problem(off, null), "problem.match")
assert.equal(S.problem({ ...off, class: "a" }, null), "problem.nothing")
assert.equal(S.problem({ ...draft, workspace: " " }, null), "problem.workspace")
assert.equal(S.problem({ ...draft, size: ["0", "5"] }, null), "problem.size")
assert.equal(S.problem({ ...draft, move: ["", "5"] }, null), "problem.move")
assert.equal(S.problem({ ...draft, move: ["-5", "monitor_w-10"] }, null), "")

// Windows: position is relative to the monitor.
const client = { initialClass: "a.b", class: "changed", title: "now", initialTitle: "A (b)", at: [1610, 401], size: [900, 500],
  floating: true, monitor: 1, workspace: { id: 4, name: "4" } }
const monitors = [{ id: 0, x: 0, y: 366 }, { id: 1, x: 1600, y: 366 }]
assert.deepStrictEqual(S.windowDraft(client, monitors),
  { class: "^a\\.b$", title: "^A \\(b\\)$", workspace: "4", mode: "float", size: ["900", "500"], move: ["10", "35"] })
assert.equal(S.windowDraft({ ...client, workspace: { id: -98, name: "special:magic" } }, monitors).workspace, "special:magic")
assert.equal(S.windowDraft({ ...client, workspace: { id: -1337, name: "web" } }, monitors).workspace, "name:web")
assert(S.isFor(infoAt(added.text, 0), client) && S.affects(infoAt(added.text, 0), client))
const wide = 'o.window(".*", { float = true })'
assert(S.affects(infoAt(wide, 0), client) && !S.isFor(infoAt(wide, 0), client), "a catch-all is not this window's rule")
const other = { ...client, initialClass: "other" }
const both = 'o.window("^(a\\\\.b|other)$", { float = true })'
assert(S.isFor(infoAt(both, 0), client, [client]) && !S.isFor(infoAt(both, 0), client, [client, other]))
const only = 'o.window({ class = "^a.b$", title = "^Nope$" }, { float = true })'
assert(!S.affects(infoAt(only, 0), client) && !S.affects(infoAt('o.window({ class = "a.b", tag = "x" }, {})', 0), client))

// Spots on the screen: a side's middle leaves the other coordinate alone.
const spots = S.placements({ reserved: [0, 26, 0, 0] }, "10 20", 2)
assert.deepStrictEqual(spots, [["22", "(monitor_w-window_w)/2", "monitor_w-window_w-22"], ["38", "(monitor_h-window_h)/2", "monitor_h-window_h-12"]])
assert.deepStrictEqual(S.placements(null, null, null)[0], ["0", "(monitor_w-window_w)/2", "monitor_w-window_w"])
assert.deepStrictEqual(S.place(["5", "6"], 2, 2, spots), [spots[0][2], spots[1][2]])
assert.deepStrictEqual(S.place(["5", "6"], 1, 1, spots), [spots[0][1], spots[1][1]])
assert.deepStrictEqual(S.place(["5", "6"], 1, 0, spots), ["5", "38"])
assert.deepStrictEqual(S.place(["5", "6"], 1, 2, spots), ["5", spots[1][2]])
assert.deepStrictEqual(S.place(["5", "6"], 0, 1, spots), ["22", "6"])
assert.deepStrictEqual(S.place(["5", "6"], 2, 1, spots), [spots[0][2], "6"])
assert.deepStrictEqual(S.place(["", ""], 1, 0, spots), [spots[0][1], "38"])
assert.deepStrictEqual(S.center(["300", "498"], 0, spots), [spots[0][1], "498"])
assert.deepStrictEqual(S.center(["300", "498"], 1, spots), ["300", spots[1][1]])
assert.deepStrictEqual(S.center(["", ""], 0, spots), [spots[0][1], spots[1][1]])
for (let c = 0; c < 3; c++) for (let r = 0; r < 3; r++) {
  const at = S.place(["", ""], c, r, spots)
  assert.deepStrictEqual(S.spotOf(at, spots), [c, r])
  assert.equal(S.problem({ ...draft, move: at }, null), "")
}
assert.deepStrictEqual(S.spotOf(["5", "38"], spots), [1, 0])
assert.equal(S.spotOf(["5", "6"], spots), null)
assert.equal(S.spotOf(["5", spots[1][1]], spots), null)

// Constants are followed for matching and shown, but stay locked.
const named = `local APP = [[^(a\\.b|pear)$]] -- the app
local WS, N = "1", 2
local WS2 = "10"
local H = 5 + 1
local J = "a" .. "b"
local TWICE = "1"
TWICE = "2"
hl.window_rule({ match = { initial_class = APP }, workspace = WS2 })
o.window(UNKNOWN, { workspace = TWICE })
`
assert.deepStrictEqual(S.constants(named), { APP: "^(a\\.b|pear)$", WS2: "10" })
assert(S.isFor(infoAt(named, 0), client, [client, other]) && !S.isFor(infoAt(named, 0), other))
assert(infoAt(named, 0).workspace.locked && infoAt(named, 0).workspace.resolved === "10")
assert(!S.affects(infoAt(named, 1), client) && infoAt(named, 1).workspace.resolved === null)

// Every edited file still compiles, where Lua is around to say so.
for (const text of [moved, tiled, added.text, hostile.text, change(file, 1, { title: "x" }), S.removeRule(file, 2)]) {
  try { execFileSync("luajit", ["-e", "local s=io.read('*a'); local f,e=loadstring(s); if not f then io.stderr:write(e) os.exit(1) end"], { input: text }) }
  catch (e) { if (e.code !== "ENOENT") throw e }
}
console.log("rule store tests passed")
