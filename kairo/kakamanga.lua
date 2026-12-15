--- KakaManga provider ported from MangaProvider.kt / KakaMangaHelper.
local Net = require("kairo/net")
local Text = require("kairo/text")

local M = {}

local KAKA_BASE = "https://www.kakamanga.com"
local KAKA_CDN = "https://img-r1.2xstorage.com"

function M.findChaptersForManga(manga, msg_or_widget)
    local titles = {}
    local seen_t = {}
    for _, t in ipairs({ manga.alt_en, manga.title, manga.alt_pt_br }) do
        if type(t) == "string" and t ~= "" and not seen_t[t] then
            seen_t[t] = true
            titles[#titles + 1] = t
        end
    end

    local tried_slugs = {}
    for _, title in ipairs(titles) do
        local base_slug = Text.slugify(title)
        if base_slug ~= "" then
            local candidates = { base_slug }
            local stripped = base_slug:gsub("%-official$", "")
            if stripped ~= base_slug and stripped ~= "" then
                candidates[#candidates + 1] = stripped
            end

            for _, slug in ipairs(candidates) do
                if not tried_slugs[slug] then
                    tried_slugs[slug] = true
                    local html, html_err = Net.fetchText(KAKA_BASE .. "/manga/" .. slug, nil, msg_or_widget, 8, 20)
                    if html_err == "CANCELLED" then
                        return {}, "CANCELLED"
                    end
                    if html and (html:find("window.chapter_data", 1, true) or html:find("/api/manga/", 1, true)) then
                        local root, root_err = Net.fetchJSON(KAKA_BASE .. "/api/manga/" .. slug .. "/chapters?limit=-1", nil, msg_or_widget, 10, 25)
                        if root_err == "CANCELLED" then
                            return {}, "CANCELLED"
                        end
                        if root and type(root.data) == "table" and type(root.data.chapters) == "table" then
                            local out = {}
                            for _, c in ipairs(root.data.chapters) do
                                if type(c) == "table" and type(c.chapter_slug) == "string" then
                                    local ch_num = c.chapter_num ~= nil and tostring(c.chapter_num) or nil
                                    local ch_name = type(c.chapter_name) == "string" and c.chapter_name or nil
                                    if ch_name == ("Chapter " .. tostring(ch_num)) then
                                        ch_name = nil
                                    end
                                    out[#out + 1] = {
                                        id = "kaka__" .. slug .. "__" .. c.chapter_slug,
                                        kaka_slug = slug,
                                        kaka_chapter_slug = c.chapter_slug,
                                        source = "kakamanga",
                                        number = ch_num,
                                        title = ch_name,
                                        lang = "en",
                                        pages_count = 0,
                                        group = "KakaManga",
                                        publish_at = type(c.updated_at) == "string" and c.updated_at or "",
                                    }
                                end
                            end
                            if #out > 0 then
                                table.sort(out, function(a, b)
                                    local na = tonumber(a.number) or -1
                                    local nb = tonumber(b.number) or -1
                                    if na ~= nb then return na > nb end
                                    return tostring(a.id) > tostring(b.id)
                                end)
                                return out, nil
                            end
                        end
                    end
                end
            end
        end
    end

    return {}, nil
end

--- Direct (non-Trapper) call for use inside download subprocesses.
function M.getPagesDirect(slug, chapter_slug)
    local url = KAKA_BASE .. "/manga/" .. slug .. "/" .. chapter_slug
    local ok, code, html = Net.httpGet(url, { ["Referer"] = KAKA_BASE .. "/" }, 12, 30)
    if not ok then return nil, tostring(html or code) end
    if code ~= 200 then return nil, "HTTP " .. tostring(code) end

    local seen = {}
    local pages = {}
    for m_slug, m_ch, m_num, m_ext in html:gmatch("https://img[a-zA-Z0-9%-]*%.2xstorage%.com/([a-zA-Z0-9%-]+)/([0-9]+%.?[0-9]*)/([0-9]+)%.([a-zA-Z]+)") do
        local ext_low = m_ext:lower()
        if ext_low == "webp" or ext_low == "jpg" or ext_low == "jpeg" or ext_low == "png" then
            local path = m_slug .. "/" .. m_ch .. "/" .. m_num .. "." .. m_ext
            if not seen[path] then
                seen[path] = true
                pages[#pages + 1] = {
                    url = KAKA_CDN .. "/" .. path,
                    num = tonumber(m_num) or 0,
                }
            end
        end
    end

    table.sort(pages, function(a, b) return a.num < b.num end)

    local urls = {}
    for _, p in ipairs(pages) do
        urls[#urls + 1] = p.url
    end
    if #urls == 0 then
        return nil, "Nenhuma página encontrada no KakaManga"
    end
    return urls, nil
end

return M
