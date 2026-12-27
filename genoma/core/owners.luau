--!strict
-- Which application each process belongs to, and of what kind it is
-- (docs/plan.md §3, §4). Nothing here reads the machine: it is given the
-- processes, the windows and a way to find a desktop entry, so a recorded
-- machine tests it (tests/owners.sh).

local M = {}

export type Process = { [string]: any }
export type Group = {
    key: string,
    name: string,
    icon: string,
    kind: string, -- "app" | "game" | "background" | "system" | "kernel"
    processes: { Process },
    -- The ones closing it means: those with its windows, else its topmost.
    roots: { Process },
    windowed: boolean,
    cpu: number,
    memory: number,
    -- nil where the kernel says it of none of its processes.
    gpu: number?,
    vram: number?,
    disk: number?,
    -- Closing it ends the session.
    vital: boolean,
}

-- The kinds in the order the chips have.
M.KINDS = {
    { key = "all", label = "All" },
    { key = "app", label = "Apps" },
    { key = "game", label = "Games" },
    { key = "background", label = "Background" },
    { key = "system", label = "System" },
    { key = "kernel", label = "Kernel" },
}

-- Whose windows are other programs' (X11's come through them), and whose
-- children are not theirs: what a compositor starts stands on its own.
local COMPOSITORS = {
    stroma = true, niri = true, Hyprland = true, umbriel = true, sway = true, ["kwin_wayland"] = true, ["gnome-shell"] = true,
    Xwayland = true, ["xwayland-satell"] = true,
}
local VITAL = {
    systemd = true, ["(sd-pam)"] = true, ["dbus-broker"] = true, ["dbus-broker-lau"] = true, ["dbus-daemon"] = true,
    greetd = true, sddm = true, ["systemd-logind"] = true,
}
for name in COMPOSITORS do VITAL[name] = true end

-- What runs other programs: their own name says nothing of what it runs.
local RUNNERS = {
    sh = true, bash = true, zsh = true, fish = true, dash = true, python = true, python3 = true, node = true, perl = true,
    ruby = true, java = true, genoma = true, electron = true, env = true, bwrap = true, wine = true,
}

local function base(path: string): string return string.match(path, "([^/]+)/*$") or path end

-- systemd writes "-" in a unit's name as "\x2d".
local function unescape(s: string): string
    return (string.gsub(s, "\\x(%x%x)", function(h) return string.char(tonumber(h, 16) :: number) end))
end

-- The unit a process runs in ("firefox.service"), and whether it says more
-- than "this login": the session's own scope holds whatever the shell starts.
function M.unit(cgroup: string): (string, boolean)
    local last = ""
    for part in string.gmatch(cgroup, "[^/]+") do
        if string.find(part, "%.service$") or string.find(part, "%.scope$") then
            -- The user's own systemd holds every one of the user's services.
            if not string.find(part, "^user@%d+%.service$") then last = part end
        end
    end
    local shared = last == "" or last == "init.scope" or string.find(last, "^session%-") ~= nil
    return last, not shared
end

-- What an application's unit may be called in its desktop entry:
-- app-<id>@autostart.service, app-<launcher>-<id>-<random>.scope.
function M.unit_names(unit: string): { string }
    local s = unescape(unit)
    s = (string.gsub(string.gsub(s, "%.service$", ""), "%.scope$", ""))
    if string.sub(s, 1, 4) ~= "app-" then return {} end
    s = (string.gsub(string.sub(s, 5), "@[^@]*$", ""))
    local out = { s }
    local bare = string.match(s, "^(.+)%-%w+$")
    if bare then table.insert(out, bare) end
    for _, from in table.clone(out) do
        local rest = string.match(from, "^%w+%-(.+)$")
        if rest then table.insert(out, rest) end
    end
    return out
end

-- A service by a name a person reads.
function M.unit_label(unit: string): string
    local s = unescape(unit)
    s = (string.gsub(string.gsub(s, "%.service$", ""), "%.scope$", ""))
    s = (string.gsub(s, "@.*$", ""))
    s = (string.gsub(s, "^dbus%-:[%d%.]+%-", ""))
    s = (string.gsub(s, "^app%-", ""))
    return s
end

