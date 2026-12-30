-- Terminal front-end for Lua 2048. Works with Fengari, Lua 5.1+ and LuaJIT.
-- Messages are in English so they stay readable on consoles with a non-UTF-8 code page.

local Game = require "game"
local Hint = require "hint"

local Cli = {}

local CELL_WIDTH = 8
local RESET = "\27[0m"

local colors = {
    [0] = { "\27[48;2;29;71;61m", "\27[38;2;29;71;61m" },
    [2] = { "\27[48;2;244;234;216m", "\27[38;2;23;63;53m" },
    [4] = { "\27[48;2;237;224;196m", "\27[38;2;23;63;53m" },
    [8] = { "\27[48;2;242;192;121m", "\27[38;2;23;63;53m" },
    [16] = { "\27[48;2;233;169;90m", "\27[38;2;255;250;240m" },
    [32] = { "\27[48;2;233;140;107m", "\27[38;2;255;250;240m" },
    [64] = { "\27[48;2;221;110;87m", "\27[38;2;255;250;240m" },
    [128] = { "\27[48;2;159;199;165m", "\27[38;2;20;58;49m" },
    [256] = { "\27[48;2;109;179;164m", "\27[38;2;255;250;240m" },
    [512] = { "\27[48;2;90;146;184m", "\27[38;2;255;250;240m" },
    [1024] = { "\27[48;2;91;117;168m", "\27[38;2;255;250;240m" },
    [2048] = { "\27[48;2;232;184;108m", "\27[38;2;23;63;53m" },
}

local function tile_colors(value)
    if colors[value] then
        return colors[value][1], colors[value][2]
    end
    return "\27[48;2;60;58;99m", "\27[38;2;241;194;125m"
end

local function print_help()
    print("lua-2048 - 2048 game with a pure Lua rules engine")
    print("")
    print("Usage: fengari main.lua [options]")
    print("  --plain       no colours and no screen clearing (good for pipes/logs)")
    print("  --seed N      start a new game with seed N")
    print("  --no-save     do not read or write 2048-save.json")
    print("  --save FILE   use a custom save file")
    print("  --script FILE replay commands from a text file (one per line)")
    print("  --help        show this help")
    print("")
    print("Interactive on Windows: node play.js  (Fengari + Node readline wrapper)")
    print("Interactive with native Lua/LuaJIT: lua main.lua")
    print("")
    print("Commands: w/a/s/d or arrow keys + Enter, u undo, h hint, n new game,")
    print("          c continue after 2048, q quit.")
end

