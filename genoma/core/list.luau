--!strict
-- What the list shows: the applications of the chosen kind that the filter
-- finds, in order, with the processes of the open ones under them.
local g = require("@genoma")
local processes = require("@genoma/processes")
local compositor = require("@genoma/compositor")
local apps = require("@genoma/apps")
local config = require("core/config")
local owners = require("core/owners")
local machine = require("core/machine")

local M = {}

export type Row = {
    key: string,
    group: owners.Group,
    process: owners.Process?,
    depth: number,
}

M.filter = g.signal("")
-- The applications whose processes are shown.
M.opened = g.signal({} :: { [string]: boolean })
-- The pointer is over the list: its order holds, so what is pressed is what
-- was aimed at.
M.held = g.signal(false)

-- The list is made anew each time it is asked for: once a reading.
M.processes = g.computed(function(): { owners.Process } return processes.list end)

M.groups = g.computed(function(): { owners.Group }
    local list = M.processes.value
    if #list == 0 then return {} end
    return owners.build {
        processes = list,
        windows = compositor.windows,
        find = function(name: string) return apps:find(name) end,
        uid = processes.uid,
    }
end)

-- How many rows each kind has, before the filter.
M.counts = g.computed(function(): { [string]: number }
    local out: { [string]: number } = {}
    for _, kind in owners.KINDS do
        local n = 0
        for _, group in M.groups.value do
            if owners.of_kind(group, kind.key) then n += 1 end
        end
        out[kind.key] = n
    end
    return out
end)

-- The kind chosen, or all of them while it holds nothing.
function M.kind(): string
    local kind = config.get("kind")
    if kind == "service" then return kind end
    return if (M.counts.value[kind] or 0) > 0 then kind else "all"
end

-- A processor share as it is told: of the machine, or of one core.
function M.cpu_share(cores: number): number
    return if config.get("share") == "core" then cores else cores / machine.cores.value
end
-- The card's time at its present clock, as the vital sign above has it.
function M.gpu_share(busy: number): number return math.min(1, busy) * machine.gpu_clock.value end

-- By what is written, not by what lies under it: rows that show nothing do
-- not change places over a difference no one can see. The memory parts them.
local function value(group: owners.Group, by: string): number
    if by == "cpu" then return math.round(M.cpu_share(group.cpu) * 1000) end
    if by == "memory" then return group.memory end
    if by == "gpu" then return math.round(M.gpu_share(group.gpu or 0) * 1000) * 1e12 + (group.vram or 0) end
    return math.floor((group.disk or 0) / 1024)
end

local order: { [string]: number } = {}
local ordered_by = ""

M.rows = g.computed(function(): { Row }
    local kind, by, text = M.kind(), config.get("sort"), string.lower(M.filter.value)
    local shown: { owners.Group } = {}
    for _, group in M.groups.value do
        if owners.of_kind(group, kind) and owners.matches(group, text) then table.insert(shown, group) end
    end
    local holding = M.held.value and ordered_by == by
    ordered_by = by
    -- What is called so, before what only has it in a command.
    local function named(group: owners.Group): boolean
        return text ~= "" and string.find(string.lower(group.name), text, 1, true) ~= nil
    end
    table.sort(shown, function(a, b)
        if named(a) ~= named(b) then return named(a) end
        if holding then
            local x, y = order[a.key] or math.huge, order[b.key] or math.huge
            if x ~= y then return x < y end
        end
        if by ~= "name" then
            local x, y = value(a, by), value(b, by)
            if x ~= y then return x > y end
            if a.memory ~= b.memory then return a.memory > b.memory end
        end
        local x, y = string.lower(a.name), string.lower(b.name)
        return if x ~= y then x < y else a.key < b.key
    end)
    order = {}
    local out: { Row } = {}
    for i, group in shown do
        order[group.key] = i
        table.insert(out, { key = group.key, group = group, process = nil, depth = 0 })
        -- Found by one of its processes: that one is shown, open or not.
        local inside = text ~= "" and not string.find(string.lower(group.name), text, 1, true)
        if inside or M.opened.value[group.key] then
            for _, leaf in owners.tree(group) do
                if inside and not owners.process_matches(leaf.process, text) then continue end
                table.insert(out, {
                    key = group.key .. "/" .. leaf.process.pid .. "." .. leaf.process.started,
                    group = group,
                    process = leaf.process,
                    depth = if inside then 0 else leaf.depth,
                })
            end
        end
    end
    return out
end)

function M.toggle(key: string)
    local next_ = table.clone(g.untracked(function() return M.opened.value end))
    next_[key] = if next_[key] then nil else true
    M.opened.value = next_
end

-- ---- Closing ---------------------------------------------------------------------

-- What went wrong with the last one, for a moment.
M.failed = g.signal("")

export type What = "term" | "kill" | "stop" | "continue"

function M.targets(row: Row, what: What): { owners.Process }
    if row.process then return { row.process } end
    return if what == "term" then row.group.roots else row.group.processes
end

local NAMES = { term = "-TERM", kill = "-KILL", stop = "-STOP", continue = "-CONT" }

function M.signal(row: Row, what: What)
    local theirs: { string } = {}
    M.failed.value = ""
    for _, p in M.targets(row, what) do
        if p.uid == processes.uid then
            local ok, why = processes:signal(p.pid, p.started, what)
            if not ok and why then
                -- One of many that ended with the others is no failure.
                if not string.find(why, "ended") and not string.find(why, "No such process") then M.failed.value = why end
            end
        else
            table.insert(theirs, tostring(p.pid))
        end
    end
    if #theirs == 0 then return end
    -- Another user's: polkit asks, through the desktop's agent.
    local command = { "pkexec", "kill", NAMES[what] }
    for _, pid in theirs do table.insert(command, pid) end
    g.process {
        command = command,
        on_exit = function(code: number)
            -- 126: the question was dismissed.
            if code ~= 0 and code ~= 126 then M.failed.value = "Not allowed, or already ended" end
        end,
    }
end

-- ---- The readings -----------------------------------------------------------------

g.effect(function() processes:watch(true, config.get("interval")) end)
g.watch(function() return M.groups.value end, function(groups: { owners.Group })
    if #groups > 0 then machine.read() end
end)

return M
