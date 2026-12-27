--!strict
-- What opens in the window: the settings, from the round logo button bottom
-- right; a row's menu, where it was asked. Each grows from there (its height
-- from 0, never a scale) and casts the floating shadow.
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")
local config = require("core/config")
local list = require("core/list")
local rows = require("ui/rows")
local sensors = require("ui/sensors")

local M = {}

export type Item = { label: string, act: () -> (), danger: boolean? }

-- "settings", "sensors", "menu" or "".
M.open = g.signal("")
M.items = g.signal({} :: { Item })
M.at = g.signal({ x = 0, y = 0 })

-- Grown to size: set a frame after a cell opens, cleared as it closes,
-- the cell leaving once its close has run.
local grown = g.signal("")
local leaving: any = nil

function M.show(which: string)
    if leaving then
        leaving:stop()
        leaving = nil
    end
    M.open.value = which
    grown.value = ""
    g.after(0, function()
        if g.untracked(function() return M.open.value end) == which then grown.value = which end
    end)
end
function M.close()
    local was = g.untracked(function() return M.open.value end)
    if was == "" then return end
    grown.value = ""
    if leaving then leaving:stop() end
    leaving = g.after(look.CLOSE, function()
        leaving = nil
        if g.untracked(function() return M.open.value end) == was then M.open.value = "" end
    end)
end
function M.toggle(which: string)
    if g.untracked(function() return grown.value end) == which then M.close() else M.show(which) end
end

local function shadow(): string return if look.is_dark() then "#00000099" else "#0000004d" end

-- A floating cell's glass, grown to `full()` tall while `which` is open.
local function cell(which: string, full: () -> number, props: { [any]: any }): any
    local node: { [any]: any } = {
        id = which .. "-cell",
        overlay = true,
        present = function() return M.open.value == which end,
        height = function() return if grown.value == which then full() else 0 end,
        opacity = function() return if grown.value == which then 1 else 0 end,
        transition = { height = "cell_open", opacity = "cell_open" },
        clip = true,
        direction = "column",
        align = "stretch",
        radius = look.round(look.radius_panel),
        fill = look.glass_over,
        rim_top = look.rim,
        rim_bottom = look.line,
        backdrop_blur = look.glass_blur,
        shadow = shadow,
        shadow_y = 24,
        shadow_blur = 52,
    }
    for k, v in props do node[k] = v end
    return g.capsule(node)
end

local SETTINGS_W, LABEL_W = 360, 100

local function setting(name: string, control: any): any
    return g.box {
        direction = "row",
        align = "center",
        gap = 12,
        height = 32,
        g.box { width = LABEL_W, ui.label(name) },
        control,
    }
end

function M.settings(): (any, any)
    local tall = g.signal(0)
    local the_cell = cell("settings", function() return tall.value end, {
        right = look.margin_edge,
        bottom = look.margin_edge * 2 + look.cell_height,
        width = SETTINGS_W,
        g.box {
            direction = "column",
            align = "stretch",
            gap = 6,
            padding = 14,
            on_size = function(_: number, h: number) tall.value = h end,
            setting("Read every", ui.segmented {
                id = "interval",
                options = { { key = 1, label = "1 s" }, { key = 2, label = "2 s" }, { key = 5, label = "5 s" } },
                current = function() return config.get("interval") end,
                on_choose = function(k: number) config.set("interval", k) end,
            }),
            setting("Processor", ui.segmented {
                id = "share",
                options = { { key = "machine", label = "Whole" }, { key = "core", label = "One core" } },
                current = function() return config.get("share") end,
                on_choose = function(k: string) config.set("share", k) end,
            }),
        },
    })
    local button = ui.round {
        id = "settings",
        name = "Soma",
        glyph = "soma",
        glyph_size = 20,
        lit = function() return M.open.value == "settings" end,
        on_click = function() M.toggle("settings") end,
    }
    return the_cell, button
end

-- ---- A row's menu -----------------------------------------------------------------

local MENU_W = 200