local function trim(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function read_file(path)
    if type(__readfile) == "function" then
        return __readfile(path)
    end
    if type(io) ~= "table" or type(io.open) ~= "function" then
        return nil
    end
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local content = file:read("*a")
    file:close()
    return content
end

local function write_file(path, content)
    if type(__writefile) == "function" then
        return __writefile(path, content) and true or false
    end
    if type(io) ~= "table" or type(io.open) ~= "function" then
        return false
    end
    local file = io.open(path, "wb")
    if not file then
        return false
    end
    file:write(content)
    file:close()
    return true
end

local function parse_args(argv)
    local options = { plain = false, save = true, path = "2048-save.json", seed = nil, script = nil }
    local i = 1
    while argv and argv[i] ~= nil do
        local item = argv[i]
        if item == "--plain" then
            options.plain = true
        elseif item == "--no-save" then
            options.save = false
        elseif item == "--help" or item == "-h" then
            options.help = true
        elseif item == "--seed" then
            i = i + 1
            options.seed = tonumber(argv[i])
            if options.seed == nil then
                options.error = "--seed needs a number"
            end
        elseif item == "--save" then
            i = i + 1
            if argv[i] == nil then
                options.error = "--save needs a file name"
            else
                options.path = argv[i]
            end
        elseif item == "--script" then
            i = i + 1
            if argv[i] == nil then
                options.error = "--script needs a file name"
            else
                options.script = argv[i]
            end
        else
            options.error = "unknown option: " .. tostring(item)
        end
        i = i + 1
    end
    if options.plain then
        options.colors = false
        options.clear = false
    else
        options.colors = os.getenv("NO_COLOR") == nil
        options.clear = true
    end
    return options
end

local function make_input_source(options)
    if options.script then
        local content = read_file(options.script)
        if not content then
            return nil, "cannot read script file: " .. tostring(options.script)
        end
        local lines = {}
        for line in (content .. "\n"):gmatch("(.-)\r?\n") do
            lines[#lines + 1] = line
        end
        local index = 0
        return function()
            index = index + 1
            return lines[index]
        end
    end
    if type(__readline) == "function" then
        return function() return __readline() end
    end
    if type(io) == "table" and type(io.read) == "function" then
        return function() return io.read("*l") end
    end
    return nil, "this Lua runtime has no interactive input (fengari-node-cli lacks io.read)"
end

local function draw_cell(value, options)
    if value == 0 then
        if not options.colors then
            return "        "
        end
        return "\27[48;2;29;71;61m        " .. RESET
    end
    local text = string.format("%" .. CELL_WIDTH .. "s", tostring(value))
    if options.colors then
        local background, foreground = tile_colors(value)
        return background .. foreground .. "\27[1m" .. text .. RESET
    end
    return text
end

local function render(game, options, message, hint_direction)
    if options.clear then
        io.write("\27[2J\27[H")
    end
    local title = "  2048  ·  LUA EDITION"
    if options.colors then
        io.write("\27[1m\27[38;2;22;59;49m" .. title .. RESET .. "\n\n")
        io.write(string.format("  Score: \27[1m%d\27[0m    Best: \27[1m%d\27[0m    Moves: %d    Seed: #%d\n\n",
            game.score, game.best, game.moves, game.seed))
    else
        print(title)
        print(string.format("  Score: %d    Best: %d    Moves: %d    Seed: #%d", game.score, game.best, game.moves, game.seed))
        print("")
    end

    local border = "  +" .. string.rep("-", CELL_WIDTH + 3) .. "+" .. string.rep("-", CELL_WIDTH + 3) .. "+"
        .. string.rep("-", CELL_WIDTH + 3) .. "+" .. string.rep("-", CELL_WIDTH + 3) .. "+"
    if not options.colors then
        print(border)
    end
    for row = 1, 4 do
        io.write("  | ")
        for col = 1, 4 do
            io.write(draw_cell(game.board[(row - 1) * 4 + col], options))
            io.write(" ")
            if not options.colors then
                io.write("|")
            end
        end
        io.write("\n")
        if not options.colors then
            print(border)
        end
    end
    print("")
    if message and #message > 0 then
        if options.colors then
            io.write("\27[38;2;135;92;40m  " .. message .. RESET .. "\n")
        else
            print("  " .. message)
        end
    end
    if hint_direction then
        if options.colors then
            io.write("\27[38;2;31;108;86m  Hint: try " .. hint_direction .. RESET .. "\n")
        else
            print("  Hint: try " .. hint_direction)
        end
    end
    if game.status == "won" and not game.wonAcknowledged then
        if options.colors then
            io.write("\27[1m\27[38;2;177;122;36m  You made 2048!  c = keep going   n = new game   u = undo\27[0m\n")
        else
            print("  You made 2048!  c = keep going   n = new game   u = undo")
        end
    elseif game.status == "over" then
        if options.colors then
            io.write("\27[1m\27[38;2;168;72;60m  No moves left.  u = undo   n = new game\27[0m\n")
        else
            print("  No moves left.  u = undo   n = new game")
        end
    else
        print("  w/a/s/d or arrow keys + Enter  ·  u undo  ·  h hint  ·  n new  ·  q quit")
    end
    io.flush()
end

local function normalize_command(line)
    local raw = trim(line or "")
    if raw:find("\27", 1, true) then
        local keys = raw:gsub("\27", ""):gsub("%[", ""):gsub("%]", ""):gsub("O", "")
        if keys == "A" then
            return "up"
        elseif keys == "B" then
            return "down"
        elseif keys == "C" then
            return "right"
        elseif keys == "D" then
            return "left"
        end
    end
    local lowered = raw:lower()
    if lowered == "" then
        return ""
    end
    -- Arrow keys read as ESC [ A/B/C/D on a line-based terminal.
    if lowered == "w" or lowered == "up" then
        return "up"
    elseif lowered == "s" or lowered == "down" then
        return "down"
    elseif lowered == "d" or lowered == "right" then
        return "right"
    elseif lowered == "a" or lowered == "left" then
        return "left"
    end
    return lowered
end

local function fresh_seed()
    local candidate = (os.time() * 7919 + math.floor((os.clock() % 1) * 1000000)) % 2147483640 + 1
    return candidate
end

function Cli.run(argv)
    local options = parse_args(argv)
    if options.help then
        print_help()
        return 0
    end
    if options.error then
        print("Error: " .. options.error)
        print("Run with --help for usage.")
        return 2
    end

    local game
    local loaded_note = nil
    if options.save and options.seed == nil then
        local saved = read_file(options.path)
        if saved then
            local loaded, err = Game.load(saved)
            if loaded then
                game = loaded
                loaded_note = "Loaded " .. options.path
            else
                loaded_note = "Ignored invalid save (" .. tostring(err) .. ")"
            end
        end
    end
    if not game then
        game = Game.new(options.seed or fresh_seed())
    end

    print_help()
    print("")
    print("Starting 2048. Press Enter after each command.")
    if loaded_note then
        print(loaded_note)
    end
    io.flush()

    local next_line, input_error = make_input_source(options)
    if not next_line then
        print("Error: " .. tostring(input_error))
        print("Use `node play.js` (Fengari + Node wrapper) or `lua main.lua` with native Lua/LuaJIT.")
        return 1
    end

    local message = loaded_note or ""
    local hint_direction = nil
    while true do
        render(game, options, message, hint_direction)
        if options.clear then
            io.write("  > ")
        else
            io.write("> ")
        end
        io.flush()
        local line = next_line()
        if line == nil then
            print("")
            break
        end
        local command = normalize_command(line)
        message = ""
        hint_direction = nil
        if command == "" then
            message = hint_direction or ""
        elseif command == "q" or command == "quit" or command == "exit" then
            break
        elseif command == "left" or command == "right" or command == "up" or command == "down" then
            local result = game:move(command)
            if result.moved then
                message = "Moved " .. command
                if result.gained > 0 then
                    message = message .. "  (+ " .. result.gained .. ")"
                end
            else
                message = "That move changes nothing"
            end
        elseif command == "u" or command == "undo" then
            if game:undo() then
                message = "Undid the last move"
            else
                message = "Nothing to undo"
            end
        elseif command == "h" or command == "hint" then
            local direction = Hint.best_move(game)
            if direction then
                hint_direction = direction
                message = "Suggested move: " .. direction
            elseif game.status == "won" and not game.wonAcknowledged then
                message = "Win prompt is open: press c to continue or n for a new game"
            elseif game.status == "over" then
                message = "No moves left: press u to undo or n for a new game"
            else
                message = "No suggestion available"
            end
        elseif command == "c" or command == "continue" then
            if game:continueAfterWin() then
                message = "Continuing past 2048"
            else
                message = "Nothing to continue"
            end
        elseif command == "n" or command == "new" then
            local keep_best = game.best
            game = Game.new(fresh_seed(), keep_best)
            message = "New game started (seed #" .. game.seed .. ")"
        elseif command == "s" or command == "save" then
            if options.save then
                if write_file(options.path, game:serialize()) then
                    message = "Saved to " .. options.path
                else
                    message = "Could not write " .. options.path
                end
            else
                message = "Saving is disabled (--no-save)"
            end
        elseif command == "?" or command == "help" then
            print_help()
            io.flush()
            message = ""
        else
            message = "Unknown command. Use w/a/s/d, u, h, n, c, s or q."
        end

        if options.save and command ~= "q" and command ~= "quit" and command ~= "exit" and command ~= "?" and command ~= "help" then
            write_file(options.path, game:serialize())
        end
    end
    if options.save then
        if write_file(options.path, game:serialize()) then
            print("Progress saved to " .. options.path)
        else
            print("Could not save progress to " .. options.path)
        end
    end
    return 0
end

return Cli
