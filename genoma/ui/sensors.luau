--!strict
-- Temperatures, fans and power, each chip under the name of the part it
-- watches. Read by Genoma's vitals from the first time it is opened.
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")

local M = {}

type Sensor = { kind: string, chip: string, label: string, value: number, high: number?, critical: number? }
type Block = { key: string, name: string, sensors: { Sensor } }

local PARTS = {
    { "^k10temp", "Processor" }, { "^zenpower", "Processor" }, { "^coretemp", "Processor" }, { "^cpu_thermal", "Processor" },
    { "^amdgpu", "Graphics card" }, { "^nouveau", "Graphics card" }, { "^i915", "Graphics card" }, { "^xe$", "Graphics card" },
    { "^nvme", "Disk" }, { "^drivetemp", "Disk" },
    { "^nct%d", "Motherboard" }, { "^it8", "Motherboard" }, { "^asus", "Motherboard" }, { "^acpitz", "Motherboard" }, { "^prom21", "Chipset" },
    { "^mt79", "Wi-Fi" }, { "^iwlwifi", "Wi-Fi" }, { "^ath", "Wi-Fi" }, { "^r8169", "Ethernet" },
    { "^thinkpad", "Laptop" }, { "^dell", "Laptop" }, { "^BAT", "Battery" }, { "^spd5118", "Memory" }, { "^jc42", "Memory" },
}
local function part_of(chip: string): string
    for _, p in PARTS do
        if string.find(chip, p[1]) then return p[2] end
    end
    return chip
end

local vitals: any = nil
local started = g.signal(false)
function M.start()
    if vitals == nil then vitals = require("@genoma/vitals") end
    started.value = true
end

-- An input with nothing wired to it reads 0; a graphics card's fan does so
-- because it stands still, which is worth knowing.
local function wired(s: Sensor): boolean
    return s.value > 0 or (s.kind == "fan" and part_of(s.chip) == "Graphics card")
end

local blocks = g.computed(function(): { Block }
    if not started.value then return {} end
    local out: { Block } = {}
    local current: Block? = nil
    local chip, seen = "", {} :: { [string]: boolean }
    local many: { [string]: number } = {}
    for _, s in vitals.sensors :: { Sensor } do
        local id = s.kind .. " " .. s.label
        -- Two of a kind come one after the other: a label said again is the next.
        if current == nil or s.chip ~= chip or seen[id] then
            chip, seen = s.chip, {}
            local name = part_of(chip)
            many[name] = (many[name] or 0) + 1
            local b = { key = name .. " " .. many[name], name = if many[name] > 1 then name .. " " .. many[name] else name, sensors = {} }
            current = b
            table.insert(out, b)
        end
        seen[id] = true
        if wired(s) then table.insert((current :: Block).sensors, s) end
    end
    local kept = {}
    for _, b in out do
        if #b.sensors > 0 then table.insert(kept, b) end
    end
    return kept
end)

-- The blocks in two columns, each to the shorter one.
local function column(which: number): { Block }
    local tall, out = { 0, 0 }, {}
    for _, b in blocks.value do
        local to = if tall[1] <= tall[2] then 1 else 2
        tall[to] += #b.sensors + 2
        if to == which then table.insert(out, b) end
    end
    return out
end

local function reading(s: Sensor): string
    if s.kind == "fan" then return if s.value > 0 then string.format("%d rpm", s.value) else "still" end
    return string.format(if s.kind == "power" then "%d W" else "%d °C", math.round(s.value))
end
local function hot(s: Sensor): boolean
    if s.kind ~= "temperature" then return false end
    local limit = s.high or (s.critical and s.critical - 5)
    return limit ~= nil and s.value >= limit
end
-- "temp1" says nothing: what it measures does.
local WORDS: { [string]: string } = { fan = "Fan", temperature = "Temperature", power = "Power" }
local function label(s: Sensor): string
    return if string.find(s.label, "^temp%d+$") or string.find(s.label, "^power%d+$") then WORDS[s.kind] else s.label
end

function M.new(width: number): any
    local PAD, GAP = 16, 24
    local each = (width - PAD * 2 - GAP) / 2
    local function list(which: number): any
        return g.each {
            direction = "column",
            align = "stretch",
            gap = 14,
            width = each,
            items = function() return column(which) end,
            key = function(b: Block) return b.key end,
            row = function(b: () -> Block): any
                return g.box {
                    direction = "column",
                    align = "stretch",
                    gap = 4,
                    ui.label(function() return b().name end, look.text_faint),
                    g.each {
                        direction = "column",
                        align = "stretch",
                        items = function() return b().sensors end,
                        key = function(s: Sensor) return s.kind .. s.label end,
                        row = function(s: () -> Sensor): any
                            return g.box {
                                direction = "row",
                                align = "center",
                                justify = "between",
                                height = 22,
                                g.text {
                                    text = function() return label(s()) end,
                                    max_width = each - 90,
                                    ellipsize = "end",
                                    font = look.expressive,
                                    size = look.font_text,
                                    color = look.text_muted,
                                },
                                g.text {
                                    text = function() return reading(s()) end,
                                    font = look.technical,
                                    size = look.font_action,
                                    tabular = true,
                                    color = function() return if hot(s()) then look.alert() else look.text() end,
                                },
                            }
                        end,
                    },
                }
            end,
        }
    end
    return g.box { direction = "row", align = "start", gap = GAP, padding = PAD, list(1), list(2) }
end

return M
