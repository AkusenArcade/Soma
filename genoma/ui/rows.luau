--!strict
-- The list: an application a row, its processes under it once opened. A
-- question about closing one is asked in its own row.
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")
local scroll_mark = require("ui/scroll_mark")
local config = require("core/config")
local format = require("core/format")
local list = require("core/list")
local owners = require("core/owners")

local M = {}

local ROW, HEAD, PAD, GAP = 36, 28, 10, 10
local COUNT_W, END_W, INDENT = 40, 28, 16
local COLUMNS = {
    { key = "cpu", label = "CPU", width = 64 },
    { key = "memory", label = "RAM", width = 76 },
    { key = "gpu", label = "GPU", width = 64 },
    { key = "disk", label = "Disk", width = 88 },
}

-- What is asked, in the row it is about, and what is done on a yes.
M.asking = g.signal(nil :: { key: string, text: string, yes: string, act: () -> () }?)
-- The row the keys stand on.
M.marked = g.signal("")
M.on_menu = function(_: list.Row, _: number, _: number) end
-- The rows on show, for the keys: the services' page puts its own.
M.shown = function(): { any } return list.rows.value end

local function name_of(row: list.Row): string
    return if row.process then owners.name(row.process) else row.group.name
end

function M.answer(yes: boolean)
    local a = g.untracked(function() return M.asking.value end)
    M.asking.value = nil
    if a and yes then a.act() end
end

function M.ask(row: list.Row, what: list.What)
    local vital = if row.process then owners.is_vital(row.process) else row.group.vital
    local text = if what == "kill" then "Force " .. name_of(row) .. " to close?" else "Close " .. name_of(row) .. "?"
    if vital then text ..= " It ends the session."
    elseif what == "kill" then text ..= " What is not saved is lost." end
    M.asking.value = { key = row.key, text = text, yes = "Close", act = function() list.signal(row, what) end }
end
-- The answers, at the end of the row that is asked about.
function M.answers(asked: () -> boolean): any
    return g.box {
        present = asked,
        direction = "row",
        align = "center",
        gap = 8,
        ui.action { id = "ask-no", label = "Cancel", on_click = function() M.answer(false) end },
        ui.action {
            id = "ask-yes",
            name = "Yes",
            label = function() return if M.asking.value then M.asking.value.yes else "" end,
            kind = "filled",
            on_click = function() M.answer(true) end,
        },
    }
end

function M.index_of(key: string): number
    for i, row in g.untracked(M.shown) do
        if row.key == key then return i end
    end
    return 0
