--!strict
-- What the person chose: ~/.config/soma/config.json, each key a signal a
-- binding follows. Keys it does not know (a newer Soma's) stay in the file.
local g = require("@genoma")

local M = {}

local dir = (g.env("XDG_CONFIG_HOME") or ((g.env("HOME") or "") .. "/.config")) .. "/soma"
M.path = dir .. "/config.json"

M.defaults = {
    -- Seconds between two readings.
    interval = 2,
    -- A process's processor share: of the whole machine, or of one core.
    share = "machine",
    -- What the list is ordered by.
    sort = "cpu",
    -- The kind it shows (core/owners.luau).
    kind = "all",
} :: { [string]: any }

local CHOICES: { [string]: { any } } = {
    interval = { 1, 2, 5 },
    share = { "machine", "core" },
    sort = { "name", "cpu", "memory", "gpu", "disk" },
    kind = { "all", "app", "game", "background", "system", "kernel", "service" },
}

local file = g.file { path = M.path, watch = false }

local function valid(key: string, value: any): boolean
    if type(value) ~= type(M.defaults[key]) then return false end
    local choices = CHOICES[key]
    return choices == nil or table.find(choices, value) ~= nil
end

local kept: { [string]: any } = {}
local signals: { [string]: any } = {}
do
    if file.text then
        local ok, parsed = pcall(g.json.decode, file.text)
        if ok and type(parsed) == "table" then kept = parsed end
    end
    for key, default in M.defaults do
        local value = kept[key]
        if not valid(key, value) then value = default end
        signals[key] = g.signal(value)
    end
end

function M.get(key: string): any return signals[key].value end

local saving: any = nil
function M.set(key: string, value: any)
    if not valid(key, value) then return end
    signals[key].value = value
    if saving then saving:stop() end
    saving = g.after(0.4, function()
        saving = nil
        local out = table.clone(kept)
        for k, s in signals do out[k] = g.untracked(function() return s.value end) end
        file:write(g.json.encode(out, true))
    end)
end

return M
