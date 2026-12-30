-- Self-contained test runner for Lua 2048. Run from the project root:
--   fengari tests/run_tests.lua

package.path = "src/?.lua;src/?/init.lua;" .. package.path

local json = require "json"
local Game = require "game"
local Hint = require "hint"

local ZEROS = {}
for i = 1, 16 do
    ZEROS[i] = 0
end

local assertions = 0
local failed_assertions = 0
local tests_run = 0
local tests_failed = 0
local current_test = ""

local function fmt(value)
    if type(value) == "string" then
        return string.format("%q", value)
    end
    return tostring(value)
end

local function check(condition, message)
    assertions = assertions + 1
    if not condition then
        failed_assertions = failed_assertions + 1
        print("  [FAIL] " .. current_test .. ": " .. tostring(message))
    end
    return condition
end

local function eq(actual, expected, message)
    return check(actual == expected,
        (message or "values differ") .. " (actual=" .. fmt(actual) .. ", expected=" .. fmt(expected) .. ")")
end

local function deep_equal(a, b)
    if type(a) ~= type(b) then
        return false
    end
    if type(a) ~= "table" then
        return a == b
    end
    if a == json.null or b == json.null then
        return a == b
    end
    for key, value in pairs(a) do
        if not deep_equal(value, b[key]) then
            return false
        end
    end
    for key, _ in pairs(b) do
        if a[key] == nil then
            return false
        end
    end
    return true
end

local function run_test(name, fn)
    current_test = name
    local before = failed_assertions
    local ok, err = xpcall(fn, debug.traceback or function(message) return tostring(message) end)
    tests_run = tests_run + 1
    if not ok then
        failed_assertions = failed_assertions + 1
        tests_failed = tests_failed + 1
        print("[FAIL] " .. name .. "\n  " .. tostring(err))
        return
    end
    if failed_assertions == before then
        print("[PASS] " .. name)
    else
        tests_failed = tests_failed + 1
        print("[FAIL] " .. name)
    end
end

local function copy_table(value)
    if type(value) ~= "table" then
        return value
    end
    local result = {}
    for k, v in pairs(value) do
        result[k] = copy_table(v)
    end
    return result
end

local function board(rows)
    local result = {}
    for row = 1, 4 do
        for col = 1, 4 do
            result[(row - 1) * 4 + col] = (rows[row] and rows[row][col]) or 0
        end
    end
    return result
end

local function nonzero_count(b)
    local count = 0
    for i = 1, #b do
        if b[i] ~= 0 then
            count = count + 1
        end
    end
    return count
end

local function set_board(game, b, status)
    game.board = {}
    for i = 1, 16 do
        game.board[i] = b[i] or 0
    end
    game.score = 0
    game.moves = 0
    game.best = 0
    game.status = status or "playing"
    game.wonAcknowledged = false
    game.history = {}
end

local function mutate_save(text, mutator)
    local data = json.decode(text)
    mutator(data)
    return json.encode(data)
end

