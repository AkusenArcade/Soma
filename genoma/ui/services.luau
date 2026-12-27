--!strict
-- The services' page: what each is doing, whether it starts by itself, what it
-- uses; its last log lines under it once opened. Questions are asked in the
-- row, as the applications' are (ui/rows.luau).
local g = require("@genoma")
local look = require("ui/look")
local ui = require("ui/controls")
local scroll_mark = require("ui/scroll_mark")
local config = require("core/config")
local format = require("core/format")
local list = require("core/list")
local services = require("core/services")
local rows = require("ui/rows")

local M = {}

local ROW, HEAD, PAD, GAP = rows.ROW, rows.HEAD, 10, 10
local STATE_W, START_W, CPU_W, RAM_W, END_W, NAME_W = 80, 84, 64, 76, 28, 230

M.scrolled = g.signal(0)
M.on_menu = function(_: services.Service, _: number, _: number) end

local function runs(s: services.Service): boolean return s.state == "running" or s.state == "done" or s.state == "starting" end

function M.ask(s: services.Service, what: services.What)
    local verbs = { stop = "Stop", restart = "Restart", disable = "Disable" }
    local text = `{verbs[what]} {s.name}?`
    if s.vital then text ..= " It may end the session." end
    rows.asking.value = { key = s.key, text = text, yes = verbs[what], act = function() services.act(s, what) end }
end
-- What the row's own button and Enter do: stop what runs, start what does not.
function M.press(s: services.Service)
    if runs(s) then M.ask(s, "stop") else services.act(s, "start") end
end

local function words(text: () -> string, width: number, justify: string, colour: () -> string, technical: boolean): any
    return g.box {
        width = width,
        direction = "row",
        justify = justify,
        g.text {
            text = text,
            max_width = width,
            ellipsize = "end",
            color = colour,
            font = if technical then look.technical else look.expressive,
            size = if technical then look.font_meta else look.font_secondary,
            tabular = technical,
        },
    }
end

local function row_of(width: () -> number): (() -> services.Row, any) -> any
    return function(item: () -> services.Row, index: () -> number): any
        local over = g.signal(false)
        local first = g.untracked(item)
        if first.line then
            return g.box {
                width = width,
                height = ROW,
                padding_left = PAD + 24,
                direction = "row",
                align = "center",
                g.text {
                    text = function() return item().line or "" end,
                    max_width = function() return width() - PAD * 2 - 24 end,
                    ellipsize = "end",
                    color = look.text_muted,
                    font = look.expressive,
                    size = look.font_secondary,
                },
            }
        end
        local function s(): services.Service return item().service end
        local function asked(): boolean return rows.asking.value ~= nil and rows.asking.value.key == item().key end
        local function failed(): boolean return s().state == "failed" end
        return g.capsule {
            id = "service-" .. first.key,
            width = width,
            height = ROW,
            padding_x = PAD,
            direction = "row",
            align = "center",
            justify = "between",
            radius = look.round(look.radius_well),
            fill = function()
                if asked() then return g.colour.alpha(look.alert(), 0.12) end
                if rows.marked.value == item().key then return look.chosen() end
                return if over.value then look.hovered() else look.CLEAR
            end,
            rim_top = look.CLEAR,
            rim_bottom = look.CLEAR,
            on_hover = function(on: boolean) over.value = on end,
            on_press = function() end,
            on_click = function(button: number, x: number, y: number)
                if button == 273 then M.on_menu(g.untracked(s), x, g.untracked(index) * ROW + (y - ROW))
                elseif button == 272 and not g.untracked(asked) then services.toggle(g.untracked(s)) end
            end,
            on_long_press = function(x: number, y: number): boolean
                M.on_menu(g.untracked(s), x, g.untracked(index) * ROW + (y - ROW))
                return true
            end,
            g.box {
                direction = "row",
                align = "center",
                gap = GAP,
                g.icon {
                    width = 14,
                    height = 14,
                    icon = "icons/chevron-right",
                    color = look.text_faint,
                    rotate = function() return if services.opened.value == item().key then 90 else 0 end,
                    transition = { rotate = "ui_change" },
                },
                g.text {
                    text = function() return if asked() then (rows.asking.value :: any).text else s().name end,
                    max_width = function() return if asked() then width() - 260 else NAME_W end,
                    ellipsize = "end",
                    color = function() return if failed() then look.alert() elseif s().state == "stopped" then look.text_faint() else look.text() end,
                    font = look.expressive,
                    size = look.font_name,
                    weight = look.weight_name,
                },
                g.text {
                    present = function() return not asked() end,
                    text = function() return s().description end,
                    max_width = function()
                        return math.max(0, width() - PAD * 2 - 24 - NAME_W - STATE_W - START_W - CPU_W - RAM_W - END_W - GAP * 7)
                    end,
                    ellipsize = "end",
                    color = look.text_faint,
                    font = look.expressive,
                    size = look.font_secondary,
                },
            },
            g.box {
                present = function() return not asked() end,
                direction = "row",
                align = "center",
                gap = GAP,
                words(function() return s().state end, STATE_W, "start", function() return if failed() then look.alert() else look.text_muted() end, false),
                words(function() return s().enabled end, START_W, "start", look.text_faint, false),
                words(function() return format.share(list.cpu_share(s().cpu)) end, CPU_W, "end", look.text_muted, true),
                words(function() return if s().memory > 0 then format.bytes(s().memory) else "" end, RAM_W, "end", look.text_muted, true),
                g.box {
                    id = "press-" .. first.key,
                    role = "button",
                    name = "Start or stop",
                    width = END_W,
                    height = ROW,
                    align = "center",
                    justify = "center",
                    opacity = function() return if over.value then 1 else 0 end,
                    transition = { opacity = "ui_change" },
                    on_click = function(button: number) if button == 272 then M.press(g.untracked(s)) end end,
                    g.box { present = function() return runs(s()) end, ui.glyph("stop", 14, function() return false end) },
                    g.box { present = function() return not runs(s()) end, ui.glyph("play", 14, function() return false end) },
                },
            },
            rows.answers(asked),
        }
    end
