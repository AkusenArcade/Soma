--!strict
-- Soma, the suite's system monitor (docs/plan.md): how the machine is, who is
-- using it, and how to stop that one.
--
--   soma [cpu|memory|gpu|disk]             (the launcher)
--   genoma ipc soma sort|kind|find <text>  (GENOMA_IPC=soma)
local g = require("@genoma")
g.icon_dir(g.dir)
local clipboard = require("@genoma/clipboard")
local look = require("ui/look")
local ui = require("ui/controls")
local config = require("core/config")
local list = require("core/list")
local owners = require("core/owners")
local signs = require("ui/signs")
local rows = require("ui/rows")
local cells = require("ui/cells")

local asked = g.env("SOMA_SORT") or ""
if asked ~= "" then config.set("sort", asked) end

local EDGE = look.margin_edge
local area = g.signal({ w = 860, h = 640 })
local function inner(): number return area.value.w - EDGE * 2 end

-- ---- The kinds and the filter ------------------------------------------------------

local CHIPS = 32
local function chip(kind: { key: string, label: string }): any
    return ui.action {
        id = "kind-" .. kind.key,
        name = kind.label,
        label = function() return kind.label .. " " .. (list.counts.value[kind.key] or 0) end,
        present = function() return kind.key == "all" or (list.counts.value[kind.key] or 0) > 0 end,
        lit = function() return list.kind() == kind.key end,
        on_click = function() config.set("kind", kind.key) end,
    }
end
local bar: { [any]: any } = { direction = "row", align = "center", gap = 6, height = CHIPS, width = inner }
for _, kind in owners.KINDS do table.insert(bar, chip(kind)) end

-- What is typed anywhere goes here.
local filter = g.capsule {
    grow = 1,
    height = CHIPS,
    padding_x = 10,
    direction = "row",
    align = "center",
    gap = 8,
    radius = look.round(CHIPS / 2),
    fill = function() return g.colour.alpha(look.background(), 0.8) end,
    rim_top = function() return if list.filter.value ~= "" then look.primary() else look.node() end,
    rim_bottom = function() return if list.filter.value ~= "" then look.primary() else look.node() end,
    transition = { rim_top = "ui_change", rim_bottom = "ui_change" },
    ui.glyph("search", 14, function() return list.filter.value ~= "" end),
    g.field {
        id = "filter",
        grow = 1,
        size = look.font_text,
        font = look.expressive,
        color = look.text,
        caret_color = look.primary,
        selection_color = look.chosen,
        placeholder = "Name, command, pid",
        focused = true,
        text = function() return list.filter.value end,
        on_change = function(text: string)
            list.filter.value = text
            rows.marked.value = ""
        end,
        on_submit = function()
            if g.untracked(function() return rows.asking.value end) then
                rows.answer(true)
                return
            end
            local row = rows.marked_row()
            if row and row.group.kind ~= "kernel" then rows.ask(row, "term") end
        end,
    },
}
table.insert(bar, filter)

-- ---- The foot: a note, the settings ---------------------------------------------------

local note = g.signal("")
local noting: any = nil
local function say(text: string)
    note.value = text
    if noting then noting:stop() end
    noting = g.after(look.NOTE, function()
        noting = nil
        note.value = ""
        list.failed.value = ""
    end)
end
g.watch(function() return list.failed.value end, function(why: string) if why ~= "" then say(why) end end)

local settings_cell, settings_button = cells.settings()

local list_top = EDGE * 3 + signs.HEIGHT + CHIPS
rows.on_menu = function(row: list.Row, x: number, y: number)
    local scrolled = g.untracked(function() return rows.scrolled.value end)
    cells.show_menu(row, EDGE + x, list_top + rows.HEAD + y - scrolled)
end

local function key(name: string, _: string?, mods: any)
    if mods.logo then return end
    if name == "Up" then rows.step(-1)
    elseif name == "Down" then rows.step(1)
    elseif name == "Escape" then
        -- The nearest first.
        if g.untracked(function() return cells.open.value end) ~= "" then cells.close()
        elseif g.untracked(function() return rows.asking.value end) then rows.answer(false)
        elseif g.untracked(function() return rows.marked.value end) ~= "" then rows.marked.value = ""
        else list.filter.value = "" end
    end
end

g.ipc("soma", {
    -- A second `soma`, or Bioma's vitals cell, asking this window. TOKEN is
    -- the launcher's activation token ("-" for none).
    open = function(token: string, sort: string?): string
        if sort then config.set("sort", sort) end
        if token and token ~= "-" then g.activate(token) end
        return "ok"
    end,
    sort = function(by: string): string config.set("sort", by) return "ok" end,
    kind = function(kind: string): string config.set("kind", kind) return "ok" end,
    find = function(...: string): string list.filter.value = table.concat({ ... }, " ") return "ok" end,
})

return g.window {
    title = "Soma",
    app_id = "dev.akusen.soma",
    width = 860,
    height = 640,
    min = { 760, 400 },
    on_close = function() g.quit() end,
    g.capsule {
        id = "window",
        grow = 1,
        radius = 0,
        fill = look.background,
        rim_top = look.CLEAR,
        rim_bottom = look.CLEAR,
        direction = "column",
        align = "stretch",
        padding = EDGE,
        gap = EDGE,
        catch = true,
        on_key = key,
        on_size = function(w: number, h: number) area.value = { w = w, h = h } end,
        signs.new(inner),
        g.box(bar),
        rows.new(inner, function() return area.value.h - list_top - EDGE * 2 - look.cell_height end),
        g.box {
            direction = "row",
            align = "center",
            justify = "between",
            height = look.cell_height,
            g.text {
                text = function() return note.value end,
                padding_x = 10,
                color = function() return if list.failed.value ~= "" then look.alert() else look.text_faint() end,
                font = look.expressive,
                size = look.font_text,
            },
            settings_button,
        },
        -- A press outside an open cell closes it.
        g.box {
            overlay = true,
            attach = "corner",
            present = function() return cells.open.value ~= "" end,
            width = function() return area.value.w end,
            height = function() return area.value.h end,
            on_press = function() end,
            on_click = function() cells.close() end,
        },
        settings_cell,
        cells.menu {
            area = function() return area.value end,
            copy = function(text: string)
                clipboard:set_text(text)
                say("Copied")
            end,
        },
    },
}
