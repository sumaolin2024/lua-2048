-- Entry point for the terminal version:
--   fengari main.lua
--   fengari main.lua --seed 2026 --plain --no-save

package.path = "src/?.lua;src/?/init.lua;" .. package.path

local Cli = require "cli"
os.exit(Cli.run(arg))
