--!strict
-- The machine's vital signs and their last two minutes: processor, memory,
-- graphics card, disks, network. Read from /proc and sysfs at each reading of
-- the processes (core/list.luau calls `read`), so the figures above and the
-- rows below were read at the same moment. The graphics card is read as
-- Bioma's vitals cell reads it (busy time by clock), so the two agree.
local g = require("@genoma")

local M = {}

M.SAMPLES = 60

export type Sign = {
    key: string,
    label: string,
    known: any, -- signal: the machine has it
    value: any, -- signal: 0…1, or bytes a second
    history: any, -- signal: { number }, the latest last
    rate: boolean, -- bytes a second, drawn against its own highest
}

local function sign(key: string, label: string, rate: boolean, known: boolean): Sign
    return { key = key, label = label, known = g.signal(known), value = g.signal(0), history = g.signal({}), rate = rate }
end

M.cpu = sign("cpu", "CPU", false, true)
M.memory = sign("memory", "RAM", false, true)
M.gpu = sign("gpu", "GPU", false, false)
M.disk = sign("disk", "Disk", true, true)
M.network = sign("network", "Network", true, true)
M.signs = { M.cpu, M.memory, M.gpu, M.disk, M.network }

M.cores = g.signal(1)

-- What the opened sign tells beside its figure (ui/detail.luau); the key of
-- the sign that is open, or "". What costs a reading of its own is read only
-- while its sign is.
M.detail = g.signal("")
M.core_loads = g.signal({} :: { number })
M.clock = g.signal(0) -- GHz, the cores' mean
M.cpu_temperature = g.signal(nil :: number?)
-- Bytes.
M.ram = g.signal({ total = 0, used = 0, cache = 0, swap_total = 0, swap_used = 0 })
M.graphics_mhz = g.signal(0)
M.graphics = g.signal({} :: { vram_used: number?, vram_total: number?, temperature: number?, critical: number?, watts: number? })
M.disks = g.signal({} :: { { name: string, read: number, written: number } })
M.volumes = g.signal({} :: { { device: string, kind: string, mount: string, size: number, used: number, free: number } })
M.links = g.signal({} :: { { name: string, received: number, sent: number, all_received: number, all_sent: number } })
-- What the card's busy time is worth at its present clock, 0…1.
M.gpu_clock = g.signal(1)

local function push(s: Sign, v: number)
    s.value.value = v
    local h = table.clone(g.untracked(function() return s.history.value end))
    table.insert(h, v)
    while #h > M.SAMPLES do table.remove(h, 1) end
    s.history.value = h
end

local function file(path: string): any return g.file { path = path, watch = false } end
local stat, meminfo, netdev, diskstats = file("/proc/stat"), file("/proc/meminfo"), file("/proc/net/dev"), file("/proc/diskstats")

local before_cores: { [number]: { idle: number, total: number } } = {}
local function read_cores(text: string)
    local loads = {}
    for n, rest in string.gmatch(text, "\ncpu(%d+)%s+([^\n]*)") do
        local fields = {}
        for word in string.gmatch(rest, "%d+") do table.insert(fields, tonumber(word) or 0) end
        local idle, total = (fields[4] or 0) + (fields[5] or 0), 0
        for i = 1, 8 do total += fields[i] or 0 end
        local core = tonumber(n) or 0
        local b = before_cores[core]
        table.insert(loads, if b and total > b.total then math.clamp(1 - (idle - b.idle) / (total - b.total), 0, 1) else 0)
        before_cores[core] = { idle = idle, total = total }
    end
    M.core_loads.value = loads
end

local before_cpu: { idle: number, total: number }? = nil
local function read_cpu(text: string)
    local cores = 0
    for _ in string.gmatch(text, "\ncpu%d+") do cores += 1 end
    if cores > 0 then M.cores.value = cores end
    local fields = {}
    for word in string.gmatch(string.match(text, "^cpu%s+([^\n]*)") or "", "%d+") do table.insert(fields, tonumber(word) or 0) end
    if #fields < 8 then return end
    local idle, total = fields[4] + fields[5], 0
    -- Guest time is counted in the user's already.
    for i = 1, 8 do total += fields[i] end
    local b = before_cpu
    if b and total > b.total then push(M.cpu, math.clamp(1 - (idle - b.idle) / (total - b.total), 0, 1)) end
    before_cpu = { idle = idle, total = total }
