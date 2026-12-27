--!strict
-- What a vital sign has to say beyond its figure, in place under the strip:
-- the cores, the memory's parts, the card's state, the volumes, the links.
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")
local format = require("core/format")
local machine = require("core/machine")

local M = {}

M.open = machine.detail
local PAD, GAP, CORES = 14, 12, 40
-- Past this a disk is full enough to say so.
local FULL = 0.9

local out = g.animated(0)
local content = g.signal(0)
-- What is drawn: the one that is open, or the one going away.
local drawn = g.signal("")
local leaving: any = nil

function M.toggle(key: string)
    if leaving then leaving:stop() end
    leaving = nil
    if g.untracked(function() return M.open.value end) == key then
        M.open.value = ""
        out:set(0, "cell_close")
        leaving = g.after(look.CLOSE, function()
            leaving = nil
            drawn.value = ""
        end)
    else
        M.open.value = key
        drawn.value = key
        out:set(1, "cell_open")
    end
end
-- How much of the window it takes, the gap under the strip with it.
function M.height(): number return math.floor(out.value * (content.value + look.margin_edge) + 0.5) end

-- ---- Its pieces --------------------------------------------------------------------

type Fact = { key: string, label: string, value: string, alert: boolean? }
type Bar = { key: string, name: string, part: number?, figure: string, alert: boolean? }

local function figure(text: () -> string, alert: (() -> boolean)?): any
    return g.text {
        text = text,
        font = look.technical,
        size = look.font_menu,
        weight = 500,
        tabular = true,
        color = function() return if alert and alert() then look.alert() else look.text() end,
    }
end

local function facts(of: () -> { Fact }): any
    return g.each {
        direction = "row",
        gap = 28,
        items = of,
        key = function(f: Fact) return f.key end,
        row = function(f: () -> Fact): any
            return g.box {
                direction = "row",
                align = "center",
                gap = 8,
                ui.label(function() return f().label end, look.text_faint),
                figure(function() return f().value end, function() return f().alert == true end),
            }
        end,
    }
end

local NAME_W, FIGURE_W, THICK = 200, 210, 4
local function bars(width: () -> number, of: () -> { Bar }): any
    local function track(): number return math.max(40, width() - PAD * 2 - NAME_W - FIGURE_W - GAP * 2) end
    return g.each {
        direction = "column",
        gap = 4,
        items = of,
        key = function(b: Bar) return b.key end,
        row = function(b: () -> Bar): any
            local function ink(top: boolean): string
                local c = if b().alert then look.alert() else look.primary()
                return if top then look.gradient_top(c) else look.gradient_bottom(c)
            end
            return g.box {
                direction = "row",
                align = "center",
                gap = GAP,
                height = 22,
                g.box {
                    width = NAME_W,
                    direction = "row",
                    g.text {
                        text = function() return b().name end,
                        max_width = NAME_W,
                        ellipsize = "middle",
                        font = look.expressive,
                        size = look.font_text,
                        color = look.text,
                    },
                },
                g.box {
                    width = track,
                    height = THICK,
                    g.capsule {
                        present = function() return b().part ~= nil end,
                        overlay = true,
                        attach = "corner",
                        width = track,
                        height = THICK,
                        radius = THICK / 2,
                        fill = function() return g.colour.alpha(look.line(), 0.55) end,
                        rim_top = look.CLEAR,
                        rim_bottom = look.CLEAR,
                    },
                    g.capsule {
                        present = function() return (b().part or 0) > 0 end,
                        overlay = true,
                        attach = "corner",
                        width = function() return math.max(THICK, track() * math.clamp(b().part or 0, 0, 1)) end,
                        height = THICK,
                        radius = THICK / 2,
                        fill = function() return ink(true) end,
                        fill_bottom = function() return ink(false) end,
                        rim_top = look.CLEAR,
                        rim_bottom = look.CLEAR,
                        transition = { width = "sample" },
                    },
                },
                g.box { width = FIGURE_W, direction = "row", justify = "end", figure(function() return b().figure end, function() return b().alert == true end) },
            }
        end,
    }
end