local function rejects(text, label)
    local game, err = Game.load(text)
    check(game == nil, label .. " should be rejected")
    check(type(err) == "string" and #err > 0, label .. " should report an error")
end

local function play_any_move(game, order)
    order = order or Game.DIRECTIONS
    for i = 1, #order do
        local result = game:move(order[i])
        if result.moved then
            return true
        end
    end
    return false
end

local function first_legal_direction(game)
    for i = 1, #Game.DIRECTIONS do
        local direction = Game.DIRECTIONS[i]
        if Game.slide_board(game.board, game.size, direction).moved then
            return direction
        end
    end
    return nil
end

-- -----------------------------------------------------------------------------
-- JSON
-- -----------------------------------------------------------------------------

run_test("json_round_trip", function()
    local sample = {
        name = "2048 · 中文",
        list = { 1, 2, 3, 4 },
        nested = { ok = true, no = false, empty = {}, note = "line\n\"quote\"\\slash" },
        count = 0,
        negative = -42,
    }
    local encoded = json.encode(sample)
    local decoded = json.decode(encoded)
    check(deep_equal(decoded, sample), "round trip should preserve the table")
    check(string.find(encoded, '"name":"2048 · 中文"', 1, true) ~= nil, "UTF-8 text should stay readable")
    check(json.encode({}) == "[]", "empty table encodes as an array")
    eq(json.decode("[]") ~= nil, true, "empty array decodes")
    eq(json.decode('"\\u4e2d\\u6587"'), "中文", "unicode escapes decode to UTF-8")
    eq(json.decode('"\\ud83d\\ude00"'), "😀", "surrogate pairs decode to UTF-8")
    eq(json.decode("true"), true, "boolean true")
    eq(json.decode("false"), false, "boolean false")
    eq(json.decode("null"), json.null, "null sentinel")
    eq(json.decode("-1.5e2"), -150, "scientific notation")
    check(json.encode({ b = 1, a = 2 }) == '{"a":2,"b":1}', "object keys are sorted for stable output")
end)

run_test("json_rejects_malformed_input", function()
    local bad = {
        "", "   ", "{", "}", "[1,]", '{"a":}', '"unterminated', '"bad\\xescape"',
        "tru", "nul", "01x", "[1] trailing", '{"a" 1}', '{"a":1,}', '"\\u12"',
    }
    for i = 1, #bad do
        local ok = pcall(json.decode, bad[i])
        check(not ok, "malformed JSON should fail: " .. fmt(bad[i]))
    end
    check(not pcall(json.decode, {}), "non-string input should fail")
    check(not pcall(json.encode, function() end), "functions cannot be encoded")
end)

-- -----------------------------------------------------------------------------
-- Initial state, RNG, spawning
-- -----------------------------------------------------------------------------

run_test("seeded_initial_state", function()
    local a = Game.new(12345)
    local b = Game.new(12345)
    local c = Game.new(54321)
    eq(nonzero_count(a.board), 2, "a new game starts with two tiles")
    for i = 1, 16 do
        if a.board[i] ~= 0 then
            check(a.board[i] == 2 or a.board[i] == 4, "initial tiles are 2 or 4")
        end
    end
    eq(a.score, 0, "initial score")
    eq(a.best, 0, "initial best")
    eq(a.moves, 0, "initial moves")
    eq(a.status, "playing", "initial status")
    eq(a.wonAcknowledged, false, "win not acknowledged yet")
    check(not a:canUndo(), "no undo history at the start")
    check(a.rng >= 1 and a.rng < 2147483647, "RNG state is in range")
    eq(a.seed, 12345, "seed is kept for display")
    eq(a:serialize(), b:serialize(), "same seed produces the same initial game")
    check(deep_equal(a.board, b.board), "same seed produces the same board")
    check(a.rng == b.rng, "same seed produces the same RNG state")
    check(a:serialize() ~= c:serialize(), "different seeds should produce different games")
    local wrapped = Game.new(2147483646.0 + 12345.0)
    eq(wrapped.seed, Game.new(12345).seed, "seeds wrap into the supported range")
    check(Game.new(-99).seed >= 1, "negative seeds are normalised")
    check(Game.new(0).seed >= 1, "zero seed is normalised")
end)

run_test("rng_and_spawn_rules", function()
    local game = Game.new(777)
    for i = 1, 200 do
        local value = game:nextRandom()
        check(value >= 1 and value < 2147483647, "Park-Miller RNG stays in range")
    end
    local reference = Game.new(12345)
    reference.rng = 12345  -- test the raw generator sequence from the seed value
    local expected_sequence = { 207482415, 1790989824, 2035175616, 77048696,
                                24794531, 109854999, 1644515420, 1256127050 }
    for i = 1, #expected_sequence do
        eq(reference:nextRandom(), expected_sequence[i], "known MINSTD sequence value " .. i)
    end
    local empty = game:emptyCells()
    eq(#empty, 14, "two tiles leave fourteen empty cells")
    local spawned = game:spawnTile()
    check(spawned ~= nil, "spawning returns info when an empty cell exists")
    check(spawned.value == 2 or spawned.value == 4, "spawned value is 2 or 4")
    check(game.board[spawned.index] == spawned.value, "spawned tile is placed on the board")
    eq(nonzero_count(game.board), 3, "spawn adds exactly one tile")

    -- Distribution sanity at a fixed state: roughly 90% twos and 10% fours.
    local probe = Game.new(4242)
    local twos, fours = 0, 0
    for i = 1, 300 do
        probe.board = {}
        for k = 1, 16 do probe.board[k] = 0 end
        local info = probe:spawnTile()
        if info.value == 2 then twos = twos + 1 else fours = fours + 1 end
    end
    eq(twos + fours, 300, "every spawn produced 2 or 4")
    check(twos > fours, "twos should be more common than fours")
    check(fours > 8 and fours < 60, "four frequency should be near 10%")
end)

-- -----------------------------------------------------------------------------
-- Sliding and merging rules
-- -----------------------------------------------------------------------------

run_test("slide_left_rules", function()
    local cases = {
        { row = { 2, 2, 2, 0 }, expected = { 4, 2, 0, 0 }, gained = 4 },
        { row = { 2, 2, 2, 2 }, expected = { 4, 4, 0, 0 }, gained = 8 },
        { row = { 4, 4, 8, 0 }, expected = { 8, 8, 0, 0 }, gained = 8 },
        { row = { 2, 2, 4, 0 }, expected = { 4, 4, 0, 0 }, gained = 4 },
        { row = { 2, 0, 0, 2 }, expected = { 4, 0, 0, 0 }, gained = 4 },
        { row = { 2, 4, 4, 0 }, expected = { 2, 8, 0, 0 }, gained = 8 },
        { row = { 4, 4, 4, 0 }, expected = { 8, 4, 0, 0 }, gained = 8 },
        { row = { 0, 0, 0, 2 }, expected = { 2, 0, 0, 0 }, gained = 0 },
    }
    for i = 1, #cases do
        local case = cases[i]
        local start = board({ case.row })
        local result = Game.slide_board(start, 4, "left")
        local expected = board({ case.expected })
        check(deep_equal(result.board, expected), "left case " .. i .. " board")
        eq(result.gained, case.gained, "left case " .. i .. " gained score")
        check(result.moved, "left case " .. i .. " should move")
        for r = 2, 4 do
            for c = 1, 4 do
                eq(result.board[(r - 1) * 4 + c], 0, "other rows stay empty")
            end
        end
    end
    local still = Game.slide_board(board({ { 2, 4, 8, 16 } }), 4, "left")
    check(not still.moved, "a packed row with no equal neighbours does not move")
    eq(still.gained, 0, "no score without merges")
    check(deep_equal(still.board, board({ { 2, 4, 8, 16 } })), "no-op slide keeps the board")
end)

run_test("slide_right_rules", function()
    local cases = {
        { row = { 2, 2, 2, 0 }, expected = { 0, 0, 2, 4 }, gained = 4 },
        { row = { 2, 2, 2, 2 }, expected = { 0, 0, 4, 4 }, gained = 8 },
        { row = { 2, 2, 4, 0 }, expected = { 0, 0, 4, 4 }, gained = 4 },
        { row = { 4, 4, 4, 4 }, expected = { 0, 0, 8, 8 }, gained = 16 },
        { row = { 2, 4, 8, 16 }, expected = { 2, 4, 8, 16 }, gained = 0, no_move = true },
        { row = { 2, 0, 0, 0 }, expected = { 0, 0, 0, 2 }, gained = 0 },
    }
    for i = 1, #cases do
        local case = cases[i]
        local result = Game.slide_board(board({ case.row }), 4, "right")
        check(deep_equal(result.board, board({ case.expected })), "right case " .. i .. " board")
        eq(result.gained, case.gained, "right case " .. i .. " gained score")
        eq(result.moved, not case.no_move, "right case " .. i .. " moved flag")
    end
end)

run_test("slide_vertical_rules", function()
    local column = { { 2 }, { 2 }, { 4 }, { 4 } }
    local up = Game.slide_board(board(column), 4, "up")
    check(deep_equal(up.board, board({ { 4 }, { 8 } })), "up merge gives 4 then 8")
    eq(up.gained, 12, "up gained score")
    local down = Game.slide_board(board(column), 4, "down")
    check(deep_equal(down.board, board({ {}, {}, { 4 }, { 8 } })), "down merge gives 4 above 8")
    eq(down.gained, 12, "down gained score")
    local one = Game.slide_board(board({ { 0 }, { 0 }, { 0 }, { 2 } }), 4, "up")
    check(deep_equal(one.board, board({ { 2 } })), "single tile moves up")
    check(one.moved, "single tile move counts")
    local none = Game.slide_board(board({ { 2 }, { 4 }, { 8 }, { 16 } }), 4, "up")
    check(not none.moved, "packed column with no equals does not move up")
    local complex = Game.slide_board(board({
        { 2, 0, 0, 0 }, { 2, 0, 0, 0 }, { 4, 0, 0, 0 }, { 0, 0, 0, 0 },
    }), 4, "down")
    check(deep_equal(complex.board, board({ {}, {}, { 4 }, { 4 } })), "down leaves merged tiles at the bottom")
end)

run_test("slide_transitions_describe_every_source_tile", function()
    local start = board({ { 2, 0, 2, 0 }, { 0, 4, 0, 8 } })
    local result = Game.slide_board(start, 4, "left")
    eq(nonzero_count(start), 4, "four source tiles")
    eq(#result.transitions, 4, "every source tile gets one transition")
    local by_from = {}
    for i = 1, #result.transitions do
        local t = result.transitions[i]
        by_from[t.from] = t
    end
    check(by_from[1] ~= nil and by_from[1].to == 1 and by_from[1].value == 2 and by_from[1].merge,
        "first tile takes part in the merge at cell 1")
    check(by_from[3] ~= nil and by_from[3].to == 1 and by_from[3].value == 2 and by_from[3].merge,
        "third tile merges into cell 1")
    check(by_from[6] ~= nil and by_from[6].to == 5 and not by_from[6].merge, "4 moves from cell 6 to 5")
    check(by_from[8] ~= nil and by_from[8].to == 6 and not by_from[8].merge, "8 moves from cell 8 to 6")
    eq(#result.mergedCells, 1, "one merged destination")
    eq(result.mergedCells[1], 1, "merge is reported at cell 1")
    eq(result.gained, 4, "merge gains 4")
    check(deep_equal(result.board, board({ { 4, 0, 0, 0 }, { 4, 8, 0, 0 } })), "resulting board")
end)

-- -----------------------------------------------------------------------------
-- Engine actions
-- -----------------------------------------------------------------------------

run_test("move_spawns_scores_and_records_history", function()
    local g = Game.new(11)
    set_board(g, board({ { 2, 2, 0, 0 } }))
    local rng_before = g.rng
    local result = g:move("left")
    check(result.moved, "move succeeds")
    eq(result.gained, 4, "merge score")
    check(rng_before ~= g.rng, "RNG advances for the spawn")
    check(result.spawned ~= nil, "a tile spawns after a real move")
    check(result.spawned.value == 2 or result.spawned.value == 4, "spawn value is 2 or 4")
    eq(g.board[1], 4, "merged tile is on the board")
    eq(g.board[result.spawned.index], result.spawned.value, "spawned tile is on the board")
    eq(nonzero_count(g.board), 2, "one merge plus one spawn leaves two tiles")
    eq(g.score, 4, "score increased")
    eq(g.best, 4, "best tracks the score")
    eq(g.moves, 1, "move counter")
    eq(g.status, "playing", "game continues")
    eq(#g.history, 1, "history snapshot recorded")
    check(result.transitions ~= nil and #result.transitions == 2, "transitions include both source tiles")
end)

run_test("noop_and_invalid_moves_do_not_mutate", function()
    local g = Game.new(12)
    set_board(g, board({ { 2, 4, 8, 16 } }))
    local before = g:serialize()
    local r1 = g:move("left")
    check(not r1.moved, "packed row does not move left")
    eq(r1.reason, "no_change", "noop reason")
    eq(g:serialize(), before, "noop leaves state unchanged, including RNG and history")
    local r2 = g:move("diagonal")
    check(not r2.moved, "invalid direction is rejected")
    eq(r2.reason, "invalid_direction", "invalid direction reason")
    eq(g:serialize(), before, "invalid direction leaves state unchanged")
    check(not g:canUndo(), "no history entry for rejected actions")
end)

run_test("spawn_only_after_change", function()
    local g = Game.new(13)
    set_board(g, board({ { 0, 2, 4, 8 } }))
    local result = g:move("left")
    check(result.moved, "row slides left")
    eq(result.gained, 0, "sliding without merge gives no score")
    eq(g.score, 0, "score stays zero")
    eq(g.moves, 1, "a real slide counts as a move")
    check(result.spawned ~= nil, "a spawn happens after sliding")
    check(result.spawned.index >= 1 and result.spawned.index <= 16, "spawn index is on the board")
    eq(g.board[result.spawned.index], result.spawned.value, "spawned tile is written to the board")
    eq(nonzero_count(g.board), 4, "three old tiles plus one spawn")
    local g2 = Game.new(13)
    set_board(g2, board({ { 2, 4, 8, 16 } }))
    local r2 = g2:move("left")
    check(not r2.moved and r2.spawned == nil, "no spawn on a no-op")
    eq(nonzero_count(g2.board), 4, "tile count unchanged on no-op")
end)

run_test("undo_restores_snapshot_and_replays_rng", function()
    local g = Game.new(31415, 50)
    local initial = g:serialize()
    play_any_move(g, { "left", "up", "right", "down" })
    local first = g:serialize()
    local r = g:move("right")
    if not r.moved then r = g:move("down") end
    if not r.moved then r = g:move("up") end
    if not r.moved then r = g:move("left") end
    check(r.moved, "a second legal move exists")
    local after = g:serialize()
    check(g:undo(), "undo works")
    eq(g:serialize(), first, "undo restores exactly the previous snapshot")
    check(g:undo(), "second undo works")
    eq(g:serialize(), initial, "undo returns to the initial game")
    check(not g:undo(), "undo fails when history is empty")
    eq(g.best, 50, "best score is not reduced by undo")
    local again = Game.new(31415, 50)
    local rr = play_any_move(again, { "left", "up", "right", "down" })
    eq(rr, true, "the deterministic replay move is legal")
    eq(again:serialize(), first, "same seed and moves replay identically")
end)

run_test("undo_keeps_best_and_new_game_keeps_best", function()
    local g = Game.new(21, 10)
    set_board(g, board({ { 2, 2, 0, 0 } }))
    g.best = 10
    check(g:move("left").moved, "merge move")
    eq(g.score, 4, "score 4")
    eq(g.best, 10, "best stays at the larger previous value")
    check(g:undo(), "undo merge")
    eq(g.score, 0, "score rolls back")
    eq(g.best, 10, "best keeps the record")
    g:reset(22)
    eq(g.score, 0, "new game resets score")
    eq(g.moves, 0, "new game resets moves")
    eq(g.history and #g.history, 0, "new game clears history")
    eq(g.best, 10, "new game keeps best")
end)

run_test("history_is_capped", function()
    local g = Game.new(31)
    for i = 1, Game.MAX_UNDO + 7 do
        g:pushHistory()
    end
    eq(#g.history, Game.MAX_UNDO, "history keeps at most MAX_UNDO snapshots")
    local undone = 0
    while g:undo() do undone = undone + 1 end
    eq(undone, Game.MAX_UNDO, "every stored snapshot can be undone")
    eq(Game.MAX_UNDO, 100, "documented undo depth")
end)

run_test("win_detection_continue_and_undo", function()
    local g = Game.new(7)
    local winning_board = board({ { 1024, 1024, 0, 0 }, { 2, 4, 8, 16 } })
    set_board(g, winning_board)
    local initial = json.decode(g:serialize())
    local result = g:move("left")
    check(result.moved, "winning move succeeds")
    eq(result.gained, 2048, "two 1024 tiles merge into 2048")
    eq(g.board[1], 2048, "2048 tile exists")
    eq(g.status, "won", "status switches to won")
    eq(g.wonAcknowledged, false, "win waits for acknowledgement")
    eq(g.score, 2048, "score reflects the merge")
    eq(g.best, 2048, "best reflects the merge")
    local won_snapshot = g:serialize()
    local blocked = g:move("right")
    check(not blocked.moved, "moves are blocked while the win prompt is open")
    eq(blocked.reason, "game_won", "blocked reason")
    eq(g:serialize(), won_snapshot, "blocked move leaves the won state unchanged")
    check(g:undo(), "undo after winning")
    check(deep_equal(g.board, initial.board), "undo restores the pre-win board")
    eq(g.score, initial.score, "undo restores the pre-win score")
    eq(g.rng, initial.rng, "undo restores the pre-win RNG")
    eq(g.moves, initial.moves, "undo restores the pre-win move count")
    eq(g.status, "playing", "undo restores playing status")
    eq(g.wonAcknowledged, false, "undo clears win acknowledgement")
    eq(g.best, 2048, "best score keeps the record after undo")
    local again = g:move("left")
    check(again.moved, "winning move can be replayed")
    eq(g.status, "won", "replayed move wins again")
    eq(g:serialize(), won_snapshot, "replayed spawn and RNG are identical after undo")
    check(g:continueAfterWin(), "continue after win")
    eq(g.wonAcknowledged, true, "win is acknowledged")
    check(g.status == "playing" or g.status == "over", "status leaves won after continuing")
    if g.status == "playing" then
        local replay = g:move("right")
        if not replay.moved then replay = g:move("left") end
        if not replay.moved then replay = g:move("up") end
        if not replay.moved then replay = g:move("down") end
        check(replay.moved, "a legal move exists after continuing")
        check(g.status ~= "won", "reaching 2048 again does not re-trigger the win prompt")
    end
    check(not g:continueAfterWin() or g.status ~= "won", "continue is harmless outside won")
end)

run_test("continue_when_no_moves_means_game_over", function()
    local full = board({
        { 2048, 2, 4, 8 }, { 16, 32, 64, 128 }, { 256, 512, 1024, 2 }, { 4, 8, 16, 32 },
    })
    local g = Game.new(71)
    set_board(g, full, "won")
    check(not g:hasMoves(), "fixture has no legal moves")
    check(g:continueAfterWin(), "continueAfterWin accepts a won state")
    eq(g.wonAcknowledged, true, "acknowledged")
    eq(g.status, "over", "no moves after win -> game over")
    local blocked = g:move("left")
    check(not blocked.moved and blocked.reason == "game_over", "move is blocked after game over")
end)

run_test("game_over_on_last_spawn_and_undo", function()
    local g = Game.new(73)
    set_board(g, board({
        { 0, 2, 4, 8 }, { 16, 32, 64, 128 }, { 256, 512, 1024, 2 }, { 4, 8, 16, 32 },
    }))
    local before = g:serialize()
    local result = g:move("left")
    check(result.moved, "left slide succeeds")
    eq(result.gained, 0, "no merge occurred")
    check(result.spawned ~= nil, "spawn happened")
    eq(result.spawned.index, 4, "spawn fills the only empty cell")
    eq(nonzero_count(g.board), 16, "the board is full")
    eq(g.status, "over", "no moves remain -> over")
    check(not g:hasMoves(), "hasMoves agrees")
    local blocked = g:move("left")
    check(not blocked.moved and blocked.reason == "game_over", "moves are blocked when over")
    check(g:undo(), "undo from game over")
    eq(g.status, "playing", "undo restores playing status")
    eq(g:serialize(), before, "undo restores the exact pre-move state")
end)

-- -----------------------------------------------------------------------------
-- Save / load
-- -----------------------------------------------------------------------------

run_test("save_round_trip_with_history", function()
    local g = Game.new(4242, 120)
    local moved = 0
    for i = 1, 6 do
        local r = play_any_move(g, { "left", "down", "right", "up" })
        if r then moved = moved + 1 end
    end
    check(moved > 0, "some moves were played")
    check(g.best >= 120, "best score never drops below its starting value")
    local text = g:serialize()
    local loaded, err = Game.load(text)
    check(loaded ~= nil, "valid save loads: " .. tostring(err))
    if loaded then
        eq(loaded:serialize(), text, "re-serialising produces byte-identical JSON")
        eq(loaded.seed, g.seed, "seed restored")
        eq(loaded.rng, g.rng, "rng restored")
        eq(loaded.score, g.score, "score restored")
        eq(loaded.best, g.best, "best restored")
        eq(loaded.moves, g.moves, "moves restored")
        eq(loaded.status, g.status, "status restored")
        eq(loaded.wonAcknowledged, g.wonAcknowledged, "win acknowledgement restored")
        check(deep_equal(loaded.board, g.board), "board restored")
        eq(#loaded.history, #g.history, "history length restored")
        if #g.history > 0 then
            local before_undo = loaded:serialize()
            check(loaded:undo(), "undo works after loading")
            check(loaded:serialize() ~= before_undo, "undo changes the loaded game")
            check(g:undo(), "original undo works too")
            eq(loaded:serialize(), g:serialize(), "loaded and original undo lead to the same state")
        end
        local dir = first_legal_direction(loaded)
        if dir then
            local r1 = loaded:move(dir)
            local r2 = g:move(dir)
            check(r1.moved and r2.moved, "both games accept the next legal move")
            eq(loaded:serialize(), g:serialize(), "same history and RNG replay identically after loading")
        end
    end
end)

run_test("save_accepts_valid_won_and_over_states", function()
    local won = Game.new(81)
    set_board(won, board({ { 1024, 1024, 0, 0 }, { 2, 4, 8, 16 } }))
    check(won:move("left").moved, "setup winning move")
    eq(won.status, "won", "setup won status")
    local won_text = won:serialize()
    local loaded_won, err = Game.load(won_text)
    check(loaded_won ~= nil, "valid won state loads: " .. tostring(err))
    if loaded_won then
        eq(loaded_won.status, "won", "won status preserved")
        check(loaded_won:continueAfterWin(), "continue works after loading a won game")
        check(loaded_won.status == "playing" or loaded_won.status == "over", "status leaves won")
    end

    local over = Game.new(83)
    set_board(over, board({ { 0, 2, 4, 8 }, { 16, 32, 64, 128 }, { 256, 512, 1024, 2 }, { 4, 8, 16, 32 } }))
    check(over:move("left").moved, "setup game-over move")
    eq(over.status, "over", "setup over status")
    local over_text = over:serialize()
    local loaded_over, over_err = Game.load(over_text)
    check(loaded_over ~= nil, "valid game-over state loads: " .. tostring(over_err))
    if loaded_over then
        eq(loaded_over.status, "over", "over status preserved")
        check(loaded_over:undo(), "undo works after loading game over")
        eq(loaded_over.status, "playing", "undo from loaded over state")
    end
end)

run_test("save_rejects_malformed_or_inconsistent_data", function()
    local base_game = Game.new(2024)
    set_board(base_game, board({ { 2, 2, 0, 0 }, { 4, 8, 0, 0 } }))
    check(base_game:move("left").moved, "base move")
    local base = base_game:serialize()
    local loaded = Game.load(base)
    check(loaded ~= nil, "base save is valid")

    rejects("", "empty save")
    rejects("not json", "plain text")
    rejects("{", "truncated JSON")
    rejects(base .. " trailing", "trailing data")
    rejects("null", "JSON null")
    rejects("[]", "JSON array")

    local mutations = {
        { "version", function(d) d.version = 2 end },
        { "size", function(d) d.size = 5 end },
        { "target", function(d) d.target = 4096 end },
        { "seed zero", function(d) d.seed = 0 end },
        { "seed too large", function(d) d.seed = 2147483647 end },
        { "rng zero", function(d) d.rng = 0 end },
        { "rng too large", function(d) d.rng = 2147483647 end },
        { "non-power tile", function(d) d.board[1] = 3 end },
        { "short board", function(d) d.board[16] = nil end },
        { "all-zero board", function(d) for i = 1, 16 do d.board[i] = 0 end end },
        { "negative score", function(d) d.score = -1 end },
        { "best below score", function(d) d.score = 10; d.best = 9 end },
        { "negative moves", function(d) d.moves = -1 end },
        { "unknown status", function(d) d.status = "paused" end },
        { "non-boolean win flag", function(d) d.wonAcknowledged = "yes" end },
        { "bad history snapshot", function(d) d.history[1].score = -1 end },
        { "history too long", function(d)
            local snapshot = d.history[1]
            d.history = {}
            for i = 1, Game.MAX_UNDO + 1 do d.history[i] = snapshot end
        end },
        { "missing history", function(d) d.history = nil end },
        { "bad history board", function(d) d.history[1].board[1] = 6 end },
        { "playing without moves", function(d)
            d.board = board({ { 2048, 2, 4, 8 }, { 16, 32, 64, 128 }, { 256, 512, 1024, 2 }, { 4, 8, 16, 32 } })
            d.status = "playing"
        end },
        { "over with moves", function(d)
            d.board = board({ { 2, 2, 4, 8 }, { 16, 32, 64, 128 }, { 256, 512, 1024, 2 }, { 4, 8, 16, 32 } })
            d.status = "over"
        end },
        { "won without 2048", function(d) d.status = "won" end },
    }
    for i = 1, #mutations do
        local case = mutations[i]
        rejects(mutate_save(base, case[2]), case[1])
    end
end)

-- -----------------------------------------------------------------------------
-- Hint heuristic
-- -----------------------------------------------------------------------------

run_test("hint_returns_only_legal_directions", function()
    local g = Game.new(5150)
    local direction, scores = Hint.best_move(g)
    check(direction ~= nil, "a hint exists for a fresh game")
    check(scores[direction] ~= nil, "scores include the chosen direction")
    local legal_count = 0
    for i = 1, #Game.DIRECTIONS do
        local d = Game.DIRECTIONS[i]
        local probe = Game.new(5150)
        local r = probe:move(d)
        if r.moved then legal_count = legal_count + 1 end
        if r.moved then
            check(scores[d] ~= nil, "legal direction " .. d .. " is scored")
        else
            check(scores[d] == nil, "illegal direction " .. d .. " is not scored")
        end
    end
    check(legal_count > 0, "fresh game has at least one legal move")
    local probe = Game.new(5150)
    check(probe:move(direction).moved, "suggested direction is actually playable")
end)

run_test("hint_single_legal_move", function()
    local g = Game.new(6)
    set_board(g, board({ { 2, 4, 8, 16 } }))
    local direction, scores = Hint.best_move(g)
    eq(direction, "down", "only down can move this top-row-only board")
    check(scores.down ~= nil, "down is scored")
    eq(scores.left, nil, "left is not scored")
    eq(scores.right, nil, "right is not scored")
    eq(scores.up, nil, "up is not scored")
    g.status = "over"
    eq(Hint.best_move(g), nil, "no hints when the game is over")
    g.status = "won"
    eq(Hint.best_move(g), nil, "no hints while the win prompt is open")
end)

run_test("hint_evaluation_prefers_space_and_order", function()
    local neat = board({
        { 128, 64, 32, 16 }, { 8, 16, 32, 64 }, { 4, 8, 16, 32 }, { 0, 0, 0, 2 },
    })
    local messy = board({
        { 2, 32, 4, 64 }, { 16, 2, 8, 16 }, { 4, 16, 2, 32 }, { 8, 4, 16, 2 },
    })
    check(Hint.evaluate_board(neat, 4) > Hint.evaluate_board(messy, 4), "a tidy board with space scores higher")
end)

-- -----------------------------------------------------------------------------
-- Random play stress
-- -----------------------------------------------------------------------------

run_test("random_play_save_load_and_undo_invariants", function()
    for seed = 1, 18 do
        local g = Game.new(seed * 7919 + 13, 0)
        local initial = g:serialize()
        local history_expected = 0
        local random_state = (seed * 123457) % 2147483646 + 1
        local function pick(n)
            random_state = (random_state * 48271) % 2147483647
            return (random_state % n) + 1
        end
        for step = 1, 45 do
            if g.status ~= "playing" then break end
            local before_tiles = nonzero_count(g.board)
            local direction = Game.DIRECTIONS[pick(4)]
            local result = g:move(direction)
            if result.moved then
                history_expected = history_expected + 1
                eq(#result.transitions, before_tiles, "transitions cover all source tiles")
                eq(#g.history, history_expected, "one snapshot per successful move")
                local text = g:serialize()
                local loaded, err = Game.load(text)
                check(loaded ~= nil, "state remains loadable after step " .. step .. ": " .. tostring(err))
                if loaded then
                    eq(loaded:serialize(), text, "save round trip remains stable")
                    check(loaded.score == g.score and loaded.moves == g.moves, "score and moves survive round trip")
                end
                for i = 1, #result.transitions do
                    local t = result.transitions[i]
                    check(t.to >= 1 and t.to <= 16 and t.from >= 1 and t.from <= 16, "transition indexes stay on the board")
                end
                check(g.score >= 0 and g.best >= g.score, "score invariants hold")
            end
        end
        check(history_expected > 0, "stress seed made at least one move")
        local moves_played = g.moves
        local undone = 0
        while g:undo() do
            undone = undone + 1
        end
        eq(undone, history_expected, "every move can be undone")
        local initial_state = json.decode(initial)
        check(deep_equal(g.board, initial_state.board), "undoing all moves restores the initial board")
        eq(g.score, 0, "undoing all moves restores the score")
        eq(g.rng, initial_state.rng, "undoing all moves restores the RNG state")
        eq(g.status, "playing", "undoing all moves restores playing status")
        eq(g.wonAcknowledged, false, "undoing all moves restores the win flag")
        eq(g.moves, 0, "moves counter rolls back")
        check(moves_played <= 45, "move counter sanity")
    end
end)

print("\n" .. (tests_run - tests_failed) .. " / " .. tests_run .. " test groups passed; "
    .. (assertions - failed_assertions) .. " / " .. assertions .. " assertions passed.")
if failed_assertions > 0 then
    os.exit(1)
end
