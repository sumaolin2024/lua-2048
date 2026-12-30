-- 2048 rules engine in pure Lua.
-- Compatible with Lua 5.1 / LuaJIT syntax as well as Lua 5.3 / Fengari.

local json = require "json"

local Game = {}
Game.__index = Game

Game.VERSION = 1
Game.SIZE = 4
Game.TARGET = 2048
Game.MAX_UNDO = 100
Game.DIRECTIONS = { "left", "up", "right", "down" }
Game.MAX_TILE_VALUE = 1073741824

local RNG_MOD = 2147483647
local RNG_MUL = 16807
local RNG_Q = 127773
local RNG_R = 2836
local SEED_RANGE = RNG_MOD - 1

local function normalize_seed(seed)
    local value = tonumber(seed)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        value = 1
    end
    value = math.floor(math.abs(value))
    value = math.floor(value % SEED_RANGE)
    if value == 0 then
        value = SEED_RANGE
    end
    return value
end

local function copy_board(board)
    local copy = {}
    for i = 1, #board do
        copy[i] = board[i]
    end
    return copy
end

local function zero_board(size)
    local board = {}
    for i = 1, size * size do
        board[i] = 0
    end
    return board
end

local function is_integer(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
        and value == math.floor(value)
end

local function is_power_of_two(value)
    if not is_integer(value) or value < 2 then
        return false
    end
    while value > 1 and value % 2 == 0 do
        value = value / 2
    end
    return value == 1
end

local function is_valid_direction(direction)
    return direction == "left" or direction == "up" or direction == "right" or direction == "down"
end

local function is_valid_status(status)
    return status == "playing" or status == "won" or status == "over"
end

-- Returns the number of elements if `tbl` is a dense 1..n sequence, otherwise nil.
local function sequence_length(tbl)
    if type(tbl) ~= "table" then
        return nil
    end
    local count = 0
    for key, _ in pairs(tbl) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
            return nil
        end
        count = count + 1
    end
    for i = 1, count do
        if tbl[i] == nil then
            return nil
        end
    end
    return count
end

local function max_tile_of(board)
    local maximum = 0
    for i = 1, #board do
        if board[i] > maximum then
            maximum = board[i]
        end
    end
    return maximum
end

local function has_moves_on(board, size)
    for i = 1, #board do
        if board[i] == 0 then
            return true
        end
    end
    for row = 1, size do
        for col = 1, size do
            local value = board[(row - 1) * size + col]
            if col < size and board[(row - 1) * size + col + 1] == value then
                return true
            end
            if row < size and board[row * size + col] == value then
                return true
            end
        end
    end
    return false
end

local function valid_board(board, size)
    if sequence_length(board) ~= size * size then
        return false
    end
    local nonzero = 0
    for i = 1, #board do
        local value = board[i]
        if value ~= 0 then
            if not is_power_of_two(value) or value > Game.MAX_TILE_VALUE then
                return false
            end
            nonzero = nonzero + 1
        end
    end
    return nonzero > 0
end

local function line_cells(size, direction, line)
    local cells = {}
    if direction == "left" then
        for i = 1, size do
            cells[i] = { line, i }
        end
    elseif direction == "right" then
        for i = 1, size do
            cells[i] = { line, size - i + 1 }
        end
    elseif direction == "up" then
        for i = 1, size do
            cells[i] = { i, line }
        end
    else
        for i = 1, size do
            cells[i] = { size - i + 1, line }
        end
    end
    return cells
end

-- Pure slide/merge on a copy of the board. The returned transitions are enough for a UI
-- to animate every original tile before rendering the new board.
function Game.slide_board(board, size, direction)
    local new_board = zero_board(size)
    local transitions = {}
    local merged_cells = {}
    local moved = false
    local gained = 0

    for line = 1, size do
        local cells = line_cells(size, direction, line)
        local tiles = {}
        for i = 1, size do
            local row = cells[i][1]
            local col = cells[i][2]
            local index = (row - 1) * size + col
            local value = board[index]
            if value ~= 0 then
                tiles[#tiles + 1] = { value = value, from = index }
            end
        end

        local packed = {}
        local i = 1
        while i <= #tiles do
            if i + 1 <= #tiles and tiles[i].value == tiles[i + 1].value then
                packed[#packed + 1] = {
                    value = tiles[i].value * 2,
                    merged = true,
                    sources = { tiles[i], tiles[i + 1] },
                }
                i = i + 2
            else
                packed[#packed + 1] = {
                    value = tiles[i].value,
                    merged = false,
                    sources = { tiles[i] },
                }
                i = i + 1
            end
        end

        for out_index = 1, #packed do
            local cell = cells[out_index]
            local dest = (cell[1] - 1) * size + cell[2]
            local entry = packed[out_index]
            new_board[dest] = entry.value
            if entry.merged then
                gained = gained + entry.value
                merged_cells[#merged_cells + 1] = dest
            end
            for s = 1, #entry.sources do
                local source = entry.sources[s]
                transitions[#transitions + 1] = {
                    from = source.from,
                    to = dest,
                    value = source.value,
                    merge = entry.merged,
                }
                if source.from ~= dest or entry.merged then
                    moved = true
                end
            end
        end
    end

    return {
        board = new_board,
        moved = moved,
        gained = gained,
        transitions = transitions,
        mergedCells = merged_cells,
    }
end

function Game.new(seed, best)
    local self = setmetatable({}, Game)
    self.version = Game.VERSION
    self.size = Game.SIZE
    self.target = Game.TARGET
    self.best = math.max(0, math.floor(tonumber(best) or 0))
    self:reset(seed)
    return self
end

function Game:reset(seed)
    if seed == nil then
        seed = (os.time() % (SEED_RANGE - 1)) + 1
    end
    self.seed = normalize_seed(seed)
    self.rng = self.seed
    self.board = zero_board(self.size)
    self.score = 0
    self.moves = 0
    self.status = "playing"
    self.wonAcknowledged = false
    self.history = {}
    self:spawnTile()
    self:spawnTile()
end

function Game:nextRandom()
    -- Park-Miller LCG using Schrage's method. Every intermediate value fits in a signed
    -- 32-bit integer, so the sequence is identical on Fengari, Lua 5.1, LuaJIT and Lua 5.3.
    local high = math.floor(self.rng / RNG_Q)
    local low = self.rng % RNG_Q
    self.rng = RNG_MUL * low - RNG_R * high
    if self.rng <= 0 then
        self.rng = self.rng + RNG_MOD
    end
    return self.rng
end

function Game:emptyCells()
    local empty = {}
    for i = 1, #self.board do
        if self.board[i] == 0 then
            empty[#empty + 1] = i
        end
    end
    return empty
end

function Game:spawnTile()
    local empty = self:emptyCells()
    if #empty == 0 then
        return nil
    end
    local pick = (self:nextRandom() - 1) % #empty + 1
    local value = 2
    if self:nextRandom() % 10 == 0 then
        value = 4
    end
    local index = empty[pick]
    self.board[index] = value
    return { index = index, value = value }
end

function Game:maxTile()
    return max_tile_of(self.board)
end

function Game:hasMoves()
    return has_moves_on(self.board, self.size)
end

function Game:canUndo()
    return #self.history > 0
end

function Game:pushHistory()
    if #self.history >= Game.MAX_UNDO then
        table.remove(self.history, 1)
    end
    self.history[#self.history + 1] = {
        board = copy_board(self.board),
        score = self.score,
        rng = self.rng,
        moves = self.moves,
        status = self.status,
        wonAcknowledged = self.wonAcknowledged,
    }
end

function Game:move(direction)
    if self.status ~= "playing" then
        return {
            moved = false,
            gained = 0,
            transitions = {},
            mergedCells = {},
            reason = "game_" .. tostring(self.status),
        }
    end
    if not is_valid_direction(direction) then
        return {
            moved = false,
            gained = 0,
            transitions = {},
            mergedCells = {},
            reason = "invalid_direction",
        }
    end

    local slide = Game.slide_board(self.board, self.size, direction)
    if not slide.moved then
        return {
            moved = false,
            gained = 0,
            transitions = {},
            mergedCells = {},
            reason = "no_change",
        }
    end

    self:pushHistory()
    self.board = slide.board
    self.score = self.score + slide.gained
    if self.score > self.best then
        self.best = self.score
    end
    self.moves = self.moves + 1
    local spawned = self:spawnTile()

    if self:maxTile() >= self.target and not self.wonAcknowledged then
        self.status = "won"
    elseif not self:hasMoves() then
        self.status = "over"
    end

    return {
        moved = true,
        gained = slide.gained,
        transitions = slide.transitions,
        mergedCells = slide.mergedCells,
        spawned = spawned,
    }
end

function Game:continueAfterWin()
    if self.status ~= "won" then
        return false
    end
    self.wonAcknowledged = true
    if self:hasMoves() then
        self.status = "playing"
    else
        self.status = "over"
    end
    return true
end

function Game:undo()
    if #self.history == 0 then
        return false
    end
    local snapshot = table.remove(self.history)
    self.board = snapshot.board
    self.score = snapshot.score
    self.rng = snapshot.rng
    self.moves = snapshot.moves
    self.status = snapshot.status
    self.wonAcknowledged = snapshot.wonAcknowledged
    return true
end

function Game:serialize()
    local history = {}
    for i = 1, #self.history do
        local snapshot = self.history[i]
        history[i] = {
            board = copy_board(snapshot.board),
            score = snapshot.score,
            rng = snapshot.rng,
            moves = snapshot.moves,
            status = snapshot.status,
            wonAcknowledged = snapshot.wonAcknowledged,
        }
    end
    return json.encode({
        version = self.version,
        size = self.size,
        target = self.target,
        seed = self.seed,
        rng = self.rng,
        best = self.best,
        board = copy_board(self.board),
        score = self.score,
        moves = self.moves,
        status = self.status,
        wonAcknowledged = self.wonAcknowledged,
        history = history,
    })
end

local function valid_rng(value)
    return is_integer(value) and value >= 1 and value <= SEED_RANGE
end

local function validate_snapshot(snapshot)
    if type(snapshot) ~= "table" then
        return "history snapshot must be an object"
    end
    if not valid_board(snapshot.board, Game.SIZE) then
        return "invalid board in history"
    end
    if not is_integer(snapshot.score) or snapshot.score < 0 then
        return "invalid score in history"
    end
    if not is_integer(snapshot.moves) or snapshot.moves < 0 then
        return "invalid move count in history"
    end
    if not valid_rng(snapshot.rng) then
        return "invalid random state in history"
    end
    if not is_valid_status(snapshot.status) then
        return "invalid status in history"
    end
    if type(snapshot.wonAcknowledged) ~= "boolean" then
        return "invalid win acknowledgement in history"
    end
    return nil
end

local function validate_state(data)
    if type(data) ~= "table" then
        return "save must be a JSON object"
    end
    if data.version ~= Game.VERSION then
        return "unsupported save version"
    end
    if data.size ~= Game.SIZE or data.target ~= Game.TARGET then
        return "unexpected board size or target"
    end
    if not is_integer(data.seed) or data.seed < 1 or data.seed > SEED_RANGE then
        return "invalid seed"
    end
    if not valid_rng(data.rng) then
        return "invalid random state"
    end
    if not valid_board(data.board, Game.SIZE) then
        return "invalid board"
    end
    if not is_integer(data.score) or data.score < 0 then
        return "invalid score"
    end
    if not is_integer(data.best) or data.best < data.score then
        return "best score is smaller than current score"
    end
    if not is_integer(data.moves) or data.moves < 0 then
        return "invalid move count"
    end
    if not is_valid_status(data.status) then
        return "invalid game status"
    end
    if type(data.wonAcknowledged) ~= "boolean" then
        return "invalid win acknowledgement"
    end
    local history_count = sequence_length(data.history)
    if history_count == nil or history_count > Game.MAX_UNDO then
        return "invalid history"
    end
    for i = 1, history_count do
        local message = validate_snapshot(data.history[i])
        if message then
            return message
        end
    end

    local can_move = has_moves_on(data.board, Game.SIZE)
    if data.status == "playing" and not can_move then
        return "playing state has no legal moves"
    end
    if data.status == "over" and can_move then
        return "game-over state still has legal moves"
    end
    if data.status == "won" and max_tile_of(data.board) < Game.TARGET then
        return "won state does not contain the target tile"
    end
    return nil
end

function Game.load(text)
    if type(text) ~= "string" or #text == 0 or #text > 1024 * 1024 then
        return nil, "save is empty or too large"
    end
    local ok, data = pcall(json.decode, text)
    if not ok then
        return nil, "invalid JSON: " .. tostring(data)
    end
    local message = validate_state(data)
    if message then
        return nil, message
    end

    local self = setmetatable({}, Game)
    self.version = Game.VERSION
    self.size = Game.SIZE
    self.target = Game.TARGET
    self.seed = data.seed
    self.rng = data.rng
    self.best = data.best
    self.board = copy_board(data.board)
    self.score = data.score
    self.moves = data.moves
    self.status = data.status
    self.wonAcknowledged = data.wonAcknowledged
    self.history = {}
    for i = 1, #data.history do
        local snapshot = data.history[i]
        self.history[i] = {
            board = copy_board(snapshot.board),
            score = snapshot.score,
            rng = snapshot.rng,
            moves = snapshot.moves,
            status = snapshot.status,
            wonAcknowledged = snapshot.wonAcknowledged,
        }
    end
    return self
end

return Game