-- What a process is called: what it runs rather than what runs it.
function M.name(p: Process): string
    if RUNNERS[p.name] and #p.command > 1 then
        for i = 2, #p.command do
            local a = p.command[i]
            -- What follows is a script's text, not its file.
            if a == "-c" or a == "-e" or string.find(a, "%s") then return p.name end
            if string.sub(a, 1, 1) ~= "-" then
                local b = base(a)
                -- An app of the suite is run from its folder's "genoma".
                if b == "genoma" then b = base((string.gsub(a, "/genoma/*$", ""))) end
                return if string.find(a, "/") and #b < 40 then b else p.name
            end
        end
        return p.name
    end
    -- The kernel cuts a name at fifteen letters; the command has it whole.
    local first = p.command[1]
    if first and #p.name == 15 then
        local b = base(first)
        if string.sub(b, 1, 15) == p.name then return b end
    end
    return p.name
end

local function steam_game(p: Process): string?
    for i, a in p.command do
        if a == "SteamLaunch" then
            local id = string.match(p.command[i + 1] or "", "^AppId=(%d+)$")
            if id then return id end
        end
    end
    return nil
end

local function is_game(entry: any): boolean
    return entry ~= nil and entry.categories ~= nil and table.find(entry.categories, "Game") ~= nil
        and not string.find(string.lower(entry.id), "^steam$") and table.find(entry.categories, "PackageManager") == nil
end

-- t: processes, windows { { app_id, title, pid } }, find(name) → a desktop
-- entry or nil, uid (whose this is).
function M.build(t: { processes: { Process }, windows: { any }, find: (string) -> any, uid: number }): { Group }
    local by_pid: { [number]: Process } = {}
    for _, p in t.processes do by_pid[p.pid] = p end

    local found: { [string]: any } = {}
    local function entry_of(name: string): any
        if name == "" then return nil end
        local e = found[name]
        if e == nil then
            e = t.find(name) or false
            found[name] = e
        end
        return if e then e else nil
    end

    -- The windows, by their process and by their application.
    local window_of: { [number]: any } = {}
    local windowed: { [string]: boolean } = {}
    local titles: { [string]: string } = {}
    local function app_key(id: string): string
        local e = entry_of(id)
        return "app:" .. (if e then e.id else id)
    end
    for _, w in t.windows do
        local id = w.app_id or ""
        if id ~= "" then
            local game = string.match(id, "^steam_app_(%d+)$")
            local key = if game then "game:" .. game else app_key(id)
            windowed[key] = true
            if w.title and w.title ~= "" then titles[key] = w.title end
            local owner = w.pid and by_pid[w.pid]
            if owner and not COMPOSITORS[owner.name] then window_of[owner.pid] = { key = key, id = id } end
        end
    end

    -- Each process's group, its parent's when nothing says otherwise.
    local key_of: { [number]: string } = {}
    local entries: { [string]: any } = {}
    local labels: { [string]: string } = {}
    local function resolve(p: Process, depth: number): string
        local known = key_of[p.pid]
        if known then return known end
        local key: string? = nil
        local parent = by_pid[p.parent]
        local unit, own_unit = M.unit(p.cgroup)
        if p.kernel then
            key = "kernel:" .. (string.match(p.name, "^([^/]+)") or p.name)
            labels[key :: string] = string.match(p.name, "^([^/]+)") or p.name
        end
        if key == nil and window_of[p.pid] then key = window_of[p.pid].key end
        if key == nil then
            local game = steam_game(p)
            if game then key = "game:" .. game end
        end
        if key == nil and parent and depth < 64 and parent.name ~= "systemd" and not COMPOSITORS[parent.name] and not COMPOSITORS[p.name] then
            -- Another unit parts it from its parent: a scope given by whoever
            -- started it, or the login's, which is not the greeter's.
            if M.unit(parent.cgroup) == unit then key = resolve(parent, depth + 1) end
        end
        if key == nil and own_unit then
            for _, name in M.unit_names(unit) do
                local e = entry_of(name)
                if e then
                    key = "app:" .. e.id
                    break
                end
            end
            if key == nil then
                key = "unit:" .. unit
                labels[key :: string] = M.unit_label(unit)
            end
        end
        if key == nil then
            local name = M.name(p)
            local e = if p.uid == t.uid and not RUNNERS[name] and not COMPOSITORS[name] then entry_of(name) else nil
            if e then
                key = "app:" .. e.id
            else
                key = "name:" .. p.uid .. ":" .. name
                labels[key :: string] = name
            end
        end
        key_of[p.pid] = key :: string
        return key :: string
    end

    local groups: { [string]: Group } = {}
    local list: { Group } = {}
    for _, p in t.processes do
        local key = resolve(p, 0)
        local group = groups[key]
        if group == nil then
            local id = string.match(key, "^app:(.+)$")
            local game = string.match(key, "^game:(.+)$")
            local e = if id then entry_of(id) else nil
            entries[key] = e
            group = {
                key = key,
                name = if e then e.name elseif game then titles[key] or ("Steam game " .. game) else labels[key] or id or p.name,
                icon = if e then e.icon elseif game then "steam_icon_" .. game else "",
                kind = "",
                processes = {},
                roots = {},
                windowed = windowed[key] == true,
                cpu = 0,
                memory = 0,
                gpu = nil,
                vram = nil,
                disk = nil,
                vital = false,
            }
            groups[key] = group
            table.insert(list, group)
        end
        table.insert(group.processes, p)
        group.cpu += p.cpu
        group.memory += p.memory
        if p.gpu then group.gpu = (group.gpu or 0) + p.gpu end
        if p.vram then group.vram = (group.vram or 0) + p.vram end
        if p.read then group.disk = (group.disk or 0) + p.read + (p.written or 0) end
        if VITAL[p.name] then group.vital = true end
    end

    for _, group in list do
        local others = true
        for _, p in group.processes do
            if p.uid == t.uid then others = false end
            if window_of[p.pid] and window_of[p.pid].key == group.key then table.insert(group.roots, p) end
        end
        if #group.roots == 0 then
            for _, p in group.processes do
                local parent = by_pid[p.parent]
                if parent == nil or key_of[parent.pid] ~= group.key then table.insert(group.roots, p) end
            end
        end
        local e = entries[group.key]
        group.kind = if group.processes[1].kernel then "kernel"
            elseif string.sub(group.key, 1, 5) == "game:" or is_game(e) then "game"
            elseif group.windowed or (e ~= nil and not others) then "app"
            elseif others then "system"
            else "background"
    end
    return list
