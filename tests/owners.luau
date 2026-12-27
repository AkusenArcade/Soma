--!strict
-- Which application a process belongs to, on a machine written by hand from
-- Akusen's (2026-12-27).
local g = require("@genoma")
local owners = require("core/owners")

local out: { string } = {}
local failed = 0
local function check(what: string, got: any, want: any)
    local ok = got == want
    if not ok then failed += 1 end
    table.insert(out, `{if ok then "ok  " else "FAIL"} {what}: got {tostring(got)}, want {tostring(want)}`)
end

local SESSION = "/user.slice/user-1000.slice/session-3.scope"
local USER = "/user.slice/user-1000.slice/user@1000.service/"
local list: { any } = {}
local function add(pid: number, parent: number, name: string, cgroup: string, command: { string }?, uid: number?, kernel: boolean?)
    table.insert(list, {
        pid = pid, parent = parent, uid = uid or 1000, name = name, command = command or { name }, state = "S", kernel = kernel == true,
        threads = 1, started = pid, cpu = 0.1, memory = 10, cgroup = cgroup,
        gpu = if uid == 0 then nil else 0, read = if uid == 0 then nil else 5, written = if uid == 0 then nil else 1,
    })
end
add(1, 0, "systemd", "/init.scope", nil, 0)
add(2, 0, "kthreadd", "/", {}, 0, true)
add(3, 2, "kworker/0:1", "/", {}, 0, true)
add(4, 2, "kworker/1:0", "/", {}, 0, true)
add(50, 1, "lact", "/system.slice/lactd.service", nil, 0)
add(100, 1, "systemd", USER .. "init.scope")
add(60, 1, "greetd", "/system.slice/greetd.service", nil, 0)
add(61, 60, "greetd", SESSION, nil, 0)
add(62, 61, "fish", SESSION)
add(200, 62, "stroma", SESSION)
add(201, 200, "Xwayland", SESSION)
add(210, 200, "bioma", SESSION, { "genoma", "/usr/share/bioma" })
add(211, 210, "wl-paste", SESSION)
add(300, 200, "genoma", SESSION, { "genoma", "/usr/share/floema/genoma" })
add(301, 300, "zsh", SESSION)
add(302, 301, "claude", SESSION)
add(303, 301, "zen-bin", SESSION, { "/opt/zen/zen-bin" })
add(304, 303, "Web Content", SESSION)
add(305, 301, "sudo", SESSION, { "sudo", "pacman" }, 0)
add(400, 100, "Telegram", USER .. "app.slice/app-org.telegram.desktop@autostart.service")
add(500, 100, "bash", USER .. "app.slice/app-steam@autostart.service", { "bash", "/usr/lib/steam/steam" })
add(501, 500, "steam", USER .. "app.slice/app-steam@autostart.service")
add(502, 501, "steamwebhelper", USER .. "app.slice/app-steam@autostart.service")
add(510, 501, "reaper", USER .. "app.slice/app-steam@autostart.service", { "reaper", "SteamLaunch", "AppId=1086940", "--", "bg3.exe" })
add(511, 510, "bg3.exe", USER .. "app.slice/app-steam@autostart.service")
add(600, 100, "goa-daemon", USER .. "app.slice/app-dbus\\x2d:1.2\\x2dorg.gnome.OnlineAccounts.slice/dbus-:1.2-org.gnome.OnlineAccounts@0.service")
add(700, 100, "applet.py", USER .. "app.slice/app-print\\x2dapplet@autostart.service", { "python3", "/usr/share/system-config-printer/applet.py" })
add(800, 1, "python3", SESSION, { "python3", "-I", "/home/a/watcher.py" })