end

function M.new(width: () -> number, height: () -> number): any
    local function tall(): number return math.max(ROW, height() - HEAD) end
    local scroller = scroll_mark.new { height = tall, x = function() return width() - 3 end }
    local title = rows.title
    return g.box {
        present = services.on_show,
        direction = "column",
        align = "stretch",
        width = width,
        height = height,
        g.box {
            direction = "row",
            align = "center",
            gap = GAP,
            padding_x = PAD,
            width = width,
            height = HEAD,
            title("name", "Name", nil, "services-"),
            g.box { width = STATE_W, direction = "row", ui.label("State", look.text_faint) },
            g.box { width = START_W, direction = "row", ui.label("At start", look.text_faint) },
            title("cpu", "CPU", CPU_W, "services-"),
            title("memory", "RAM", RAM_W, "services-"),
            g.box { width = END_W },
        },
        g.box {
            width = width,
            height = tall,
            g.list {
                id = "services",
                width = width,
                height = tall,
                clip = true,
                fade_bottom = scroller.fade,
                row_height = ROW,
                items = function() return services.rows.value end,
                key = function(row: services.Row) return row.key end,
                row = row_of(width),
                reveal = function()
                    local key = rows.marked.value
                    return if key == "" then nil else rows.index_of(key)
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

-- What can be done to one. `copy(text)`.
function M.items(s: services.Service, copy: (string) -> ()): { any }
    local out = {}
    if runs(s) then
        table.insert(out, { label = "Restart", act = function() M.ask(s, "restart") end })
    else
        table.insert(out, { label = "Start", act = function() services.act(s, "start") end })
    end
    if s.enabled == "enabled" then
        table.insert(out, { label = "Not at start", act = function() M.ask(s, "disable") end })
    elseif s.enabled == "disabled" then
        table.insert(out, { label = "At every start", act = function() services.act(s, "enable") end })
    end
    table.insert(out, { label = "Copy the name", act = function() copy(s.unit) end })
    if runs(s) then table.insert(out, { label = "Stop", act = function() M.ask(s, "stop") end, danger = true }) end
    return out
end

return M
