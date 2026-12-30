--!strict
-- systemd's services, the user's and the machine's, asked of `systemctl` while
-- their page is on show. What each uses is the sum of its processes, already
-- read.
local g = require("@genoma")
local config = require("core/config")
local list = require("core/list")
local owners = require("core/owners")

local M = {}

export type Service = {
    key: string, -- "user:x.service"
    unit: string,
    scope: string, -- "user" | "system"
    name: string,
    description: string,
    state: string, -- "failed" | "running" | "done" | "starting" | "stopping" | "stopped"
    enabled: string, -- "enabled" | "disabled" | "static" | "masked"…, "" when not known
    cpu: number,
    memory: number,
    vital: boolean,
}
export type Row = { key: string, service: Service, line: string?, index: number }

-- Seconds between two askings, beside the one after each action.
local EVERY = 5

type Asked = { units: { any }, files: { [string]: string } }
local asked = g.signal({} :: { [string]: Asked })
M.known = g.signal(false)

M.opened = g.signal("")
M.log = g.signal({} :: { string })

function M.on_show(): boolean return config.get("kind") == "service" end

local function ask(command: { string }, done: ({ any }) -> ())
    local lines: { string } = {}
    g.process {
        command = command,
        on_line = function(line: string) table.insert(lines, line) end,
        on_exit = function()
            local ok, parsed = pcall(g.json.decode, table.concat(lines, "\n"))
            done(if ok and type(parsed) == "table" then parsed else {})
        end,
    }
end

function M.refresh()
    for _, scope in { "system", "user" } do
        local base = if scope == "user" then { "systemctl", "--user" } else { "systemctl" }
        local function with(...: string): { string }
            local c = table.clone(base)
            for _, a in { ... } do table.insert(c, a) end
            return c
        end
        ask(with("list-units", "--type=service", "--all", "--no-pager", "--output=json"), function(units)
            ask(with("list-unit-files", "--type=service", "--no-pager", "--output=json"), function(files)
                local enabled: { [string]: string } = {}
                for _, f in files do enabled[f.unit_file] = f.state end
                local next_ = table.clone(g.untracked(function() return asked.value end))
                next_[scope] = { units = units, files = enabled }
                g.batch(function()
                    asked.value = next_
                    M.known.value = next_.user ~= nil and next_.system ~= nil
                end)
            end)
        end)
    end
end

local STATES: { [string]: string } = { failed = "failed", activating = "starting", deactivating = "stopping", reloading = "starting", inactive = "stopped" }
local ORDER: { [string]: number } = { failed = 1, starting = 2, stopping = 2, running = 3, done = 4, stopped = 5 }
-- Without one of these there is no session.
local VITAL = { "^dbus", "^greetd", "^sddm", "^gdm", "^lightdm", "^ly", "^systemd%-logind", "^user@", "^getty@" }

local function made(scope: string, unit: string, description: string, state: string, enabled: string, used: any): Service
    local key = scope .. ":" .. unit
    local vital = false
    for _, v in VITAL do
        if string.find(unit, v) then vital = true end
    end
    return {
        key = key,
        unit = unit,
        scope = scope,
        name = owners.unit_label(unit),
        description = description,
        state = state,
        enabled = enabled,
        cpu = if used then used.cpu else 0,
        memory = if used then used.memory else 0,
        vital = vital,
    }
end

M.all = g.computed(function(): { Service }
    if not M.on_show() then return {} end
    local use = owners.units(list.processes.value)
    local out: { Service } = {}
    for scope, a in asked.value do
        local seen: { [string]: boolean } = {}
        for _, u in a.units do
            seen[u.unit] = true
            -- One that something names and nobody installed.
            if u.load ~= "not-found" then
                local state = if u.active == "active" then (if u.sub == "running" then "running" else "done") else STATES[u.active] or u.active
                table.insert(out, made(scope, u.unit, u.description or "", state, a.files[u.unit] or a.files[(string.gsub(u.unit, "@.*%.", "@."))] or "",
                    use[scope .. ":" .. u.unit]))
            end
        end
        -- What is installed and was never started. Not a template ("x@"),
        -- which starts only with a name, nor what only others start.
        for unit, state in a.files do
            if not seen[unit] and not string.find(unit, "@%.") and (state == "enabled" or state == "disabled") then
                table.insert(out, made(scope, unit, "", "stopped", state, nil))
            end
        end
    end
    return out
end)