end
function M.step(by: number)
    local rows = g.untracked(M.shown)
    if #rows == 0 then return end
    local at = M.index_of(g.untracked(function() return M.marked.value end))
    M.marked.value = rows[math.clamp(at + by, 1, #rows)].key
end
function M.marked_row(): any
    return g.untracked(M.shown)[M.index_of(g.untracked(function() return M.marked.value end))]
end

local function figure(text: () -> string, width: number, by: string?): any
    return g.box {
        width = width,
        direction = "row",
        justify = "end",
        g.text {
            text = text,
            color = function() return if by ~= nil and config.get("sort") == by then look.text() else look.text_muted() end,
            font = look.technical,
            size = look.font_meta,
            tabular = true,
        },
    }
end

local FIGURES: { [string]: (any) -> string } = {
    cpu = function(r) return format.share(list.cpu_share(r.cpu)) end,
    memory = function(r) return if r.memory > 0 then format.bytes(r.memory) else "" end,
    gpu = function(r) return if r.gpu == nil then "–" else format.share(list.gpu_share(r.gpu)) end,
    disk = function(r)
        local d = if r.processes then r.disk elseif r.read then r.read + (r.written or 0) else nil
        return if d == nil then "–" else format.rate(d)
    end,
}

local function row_of(width: () -> number): (() -> list.Row, any) -> any
    local fixed = COUNT_W + END_W + GAP * (#COLUMNS + 2) + PAD * 2
    for _, c in COLUMNS do fixed += c.width end
    return function(item: () -> list.Row, index: () -> number): any
        local over = g.signal(false)
        local function data(): any return item().process or item().group end
        local function asked(): boolean
            local a = M.asking.value
            return a ~= nil and a.key == item().key
        end
        local function opened(): boolean return item().process == nil and list.opened.value[item().key] == true end
        local function inset(): number return if item().process then 44 + math.min(item().depth, 6) * INDENT else 0 end
        local function name_w(): number return math.max(60, width() - fixed - inset()) end
        local function icon(): string
            local name = item().group.icon
            if name == "" then return "" end
            if string.sub(name, 1, 1) == "/" then return name end
            return g.icon_path(name, 22) or ""
        end
        local figures: { [any]: any } = {
            present = function() return not asked() end,
            direction = "row",
            align = "center",
            gap = GAP,
            figure(function()
                local group = item().group
                return if item().process == nil and #group.processes > 1 then tostring(#group.processes)
                    elseif item().process then tostring((item().process :: any).pid) else ""
            end, COUNT_W),
        }
        for _, c in COLUMNS do
            table.insert(figures, figure(function() return FIGURES[c.key](data()) end, c.width, c.key))
        end
        table.insert(figures, g.box {
            role = "button",
            name = "Close",
            id = "close-" .. g.untracked(item).key,
            width = END_W,
            height = ROW,
            align = "center",
            justify = "center",
            opacity = function() return if over.value then 1 else 0 end,
            transition = { opacity = "ui_change" },
            on_click = function(button: number)
                if button == 272 and g.untracked(item).group.kind ~= "kernel" then M.ask(g.untracked(item), "term") end
            end,
            g.box { present = function() return item().group.kind ~= "kernel" end, ui.glyph("close", 14, function() return false end) },
        })
        return g.capsule {
            id = "row-" .. g.untracked(item).key,
            width = width,
            height = ROW,
            padding_x = PAD,
            direction = "row",
            align = "center",
            justify = "between",
            radius = look.round(look.radius_well),
            fill = function()
                if asked() then return g.colour.alpha(look.alert(), 0.12) end
                if M.marked.value == item().key then return look.chosen() end
                return if over.value then look.hovered() else look.CLEAR
            end,
            rim_top = look.CLEAR,
            rim_bottom = look.CLEAR,
            on_hover = function(on: boolean) over.value = on end,
            on_press = function() end,
            on_click = function(button: number, x: number, y: number)
                local row = g.untracked(item)
                if button == 273 then
                    M.on_menu(row, x, g.untracked(index) * ROW + (y - ROW))
                elseif button == 272 and row.process == nil and not g.untracked(asked) then
                    list.toggle(row.key)
                end
            end,
            on_long_press = function(x: number, y: number): boolean
                M.on_menu(g.untracked(item), x, g.untracked(index) * ROW + (y - ROW))
                return true
            end,
            g.box {
                direction = "row",
                align = "center",
                gap = GAP,
                g.box { width = inset, present = function() return item().process ~= nil end },
                g.box {
                    present = function() return item().process == nil end,
                    width = 14,
                    g.icon {
                        width = 14,
                        height = 14,
                        icon = "icons/chevron-right",
                        color = look.text_faint,
                        rotate = function() return if opened() then 90 else 0 end,
                        transition = { rotate = "ui_change" },
                    },
                },
                g.box {
                    present = function() return item().process == nil end,
                    width = 22,
                    height = 22,
                    align = "center",
                    justify = "center",
                    g.icon { present = function() return icon() ~= "" end, width = 22, height = 22, icon = icon },
                    -- What has no picture of its own: a cell, quiet.
                    g.capsule {
                        present = function() return icon() == "" end,
                        width = 10,
                        height = 10,
                        radius = 5,
                        fill = look.CLEAR,
                        rim_top = look.node,
                        rim_bottom = look.node,
                    },
                },
                g.text {
                    text = function()
                        local a = M.asking.value
                        return if a and asked() then a.text else name_of(item())
                    end,
                    max_width = function() return if asked() then width() - 280 else name_w() - 56 end,
                    ellipsize = "end",
                    color = function() return if item().process then look.text_muted() else look.text() end,
                    font = look.expressive,
                    size = function() return if item().process then look.font_text else look.font_name end,
                    weight = function() return if item().process then 400 else look.weight_name end,
                },
                g.text {
                    present = function()
                        local p = item().process
                        return p ~= nil and p.state == "T" and not asked()
                    end,
                    text = "paused",
                    color = look.text_faint,
                    font = look.expressive,
                    size = look.font_secondary,
                },
            },
            g.box(figures),
            M.answers(asked),
        }
    end
end

function M.title(key: string, label: string, width: number?, of: string?): any
    local over = g.signal(false)
    return g.box {
        id = (of or "") .. "by-" .. key,
        role = "button",
        name = "Order by " .. label,
        width = width,
        grow = if width then nil else 1,
        height = HEAD,
        direction = "row",
        align = "center",
        justify = if width then "end" else "start",
        on_hover = function(on: boolean) over.value = on end,
        on_press = function() end,
        on_click = function(button: number) if button == 272 then config.set("sort", key) end end,
        ui.label(label, function() return if config.get("sort") == key or over.value then look.text() else look.text_faint() end),
    }
end

-- How far the list is scrolled.
M.scrolled = g.signal(0)

function M.new(width: () -> number, height: () -> number): any
    local function tall(): number return math.max(ROW, height() - HEAD) end
    local scroller = scroll_mark.new { height = tall, x = function() return width() - 3 end }
    local head: { [any]: any } = { direction = "row", align = "center", gap = GAP, padding_x = PAD, width = width, height = HEAD,
        M.title("name", "Name"), g.box { width = COUNT_W } }
    for _, c in COLUMNS do table.insert(head, M.title(c.key, c.label, c.width)) end
    table.insert(head, g.box { width = END_W })
    return g.box {
        present = function() return list.kind() ~= "service" end,
        direction = "column",
        align = "stretch",
        width = width,
        height = height,
        g.box(head),
        g.box {
            width = width,
            height = tall,
            on_hover = function(on: boolean) list.held.value = on end,
            g.list {
                id = "list",
                width = width,
                height = tall,
                clip = true,
                fade_bottom = scroller.fade,
                row_height = ROW,
                items = function() return list.rows.value end,
                key = function(row: list.Row) return row.key end,
                row = row_of(width),
                reveal = function()
                    local key = M.marked.value
                    return if key == "" then nil else M.index_of(key)
                end,
                on_scroll = function(offset: number, room: number)
                    M.scrolled.value = offset
                    scroller.follow(offset, room)
                end,
            },
            scroller.mark,
        },
    }
end
M.HEAD, M.ROW = HEAD, ROW

return M
