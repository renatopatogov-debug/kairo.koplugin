--- Text, slugify, ASCII folding, and HTML decoding helpers for Kairo Manga.
local M = {}

local ACCENT_MAP = {
    ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a", ["å"] = "a",
    ["Á"] = "A", ["À"] = "A", ["Â"] = "A", ["Ã"] = "A", ["Ä"] = "A", ["Å"] = "A",
    ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
    ["É"] = "E", ["È"] = "E", ["Ê"] = "E", ["Ë"] = "E",
    ["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
    ["Í"] = "I", ["Ì"] = "I", ["Î"] = "I", ["Ï"] = "I",
    ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o",
    ["Ó"] = "O", ["Ò"] = "O", ["Ô"] = "O", ["Õ"] = "O", ["Ö"] = "O",
    ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
    ["Ú"] = "U", ["Ù"] = "U", ["Û"] = "U", ["Ü"] = "U",
    ["ç"] = "c", ["Ç"] = "C", ["ñ"] = "n", ["Ñ"] = "N",
    ["ý"] = "y", ["ÿ"] = "y", ["Ý"] = "Y",
}

local NAMED_ENTITIES = {
    amp = "&",
    quot = '"',
    ["#039"] = "'",
    ["#39"] = "'",
    apos = "'",
    lt = "<",
    gt = ">",
    nbsp = " ",
    ndash = "-",
    mdash = "-",
    hellip = "...",
    ldquo = '"',
    rdquo = '"',
    lsquo = "'",
    rsquo = "'",
}

local function utf8_from_codepoint(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(
            0xC0 + math.floor(cp / 0x40),
            0x80 + (cp % 0x40)
        )
    elseif cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 0x1000),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    elseif cp <= 0x10FFFF then
        return string.char(
            0xF0 + math.floor(cp / 0x40000),
            0x80 + (math.floor(cp / 0x1000) % 0x40),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    end
    return ""
end

function M.trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.asciiLower(s)
    if type(s) ~= "string" then return "" end
    local folded = s:gsub("[%z\1-\127\194-\244][\128-\191]*", function(ch)
        return ACCENT_MAP[ch] or ch
    end)
    return folded:lower()
end

function M.decodeHtml(raw, strip_tags)
    if type(raw) ~= "string" then return "" end
    local s = raw
    if strip_tags then
        s = s:gsub("<[^>]+>", " ")
    end
    s = s:gsub("&#(%d+);", function(num)
        local cp = tonumber(num)
        if cp and cp >= 1 and cp <= 0x10FFFF then
            return utf8_from_codepoint(cp)
        end
        return ""
    end)
    s = s:gsub("&#[xX](%x+);", function(hex)
        local cp = tonumber(hex, 16)
        if cp and cp >= 1 and cp <= 0x10FFFF then
            return utf8_from_codepoint(cp)
        end
        return ""
    end)
    s = s:gsub("&([#%w]+);", function(ent)
        return NAMED_ENTITIES[ent] or ("&" .. ent .. ";")
    end)
    s = s:gsub("%s+", " ")
    return M.trim(s)
end

function M.slugify(title)
    if type(title) ~= "string" then return "" end
    local s = M.asciiLower(title)
    s = s:gsub("[^a-z0-9]+", "-")
    s = s:gsub("^%-+", ""):gsub("%-+$", "")
    return s
end

function M.sanitizeFilename(name)
    if type(name) ~= "string" or name == "" then return "manga" end
    local s = name:gsub('[%c\\/:*?"<>|]', "_")
    s = s:gsub("%s+", " ")
    s = s:gsub("^[%.%s]+", ""):gsub("[%.%s]+$", "")
    if #s > 80 then
        local out = {}
        local len = 0
        for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            if len + #ch > 80 then break end
            out[#out + 1] = ch
            len = len + #ch
        end
        s = table.concat(out)
        s = s:gsub("^[%.%s]+", ""):gsub("[%.%s]+$", "")
    end
    if s == "" then return "manga" end
    return s
end

function M.titlesMatch(a, b)
    local sa = M.slugify(a)
    local sb = M.slugify(b)
    return sa ~= "" and sa == sb
end

return M