local function matches(s: Service, text: string): boolean
    if text == "" then return true end
    -- "failed", "user", "enabled" find what is so.
    if text == s.state or text == s.scope or text == s.enabled then return true end
    return string.find(string.lower(s.unit), text, 1, true) ~= nil or string.find(string.lower(s.description), text, 1, true) ~= nil
end

M.rows = g.computed(function(): { Row }
    local text, by = string.lower(list.filter.value), config.get("sort")
    local shown: { Service } = {}
    for _, s in M.all.value do
        if matches(s, text) then table.insert(shown, s) end
    end
    table.sort(shown, function(a, b)
        local x, y = 0, 0
        if by == "cpu" then x, y = math.round(list.cpu_share(a.cpu) * 1000), math.round(list.cpu_share(b.cpu) * 1000)
        elseif by == "memory" then x, y = a.memory, b.memory end
        -- What has failed is never far down.
        if (a.state == "failed") ~= (b.state == "failed") then return a.state == "failed" end
        if x ~= y then return x > y end
        if by ~= "name" and ORDER[a.state] ~= ORDER[b.state] then return (ORDER[a.state] or 9) < (ORDER[b.state] or 9) end
        local p, q = string.lower(a.name), string.lower(b.name)
        return if p ~= q then p < q else a.key < b.key
    end)
    local out: { Row } = {}
    for _, s in shown do
        table.insert(out, { key = s.key, service = s, line = nil, index = 0 })
        if M.opened.value == s.key then
            for i, line in M.log.value do table.insert(out, { key = s.key .. "/" .. i, service = s, line = line, index = i }) end
        end
    end
    return out
end)

-- ---- One of them --------------------------------------------------------------------

local LINES = 8
local reading = 0
function M.toggle(s: Service)
    reading += 1
    local this = reading
    if g.untracked(function() return M.opened.value end) == s.key then
        M.opened.value = ""
        return
    end
    M.log.value = {}
    M.opened.value = s.key
    local lines: { string } = {}
    g.process {
        command = { "journalctl", if s.scope == "user" then "--user-unit" else "--unit", s.unit, "-n", tostring(LINES), "-o", "short", "--no-hostname", "--no-pager", "-q" },
        on_line = function(line: string) table.insert(lines, line) end,
        on_exit = function()
            if this ~= reading then return end
            M.log.value = if #lines > 0 then lines else { "Nothing in the log" }
        end,
    }
end

export type What = "start" | "stop" | "restart" | "enable" | "disable"
-- The machine's own ask for the password themselves, through polkit's agent.
function M.act(s: Service, what: What)
    local why = ""
    local command = if s.scope == "user" then { "systemctl", "--user", what, s.unit } else { "systemctl", what, s.unit }
    list.failed.value = ""
    g.process {
        command = command,
        on_error_line = function(line: string)
            if why == "" and not string.find(line, "^Created symlink") and not string.find(line, "^Removed") then why = line end
        end,
        on_exit = function(code: number)
            if code ~= 0 then list.failed.value = if why ~= "" then why else "systemctl refused" end
            M.refresh()
        end,
    }
end

local timer: any = nil
g.watch(M.on_show, function(on: boolean)
    if timer then timer:stop() end
    timer = nil
    if on then
        M.refresh()
        timer = g.timer { every = EVERY, on_tick = M.refresh }
    end
end)
if g.untracked(M.on_show) then
    M.refresh()
    timer = g.timer { every = EVERY, on_tick = M.refresh }
end

return M