-- The cores side by side, each as tall as it is busy.
local function cores(width: () -> number): any
    local function each(): number
        local n = math.max(1, #machine.core_loads.value)
        return math.max(2, (width() - PAD * 2 - (n - 1) * 4) / n)
    end
    return g.each {
        direction = "row",
        align = "end",
        gap = 4,
        height = CORES,
        items = function()
            local list = {}
            for i, v in machine.core_loads.value do list[i] = { i = i, v = v } end
            return list
        end,
        key = function(c: any) return c.i end,
        row = function(c: () -> any): any
            return g.box {
                width = each,
                height = CORES,
                direction = "column",
                justify = "end",
                g.capsule {
                    width = each,
                    height = function() return 2 + (CORES - 2) * c().v end,
                    radius = function() return math.min(3, each() / 2) end,
                    fill = look.primary_top,
                    fill_bottom = look.primary_bottom,
                    opacity = function() return 0.35 + 0.65 * c().v end,
                    rim_top = look.CLEAR,
                    rim_bottom = look.CLEAR,
                    transition = { height = "sample", opacity = "sample" },
                },
            }
        end,
    }
end

local function degrees(v: number): string return string.format("%d °C", math.round(v)) end
local function of_total(used: number, total: number): string return format.bytes(used) .. " of " .. format.bytes(total) end
local function flow(a: number, b: number, first: string, second: string): string
    local parts = {}
    if a >= 1024 then table.insert(parts, first .. " " .. format.rate(a)) end
    if b >= 1024 then table.insert(parts, second .. " " .. format.rate(b)) end
    return table.concat(parts, "   ")
end

local PAGES: { [string]: (() -> number) -> { any } } = {
    cpu = function(width)
        return {
            cores(width),
            facts(function()
                local list: { Fact } = { { key = "n", label = "Cores", value = tostring(machine.cores.value) } }
                if machine.clock.value > 0 then
                    table.insert(list, { key = "c", label = "Clock", value = format.number(machine.clock.value, 1) .. " GHz" })
                end
                local t = machine.cpu_temperature.value
                if t then table.insert(list, { key = "t", label = "Temperature", value = degrees(t), alert = t >= 95 }) end
                return list
            end),
        }
    end,
    memory = function(width)
        return {
            bars(width, function()
                local r = machine.ram.value
                if r.total == 0 then return {} end
                local list: { Bar } = {
                    { key = "u", name = "In use", part = r.used / r.total, figure = of_total(r.used, r.total), alert = r.used / r.total > FULL },
                    { key = "c", name = "Cache", part = r.cache / r.total, figure = format.bytes(r.cache) },
                }
                if r.swap_total > 0 then
                    table.insert(list, { key = "s", name = "Swap", part = r.swap_used / r.swap_total, figure = of_total(r.swap_used, r.swap_total) })
                end
                return list
            end),
        }
    end,
    gpu = function(width)
        return {
            bars(width, function()
                local c = machine.graphics.value
                if not c.vram_total or not c.vram_used then return {} end
                return { { key = "v", name = "Video memory", part = c.vram_used / c.vram_total, figure = of_total(c.vram_used, c.vram_total),
                    alert = c.vram_used / c.vram_total > FULL } }
            end),
            facts(function()
                local c = machine.graphics.value
                local list: { Fact } = {}
                if machine.graphics_mhz.value > 0 then
                    table.insert(list, { key = "c", label = "Clock", value = format.number(machine.graphics_mhz.value / 1000, 1) .. " GHz" })
                end
                if c.temperature then
                    table.insert(list, { key = "t", label = "Temperature", value = degrees(c.temperature),
                        alert = c.critical ~= nil and c.critical > 0 and c.temperature >= c.critical - 5 })
                end
                if c.watts then table.insert(list, { key = "w", label = "Power", value = string.format("%d W", math.round(c.watts)) }) end
                return list
            end),
        }
    end,
    disk = function(width)
        return {
            bars(width, function()
                local list: { Bar } = {}
                for _, v in machine.volumes.value do
                    -- What is left counts, not the size: a file system keeps some.
                    local part = v.used / math.max(1, v.used + v.free)
                    table.insert(list, { key = v.device, name = v.mount, part = part, figure = format.bytes(v.free) .. " free of " .. format.bytes(v.size),
                        alert = part > FULL })
                end
                return list
            end),
            facts(function()
                local list: { Fact } = {}
                for _, d in machine.disks.value do
                    local moving = flow(d.read, d.written, "read", "written")
                    if moving ~= "" then table.insert(list, { key = d.name, label = d.name, value = moving }) end
                end
                return list
            end),
        }
    end,
    network = function(_)
        return {
            facts(function()
                local list: { Fact } = {}
                for _, l in machine.links.value do
                    local moving = flow(l.received, l.sent, "in", "out")
                    table.insert(list, { key = l.name, label = l.name, value = if moving ~= "" then moving else "quiet" })
                    table.insert(list, { key = l.name .. " all", label = "Since the start",
                        value = format.bytes(l.all_received) .. " in, " .. format.bytes(l.all_sent) .. " out" })
                end
                return list
            end),
        }
    end,
}

function M.new(width: () -> number): any
    local stack: { [any]: any } = {
        width = width,
        direction = "column",
        align = "stretch",
        on_size = function(_: number, h: number) content.value = h end,
    }
    for key, page in PAGES do
        local node: { [any]: any } = {
            id = "detail-" .. key,
            present = function() return drawn.value == key end,
            direction = "column",
            align = "stretch",
            padding = PAD,
            gap = GAP,
        }
        for _, part in page(width) do table.insert(node, part) end
        table.insert(stack, g.box(node))
    end
    return g.box {
        width = width,
        height = function() return math.max(0, M.height() - look.margin_edge) end,
        g.capsule {
            overlay = true,
            attach = "corner",
            present = function() return out.value > 0 end,
            offset_y = 0,
            width = width,
            height = function() return math.max(0, M.height() - look.margin_edge) end,
            radius = look.round(look.radius_panel),
            clip = true,
            opacity = function() return out.value end,
            fill = look.glass,
            rim_top = look.rim,
            rim_bottom = look.line,
            direction = "column",
            align = "start",
            g.box(stack),
        },
    }
end

return M
