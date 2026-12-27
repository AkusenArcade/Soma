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
    if total and available and total > 0 then push(M.memory, 1 - available / total) end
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
    for line in string.gmatch(text, "[^\n]+") do
        local name, rest = string.match(line, "^%s*([^:%s]+):(.*)$")
        if name and not virtual(name) then
            local fields = {}
            for word in string.gmatch(rest, "%d+") do table.insert(fields, tonumber(word) or 0) end
            sum += (fields[1] or 0) + (fields[9] or 0)
        end
    end
    local r = rate("network", sum)
    if r then push(M.network, r) end
end

-- Whole disks only: a partition's traffic is its disk's, and a mapped or
-- compressed one's reaches a real disk or none.
local DISKS = { "^sd%a+$", "^nvme%d+n%d+$", "^vd%a+$", "^mmcblk%d+$", "^hd%a+$" }
local function read_disks(text: string)
    local sectors = 0
    for line in string.gmatch(text, "[^\n]+") do
        local name, read, written = string.match(line, "^%s*%d+%s+%d+%s+(%S+)%s+%d+%s+%d+%s+(%d+)%s+%d+%s+%d+%s+%d+%s+(%d+)")
        if name then
            for _, d in DISKS do
                if string.find(name, d) then
                    sectors += (tonumber(read) or 0) + (tonumber(written) or 0)
                    break
                end
            end
        end
    end
    -- Always 512 bytes here, whatever the disk's own.
    local r = rate("disk", sectors * 512)
    if r then push(M.disk, r) end
end

-- The card with the most video memory, among those that say how busy they
-- are (AMD's). Others' wait for their own way of being asked.
local card: { busy: any, clock: any }? = nil
do
    local best = -1
    for i = 0, 7 do
        local dir = `/sys/class/drm/card{i}/device/`
        local vram = file(dir .. "mem_info_vram_total"):read()
        local size = tonumber(vram and string.match(vram, "%d+"))
        if size and size > best and file(dir .. "gpu_busy_percent"):read() then
            best = size
            card = { busy = file(dir .. "gpu_busy_percent"), clock = file(dir .. "pp_dpm_sclk") }
        end
    end
    M.gpu.known.value = card ~= nil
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
    push(M.gpu, busy / 100 * worth)
end

function M.read()
    g.batch(function()
        read_cpu(stat:read() or "")
        read_memory(meminfo:read() or "")
        read_gpu()
        read_disks(diskstats:read() or "")
        read_network(netdev:read() or "")
    end)
end

return M