local function item(label: string, act: () -> (), danger: boolean?): any
    local over = g.signal(false)
    return g.capsule {
        id = "menu-" .. string.lower((string.gsub(label, "%s+", "-"))),
        role = "button",
        name = label,
        height = look.row_height,
        direction = "row",
        align = "center",
        justify = "start",
        padding_x = 12,
        radius = look.round(look.row_height / 2),
        fill = function() return if over.value then look.hovered() else look.CLEAR end,
        rim_top = look.CLEAR,
        rim_bottom = look.CLEAR,
        transition = { fill = "ui_change" },
        on_hover = function(on: boolean) over.value = on end,
        on_press = function() end,
        on_click = function(button: number)
            if button == 272 then act() end
        end,
        g.text {
            text = label,
            color = function() return if danger then look.alert() else look.text() end,
            font = look.expressive,
            size = look.font_menu,
        },
    }
end

-- `t`: area() { w, h }.
function M.menu(t: { [string]: any }): any
    local tall = g.signal(0)
    return cell("menu", function() return tall.value end, {
        attach = "corner",
        offset_x = function() return math.clamp(M.at.value.x, 8, math.max(8, t.area().w - MENU_W - 8)) end,
        offset_y = function() return math.clamp(M.at.value.y, 8, math.max(8, t.area().h - tall.value - 8)) end,
        width = MENU_W,
        g.box {
            direction = "column",
            align = "stretch",
            padding = 8,
            on_size = function(_: number, h: number) tall.value = h end,
            g.each {
                direction = "column",
                align = "stretch",
                gap = 2,
                items = function() return M.items.value end,
                key = function(i: Item) return i.label end,
                row = function(i: () -> Item): any
                    local it = g.untracked(i)
                    return item(it.label, function()
                        M.close()
                        g.untracked(i).act()
                    end, it.danger)
                end,
            },
        },
    })
end

function M.show_menu(items: { Item }, x: number, y: number)
    M.items.value = items
    M.at.value = { x = x, y = y }
    M.show("menu")
end

-- What can be done to an application or a process. `copy(text)`.
function M.row_items(row: list.Row, copy: (string) -> ()): { Item }
    local first = row.process or row.group.roots[1] or row.group.processes[1]
    local items: { Item } = {}
    if first.state == "T" then
        table.insert(items, { label = "Resume", act = function() list.signal(row, "continue") end })
    else
        table.insert(items, { label = "Pause", act = function() list.signal(row, "stop") end })
    end
    if row.process ~= nil or #row.group.processes == 1 then
        table.insert(items, { label = "Copy the pid", act = function() copy(tostring(first.pid)) end })
    end
    table.insert(items, { label = "Copy the command", act = function()
        copy(if #first.command > 0 then table.concat(first.command, " ") else first.name)
    end })
    table.insert(items, { label = "Close", act = function() rows.ask(row, "term") end })
    table.insert(items, { label = "Force to close", act = function() rows.ask(row, "kill") end, danger = true })
    return items
end

-- ---- The sensors ------------------------------------------------------------------

local SENSORS_W = 560
-- `t`: area() { w, h }.
function M.sensors(t: { [string]: any }): (any, any)
    local tall = g.signal(0)
    local function most(): number return math.max(120, t.area().h - look.cell_height - look.margin_edge * 4) end
    local function full(): number return math.min(tall.value, most()) end
    local the_cell = cell("sensors", full, {
        left = look.margin_edge,
        bottom = look.margin_edge * 2 + look.cell_height,
        width = SENSORS_W,
        g.box {
            width = SENSORS_W,
            height = full,
            scroll = "y",
            clip = true,
            g.box {
                width = SENSORS_W,
                direction = "column",
                align = "stretch",
                on_size = function(_: number, h: number) tall.value = h end,
                sensors.new(SENSORS_W),
            },
        },
    })
    local button = ui.round {
        id = "sensors",
        name = "Sensors",
        glyph = "sensors",
        lit = function() return M.open.value == "sensors" end,
        on_click = function()
            sensors.start()
            M.toggle("sensors")
        end,
    }
    return the_cell, button
end

return M