end

function M.is_vital(p: Process): boolean return VITAL[p.name] == true end

-- What the processes of each unit use: "user:x.service" for one of the
-- user's own systemd, "system:x.service" for the machine's.
function M.units(list: { Process }): { [string]: { cpu: number, memory: number } }
    local out = {}
    for _, p in list do
        local unit = M.unit(p.cgroup)
        if unit ~= "" then
            local key = (if string.find(p.cgroup, "/user@%d+%.service/") then "user:" else "system:") .. unit
            local u = out[key]
            if u == nil then
                u = { cpu = 0, memory = 0 }
                out[key] = u
            end
            u.cpu += p.cpu
            u.memory += p.memory
        end
    end
    return out
end

-- What the text filter finds: the application's name, or one of its
-- processes' name, command or pid.
function M.matches(group: Group, text: string): boolean
    local wanted = string.lower(text)
    if wanted == "" then return true end
    if string.find(string.lower(group.name), wanted, 1, true) then return true end
    for _, p in group.processes do
        if M.process_matches(p, wanted) then return true end
    end
    return false
end
function M.process_matches(p: Process, wanted: string): boolean
    return tostring(p.pid) == wanted or string.find(string.lower(p.name), wanted, 1, true) ~= nil
        or string.find(string.lower(table.concat(p.command, " ")), wanted, 1, true) ~= nil
end

function M.of_kind(group: Group, kind: string): boolean
    if kind == "all" then return group.kind ~= "kernel" end
    return group.kind == kind
end

-- A group's processes as a tree, topmost first, each with its depth.
function M.tree(group: Group): { { process: Process, depth: number } }
    local inside: { [number]: boolean } = {}
    for _, p in group.processes do inside[p.pid] = true end
    local under: { [number]: { Process } } = {}
    local top: { Process } = {}
    for _, p in group.processes do
        if inside[p.parent] and p.parent ~= p.pid then
            under[p.parent] = under[p.parent] or {}
            table.insert(under[p.parent], p)
        else
            table.insert(top, p)
        end
    end
    local out = {}
    local function walk(p: Process, depth: number)
        table.insert(out, { process = p, depth = depth })
        for _, c in under[p.pid] or {} do walk(c, depth + 1) end
    end
    for _, p in top do walk(p, 0) end
    return out
end

return M