local ENTRIES = {
    ["dev.akusen.floema"] = { id = "dev.akusen.floema", name = "Floema", icon = "floema", categories = {} },
    ["zen"] = { id = "zen", name = "Zen Browser", icon = "zen", categories = {} },
    ["org.telegram.desktop"] = { id = "org.telegram.desktop", name = "Telegram", icon = "telegram", categories = {} },
    ["steam"] = { id = "steam", name = "Steam", icon = "steam", categories = { "Game", "PackageManager" } },
    ["print-applet"] = { id = "print-applet", name = "Print queue", icon = "printer", categories = {} },
}
local groups = owners.build {
    processes = list,
    windows = {
        { app_id = "dev.akusen.floema", title = "~", pid = 300 },
        { app_id = "zen", title = "A page", pid = 303 },
        { app_id = "steam", title = "Steam", pid = 200 }, -- X11: the compositor's pid
        { app_id = "steam_app_1086940", title = "Baldur's Gate 3", pid = 201 },
    },
    find = function(name: string) return ENTRIES[name] end,
    uid = 1000,
}
local by: { [string]: any } = {}
local of: { [number]: any } = {}
for _, group in groups do
    by[group.name] = group
    for _, p in group.processes do of[p.pid] = group end
end
local function belongs(pid: number, name: string, kind: string)
    check(`{pid} is in`, of[pid].name, name)
    check(`{name} is`, of[pid].kind, kind)
end
belongs(302, "Floema", "app")
belongs(305, "Floema", "app")
belongs(303, "Zen Browser", "app")
belongs(304, "Zen Browser", "app")
belongs(502, "Steam", "app")
belongs(500, "Steam", "app")
belongs(511, "Baldur's Gate 3", "game")
belongs(510, "Baldur's Gate 3", "game")
belongs(400, "Telegram", "app")
belongs(700, "Print queue", "app")
belongs(200, "stroma", "background")
belongs(60, "greetd", "system")
belongs(210, "bioma", "background")
belongs(211, "bioma", "background")
belongs(600, "org.gnome.OnlineAccounts", "background")
belongs(800, "watcher.py", "background")
belongs(50, "lactd", "system")
belongs(3, "kworker", "kernel")
check("kworkers together", #of[3].processes, 2)
check("stroma ends the session", of[200].vital, true)
check("Floema does not", of[300].vital, false)
check("closing Zen", of[303].roots[1].pid, 303)
check("closing Steam: its topmost", of[501].roots[1].pid .. "/" .. #of[501].roots, "500/1")
check("the disk of root's is unknown", of[50].disk, nil)
check("Steam's disk", of[501].disk, 18)
check("every process once", (function() local n = 0 for _, x in groups do n += #x.processes end return n end)(), #list)
local tree = owners.tree(of[300])
check("the tree", tree[1].process.pid .. "," .. tree[2].process.pid .. "@" .. tree[2].depth .. "," .. tree[3].depth, "300,301@1,2")
check("found by command", owners.matches(of[800], "watcher"), true)
check("all leaves the kernel out", owners.of_kind(of[3], "all"), false)
check("a script given as text", owners.name { name = "zsh", command = { "/bin/zsh", "-c", "cat /tmp/x-cwd" } }, "zsh")
check("a name cut short", owners.name { name = "xwayland-satell", command = { "/usr/bin/xwayland-satellite", ":0" } }, "xwayland-satellite")
check("a scope's names", table.concat(owners.unit_names("app-niri-org.gimp.GIMP-1234.scope"), " "), "niri-org.gimp.GIMP-1234 niri-org.gimp.GIMP org.gimp.GIMP-1234 org.gimp.GIMP")

local units = owners.units(list)
check("a service of the machine's", units["system:lactd.service"].memory, 10)
check("a service of the user's", units["user:app-steam@autostart.service"].memory, 50)

table.insert(out, `{failed} failed`)
g.file({ path = g.env("SOMA_TEST_OUT") or "/dev/null", watch = false }):write(table.concat(out, "\n") .. "\n")
return g.window { title = "test", app_id = "test", g.text { text = "x" } }
