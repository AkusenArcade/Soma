--!strict
-- Figures as the window writes them: short, in units a person reads, their
-- decimals as the desktop has them. Memory by 1024, as Bioma's vitals cell.
local kit = require("@genoma/kit")
local M = {}

-- As the desktop writes numbers (Bioma's Settings → FORMATS).
local function comma(): boolean
    local d: any = kit.theme.desktop()
    return d ~= nil and type(d.formats) == "table" and d.formats.decimal_comma == true
end
local function number(v: number, decimals: number): string
    local s = string.format("%." .. decimals .. "f", v)
    return if comma() then (string.gsub(s, "%.", ",")) else s
end

local UNITS = { "B", "KB", "MB", "GB", "TB" }
function M.bytes(v: number): string
    local i = 1
    while v >= 1000 and i < #UNITS do
        v /= 1024
        i += 1
    end
    return number(v, if i >= 4 and v < 100 then 1 else 0) .. " " .. UNITS[i]
end
-- Bytes a second; nothing under a kilobyte.
function M.rate(v: number): string
    return if v < 1024 then "" else M.bytes(v) .. "/s"
end
-- 0…1 as a share; nothing where it would read 0.
function M.share(v: number): string
    local p = v * 100
    if p < 0.05 then return "" end
    return number(p, if p < 10 then 1 else 0) .. "%"
end
function M.percent(v: number): string return string.format("%d%%", math.round(math.clamp(v, 0, 1) * 100)) end

return M
