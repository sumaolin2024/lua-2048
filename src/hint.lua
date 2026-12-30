-- A small one-step expectimax-style heuristic for the "hint" button.
-- It scores every legal move by averaging the board heuristic over all possible random spawns.
-- This is intentionally lightweight and is not a solver: it does not guarantee a win.

local Game = require "game"

local Hint = {}

local function exponent(value)
    local result = 0
    while value > 1 do
        value = value / 2
        result = result + 1
    end
    return result
end

local function evaluate_board(board, size)
    local logs = {}
    local empty = 0
    local max_log = 0
    for i = 1, #board do
        local value = board[i]
        if value == 0 then
            empty = empty + 1
            logs[i] = 0
        else
            local e = exponent(value)
            logs[i] = e
            if e > max_log then
                max_log = e
            end
        end
    end

    local smoothness = 0
    local monotonicity = 0
    for row = 1, size do
        for col = 1, size do
            local index = (row - 1) * size + col
            local here = logs[index]
            if col < size then
                local right = logs[index + 1]
                if here > 0 and right > 0 then
                    smoothness = smoothness + math.abs(here - right)
                end
            end
            if row < size then
                local below = logs[index + size]
                if here > 0 and below > 0 then
                    smoothness = smoothness + math.abs(here - below)
                end
            end
        end
    end

    for row = 1, size do
        local rising, falling = 0, 0
        for col = 1, size - 1 do
            local left = logs[(row - 1) * size + col]
            local right = logs[(row - 1) * size + col + 1]
            if left < right then
                rising = rising + (right - left)
            else
                falling = falling + (left - right)
            end
        end
        monotonicity = monotonicity + math.min(rising, falling)
    end
    for col = 1, size do
        local rising, falling = 0, 0
        for row = 1, size - 1 do
            local above = logs[(row - 1) * size + col]
            local below = logs[row * size + col]
            if above < below then
                rising = rising + (below - above)
            else
                falling = falling + (above - below)
            end
        end
        monotonicity = monotonicity + math.min(rising, falling)
    end

    local corner_bonus = 0
    local corners = { 1, size, (size - 1) * size + 1, size * size }
    for i = 1, #corners do
        if logs[corners[i]] == max_log then
            corner_bonus = 0.8
            break
        end
    end

    return empty * 2.9 - smoothness * 0.35 - monotonicity * 0.45 + max_log * 0.55 + corner_bonus
end

function Hint.evaluate_board(board, size)
    return evaluate_board(board, size or Game.SIZE)
end

function Hint.best_move(game)
    if game.status ~= "playing" then
        return nil
    end
    local size = game.size
    local best_direction = nil
    local best_score = -math.huge
    local scores = {}

    for i = 1, #Game.DIRECTIONS do
        local direction = Game.DIRECTIONS[i]
        local slide = Game.slide_board(game.board, size, direction)
        if slide.moved then
            local empty = {}
            for index = 1, #slide.board do
                if slide.board[index] == 0 then
                    empty[#empty + 1] = index
                end
            end

            local expected
            if #empty == 0 then
                expected = evaluate_board(slide.board, size)
            else
                local total = 0
                for e = 1, #empty do
                    local index = empty[e]
                    slide.board[index] = 2
                    total = total + 0.9 * evaluate_board(slide.board, size)
                    slide.board[index] = 4
                    total = total + 0.1 * evaluate_board(slide.board, size)
                    slide.board[index] = 0
                end
                expected = total / #empty
            end

            local score = expected + slide.gained * 0.12
            scores[direction] = score
            if score > best_score then
                best_score = score
                best_direction = direction
            end
        end
    end
    return best_direction, scores
end

return Hint
