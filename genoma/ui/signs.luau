--!strict
-- The vital signs across the top: a name, a figure, the last two minutes as
-- a trace. Pressing one orders the list by it and opens what else it has to
-- say (ui/detail.luau); pressing it again closes that.
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")
local config = require("core/config")
local format = require("core/format")
local machine = require("core/machine")
local detail = require("ui/detail")

local M = {}

local TRACE, PAD = 34, 12
M.HEIGHT = 84
-- What a rate is drawn against at least: under it, the trace stays low.
local LEAST = 1024 * 1024

local function part(s: machine.Sign, width: () -> number): any
    local over = g.signal(false)
    local sorts = s.key ~= "network"
    local function current(): boolean return config.get("sort") == s.key end
    local function inner(): number return math.max(10, width() - PAD * 2) end
    local function outline(closed: boolean): string
        local values = s.history.value
        local w, top = inner(), if s.rate then LEAST else 1
        if s.rate then
            for _, v in values do top = math.max(top, v) end
        end
        local step = w / (machine.SAMPLES - 1)
        -- The latest at the right edge; what was not read yet is not drawn.
        if #values < 2 then return "" end
        local parts = {}
        local from = (machine.SAMPLES - #values) * step
        for i, v in values do
            local y = 1 + (TRACE - 2) * (1 - math.clamp(v / top, 0, 1))
            table.insert(parts, string.format("%s%.1f %.1f", if i == 1 then "M" else "L", from + (i - 1) * step, y))
        end
        if closed then table.insert(parts, string.format("L%.1f %d L%.1f %d Z", w, TRACE, from, TRACE)) end
        return table.concat(parts, " ")
    end
    local function ink(): string return if current() then look.primary_top() else look.text_muted() end
    return g.capsule {
        id = "sign-" .. s.key,
        role = "button",
        name = s.label,
        present = function() return s.known.value end,
        width = width,
        height = M.HEIGHT,
        padding = PAD,
        direction = "column",
        align = "stretch",
        justify = "between",
        radius = look.round(look.radius_panel),
        fill = function() return if over.value or detail.open.value == s.key then look.cell() else look.glass() end,
        rim_top = function() return if current() then look.primary() else look.rim() end,
        rim_bottom = function() return if current() then look.primary() else look.line() end,
        transition = { fill = "ui_change", rim_top = "ui_change", rim_bottom = "ui_change" },
        on_hover = function(on: boolean) over.value = on end,
        on_press = function() end,
        on_click = function(button: number)
            if button ~= 272 then return end
            if sorts then config.set("sort", s.key) end
            detail.toggle(s.key)
        end,
        g.box {
            direction = "row",
            align = "center",
            justify = "between",
            ui.label(s.label, function() return if current() then look.text() else look.text_muted() end),
            g.text {
                text = function()
                    return if s.rate then format.rate(s.value.value) else format.percent(s.value.value)
                end,
                font = look.technical,
                size = look.font_menu,
                weight = 500,
                tabular = true,
                color = look.text,
            },
        },
        g.box {
            width = inner,
            height = TRACE,
            g.path {
                overlay = true,
                attach = "corner",
                width = inner,
                height = TRACE,
                d = function() return outline(true) end,
                fill = function() return g.colour.alpha(ink(), 0.14) end,
            },
            g.path {
                overlay = true,
                attach = "corner",
                width = inner,
                height = TRACE,
                d = function() return outline(false) end,
                stroke = look.thread,
                color = ink,
                cap = "round",
                join = "round",
            },
        },
    }
end

function M.new(width: () -> number): any
    local function many(): number
        local n = 0
        for _, s in machine.signs do
            if s.known.value then n += 1 end
        end
        return math.max(1, n)
    end
    local function each(): number return math.floor((width() - look.margin_edge * (many() - 1)) / many()) end
    local row: { [any]: any } = { direction = "row", gap = look.margin_edge, height = M.HEIGHT, width = width }
    for _, s in machine.signs do table.insert(row, part(s, each)) end
    return g.box(row)
end

return M