end

local function read_memory(text: string)
    local total = tonumber(string.match(text, "MemTotal:%s*(%d+)"))
    local available = tonumber(string.match(text, "MemAvailable:%s*(%d+)"))
    if not total or not available or total <= 0 then return end
    push(M.memory, 1 - available / total)
    local function of(name: string): number return (tonumber(string.match(text, "\n" .. name .. ":%s*(%d+)")) or 0) * 1024 end
    M.ram.value = {
        total = total * 1024,
        used = (total - available) * 1024,
        -- What is given back as soon as a program asks.
        cache = math.max(0, available * 1024 - of("MemFree")),
        swap_total = of("SwapTotal"),
        swap_used = of("SwapTotal") - of("SwapFree"),
    }
end

-- A counter's rate since the last reading; nil at the first, and when it
-- went backwards (a link or a disk that left).
local counters: { [string]: { value: number, at: number } } = {}
local function rate(name: string, value: number): number?
    local now, last = g.now(), counters[name]
    counters[name] = { value = value, at = now }
    if last == nil or value < last.value or now <= last.at then return nil end
    return (value - last.value) / (now - last.at)
end

-- Links that carry other links' traffic a second time.
local VIRTUAL = { "lo", "docker", "br", "veth", "virbr", "vnet", "tun", "tap", "wg", "tailscale", "zt", "podman" }
local function virtual(name: string): boolean
    for _, v in VIRTUAL do
        if string.sub(name, 1, #v) == v then return true end
    end
    return false
end
local function read_network(text: string)
    local sum = 0
    local links = {}
    for line in string.gmatch(text, "[^\n]+") do
        local name, rest = string.match(line, "^%s*([^:%s]+):(.*)$")
        if name and not virtual(name) then
            local fields = {}
            for word in string.gmatch(rest, "%d+") do table.insert(fields, tonumber(word) or 0) end
            sum += (fields[1] or 0) + (fields[9] or 0)
            local received, sent = rate("in " .. name, fields[1] or 0), rate("out " .. name, fields[9] or 0)
            -- A link that never carried anything is a socket with no cable.
            if (fields[1] or 0) > 0 then table.insert(links, { name = name, received = received or 0, sent = sent or 0, all_received = fields[1] or 0, all_sent = fields[9] or 0 }) end
        end
    end
    M.links.value = links
    local r = rate("network", sum)
    if r then push(M.network, r) end
end

-- Whole disks only: a partition's traffic is its disk's, and a mapped or
-- compressed one's reaches a real disk or none.
local DISKS = { "^sd%a+$", "^nvme%d+n%d+$", "^vd%a+$", "^mmcblk%d+$", "^hd%a+$" }
local function read_disks(text: string)
    local sectors = 0
    local disks = {}
    for line in string.gmatch(text, "[^\n]+") do
        local name, read, written = string.match(line, "^%s*%d+%s+%d+%s+(%S+)%s+%d+%s+%d+%s+(%d+)%s+%d+%s+%d+%s+%d+%s+(%d+)")
        if name then
            for _, d in DISKS do
                if string.find(name, d) then
                    local r, w = tonumber(read) or 0, tonumber(written) or 0
                    sectors += r + w
                    table.insert(disks, { name = name, read = rate("read " .. name, r * 512) or 0, written = rate("written " .. name, w * 512) or 0 })
                    break
                end
            end
        end
    end
    M.disks.value = disks
    -- Always 512 bytes here, whatever the disk's own.
    local r = rate("disk", sectors * 512)
    if r then push(M.disk, r) end
end

-- The card with the most video memory, among those that say how busy they
-- are (AMD's). Others' wait for their own way of being asked.
local card: { busy: any, clock: any, dir: string, vram: number, sensors: string? }? = nil
do
    local best = -1
    for i = 0, 7 do
        local dir = `/sys/class/drm/card{i}/device/`
        local vram = file(dir .. "mem_info_vram_total"):read()
        local size = tonumber(vram and string.match(vram, "%d+"))
        if size and size > best and file(dir .. "gpu_busy_percent"):read() then
            best = size
            card = { busy = file(dir .. "gpu_busy_percent"), clock = file(dir .. "pp_dpm_sclk"), dir = dir, vram = size, sensors = nil }
        end
    end
    M.gpu.known.value = card ~= nil
    if card then
        for i = 0, 31 do
            local at = `{card.dir}hwmon/hwmon{i}/`
            if file(at .. "name"):read() then card.sensors = at break end
        end
    end
end
local function read_gpu_now()
    local c = card
    if c == nil then return end
    local function of(name: string, by: number): number?
        local v = c.sensors and tonumber(string.match(file(c.sensors .. name):read() or "", "%d+"))
        return if v then v / by else nil
    end
    M.graphics.value = {
        vram_used = tonumber(string.match(file(c.dir .. "mem_info_vram_used"):read() or "", "%d+")),
        vram_total = c.vram,
        temperature = of("temp1_input", 1000),
        critical = of("temp1_crit", 1000),
        watts = of("power1_average", 1e6) or of("power1_input", 1e6),
    }
end
local function read_gpu()
    if card == nil then return end
    local busy = tonumber(string.match(card.busy:read() or "", "%d+"))
    if busy == nil then return end
    local now, high = 0, 0
    for line in string.gmatch(card.clock:read() or "", "[^\n]+") do
        local mhz = tonumber(string.match(line, "(%d+)%s*[Mm][Hh]z")) or 0
        high = math.max(high, mhz)
        if string.find(line, "*", 1, true) then now = mhz end
    end
    local worth = if now > 0 and high > 0 then math.min(now / high, 1) else 1
    M.gpu_clock.value = worth
    M.graphics_mhz.value = now
    if g.untracked(function() return M.detail.value end) == "gpu" then read_gpu_now() end
    push(M.gpu, busy / 100 * worth)
end

local cpuinfo = file("/proc/cpuinfo")
-- The processor's sensor, found the first time it is asked for.
local processor: any = nil
local function read_processor()
    local sum, n = 0, 0
    for mhz in string.gmatch(cpuinfo:read() or "", "cpu MHz%s*:%s*([%d%.]+)") do
        sum += tonumber(mhz) or 0
        n += 1
    end
    M.clock.value = if n > 0 then sum / n / 1000 else 0
    if processor == nil then
        processor = false
        for i = 0, 31 do
            local at = `/sys/class/hwmon/hwmon{i}/`
            local name = string.match(file(at .. "name"):read() or "", "%S+")
            if name == "k10temp" or name == "coretemp" or name == "zenpower" or name == "cpu_thermal" then
                processor = file(at .. "temp1_input")
                break
            end
        end
    end
    local v = processor and tonumber(string.match(processor:read() or "", "%d+"))
    M.cpu_temperature.value = if v then v / 1000 else nil
end

-- The volumes, each device once: btrfs mounts one many times, and the
-- shortest place is the one a person knows it by. Local ones only: a server
-- that does not answer would hold `df`.
local function read_volumes()
    local by: { [string]: any } = {}
    local order = {}
    g.process {
        command = { "df", "-lPT", "-B1" },
        env = { LC_ALL = "C" },
        on_line = function(line: string)
            local device, kind, size, used, free, mount = string.match(line, "^(/dev/%S+)%s+(%S+)%s+(%d+)%s+(%d+)%s+(%d+)%s+%S+%s+(.+)$")
            if device == nil or kind == "squashfs" or kind == "iso9660" then return end
            local v = by[device]
            if v == nil then
                by[device] = { device = device, kind = kind, mount = mount, size = tonumber(size), used = tonumber(used), free = tonumber(free) }
                table.insert(order, device)
            elseif #mount < #v.mount then
                v.mount = mount
            end
        end,
        on_exit = function()
            local out = {}
            for _, device in order do table.insert(out, by[device]) end
            table.sort(out, function(a, b) return a.mount < b.mount end)
            M.volumes.value = out
        end,
    }
end

g.watch(function() return M.detail.value end, function(open: string)
    if open == "cpu" then read_processor()
    elseif open == "gpu" then read_gpu_now()
    elseif open == "disk" then read_volumes() end
end)

function M.read()
    g.batch(function()
        local text = stat:read() or ""
        read_cpu(text)
        read_cores(text)
        if g.untracked(function() return M.detail.value end) == "cpu" then read_processor() end
        read_memory(meminfo:read() or "")
        read_gpu()
        read_disks(diskstats:read() or "")
        read_network(netdev:read() or "")
    end)
end

return M
