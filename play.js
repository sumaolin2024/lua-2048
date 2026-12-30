#!/usr/bin/env node
// Optional interactive terminal launcher for Windows users of fengari-node-cli.
// The game itself is still main.lua + src/*.lua; this wrapper only supplies the missing
// synchronous stdin reader that fengari-node-cli does not expose to Lua's io library.
'use strict';

const fs = require('fs');
const path = require('path');
const childProcess = require('child_process');

function loadDependency(name) {
    try {
        return require(name);
    } catch (error) {
        // Fall back to the copy bundled with the global fengari-node-cli install.
    }
    let globalRoot = '';
    try {
        globalRoot = childProcess.execFileSync('npm', ['root', '-g'], {
            encoding: 'utf8',
            shell: true,
            stdio: ['ignore', 'pipe', 'ignore'],
        }).trim();
    } catch (error) {
        globalRoot = '';
    }
    const candidates = [];
    if (globalRoot) {
        candidates.push(path.join(globalRoot, 'fengari-node-cli', 'node_modules', name));
        candidates.push(path.join(globalRoot, name));
    }
    for (const candidate of candidates) {
        if (fs.existsSync(candidate)) {
            return require(candidate);
        }
    }
    throw new Error('Cannot find the "' + name + '" package. Install fengari-node-cli globally or run npm install fengari.');
}

function readLineSync() {
    const bytes = [];
    for (;;) {
        const buffer = Buffer.alloc(1);
        let count;
        try {
            count = fs.readSync(0, buffer, 0, 1, null);
        } catch (error) {
            if (error.code === 'EAGAIN') {
                continue;
            }
            return null;
        }
        if (count === 0) {
            return bytes.length === 0 ? null : Buffer.from(bytes).toString('utf8');
        }
        if (buffer[0] === 10) {
            break;
        }
        if (buffer[0] !== 13) {
            bytes.push(buffer[0]);
        }
    }
    return Buffer.from(bytes).toString('utf8');
}

let fengari;
try {
    fengari = loadDependency('fengari');
} catch (error) {
    console.error(String(error.message || error));
    process.exit(1);
}

const { lua, lauxlib, lualib, to_luastring } = fengari;
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

// Lua gets a global __readline() function; src/cli.lua prefers it over io.read when present.
const nativeReadline = function(L) {
    const line = readLineSync();
    if (line === null) {
        lua.lua_pushnil(L);
    } else {
        lua.lua_pushstring(L, to_luastring(line));
    }
    return 1;
};
lua.lua_pushcfunction(L, nativeReadline);
lua.lua_setglobal(L, to_luastring('__readline'));

// fengari-node-cli does not expose io.open/io.read, so the wrapper also supplies file helpers.
const nativeReadFile = function(L) {
    const filePath = lua.lua_tojsstring(L, 1);
    try {
        const content = fs.readFileSync(filePath, 'utf8');
        lua.lua_pushstring(L, to_luastring(content));
        return 1;
    } catch (error) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, to_luastring(String(error.message || error)));
        return 2;
    }
};
lua.lua_pushcfunction(L, nativeReadFile);
lua.lua_setglobal(L, to_luastring('__readfile'));

const nativeWriteFile = function(L) {
    const filePath = lua.lua_tojsstring(L, 1);
    const content = lua.lua_tojsstring(L, 2);
    try {
        fs.mkdirSync(path.dirname(path.resolve(filePath)), { recursive: true });
        fs.writeFileSync(filePath, content, 'utf8');
        lua.lua_pushboolean(L, 1);
        return 1;
    } catch (error) {
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, to_luastring(String(error.message || error)));
        return 2;
    }
};
lua.lua_pushcfunction(L, nativeWriteFile);
lua.lua_setglobal(L, to_luastring('__writefile'));

// Build the same arg table that the stand-alone Lua interpreter provides.
const scriptArgs = process.argv.slice(2);
lua.lua_createtable(L, scriptArgs.length, 0);
for (let i = 0; i < scriptArgs.length; i += 1) {
    lua.lua_pushstring(L, to_luastring(scriptArgs[i]));
    lua.lua_rawseti(L, -2, i + 1);
}
lua.lua_setglobal(L, to_luastring('arg'));

process.chdir(__dirname);
const mainPath = path.join(__dirname, 'main.lua');
const loadStatus = lauxlib.luaL_loadfile(L, to_luastring(mainPath));
if (loadStatus !== lua.LUA_OK) {
    console.error(lua.lua_tojsstring(L, -1));
    process.exit(1);
}
const callStatus = lua.lua_pcall(L, 0, 0, 0);
if (callStatus !== lua.LUA_OK) {
    console.error(lua.lua_tojsstring(L, -1));
    process.exit(1);
}
