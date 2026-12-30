-- Browser bridge: exposes the pure Lua game to the JavaScript shell.
-- Every rule decision still lives in src/game.lua and src/hint.lua; JavaScript only draws
-- the state and forwards keyboard/mouse gestures.

local js = require "js"
local window = js.global
local json = require "json"
local Game = require "game"
local Hint = require "hint"

local current = nil

local function public_state()
    return {
        board = current.board,
        score = current.score,
        best = current.best,
        moves = current.moves,
        status = current.status,
        seed = current.seed,
        canUndo = current:canUndo(),
        target = current.target,
    }
end

local function state_json()
    return json.encode(public_state())
end

local api = {}

-- Note: Fengari's JS interop passes `this` as the first Lua argument. The leading
-- underscore keeps that convention explicit when JavaScript uses .apply(null, args).
function api.init(_, saved_text, seed)
    local loaded_game = nil
    if type(saved_text) == "string" and #saved_text > 0 then
        local parsed = Game.load(saved_text)
        if parsed then
            loaded_game = parsed
        end
    end
    if loaded_game then
        current = loaded_game
    else
        current = Game.new(seed or 1, 0)
    end
    return json.encode({ loaded = loaded_game ~= nil, state = public_state() })
end

function api.newGame(_, seed)
    local keep_best = 0
    if current then
        keep_best = current.best
    end
    current = Game.new(seed or 1, keep_best)
    return state_json()
end

function api.getState(_)
    return state_json()
end

function api.getSave(_)
    return current:serialize()
end

function api.move(_, direction)
    local result = current:move(direction)
    return json.encode({
        moved = result.moved,
        gained = result.gained or 0,
        transitions = result.transitions or {},
        mergedCells = result.mergedCells or {},
        spawned = result.spawned,
        reason = result.reason or "",
        state = public_state(),
    })
end

function api.undo(_)
    local undone = current:undo()
    return json.encode({ undone = undone, state = public_state() })
end

function api.continueAfterWin(_)
    local continued = current:continueAfterWin()
    return json.encode({ continued = continued, state = public_state() })
end

function api.hint(_)
    local direction = nil
    if current.status == "playing" then
        direction = Hint.best_move(current)
    end
    return json.encode({ direction = direction or "", status = current.status })
end

window.Lua2048Host:attach(api)
