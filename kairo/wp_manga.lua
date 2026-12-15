--- WordPress PT-BR manga sites (MangaLivre / MangaLer) ported from WpMangaHelper.
local Net = require("kairo/net")
local Text = require("kairo/text")

local M = {}

M.SITES = {
    { key = "mlblog", label = "MangaLivre", source_id = "mangalivre", base_url = "https://mangalivre.blog" },
    { key = "mlsite", label = "MangaLer",   source_id = "mangaler",   base_url = "https://mangaler.site" },
}

local SITE_BY_SOURCE = {}
local SITE_BY_KEY = {}
for _, s in ipairs(M.SITES) do
    SITE_BY_SOURCE[s.source_id] = s
    SITE_BY_KEY[s.key] = s
end

local GENERIC_LABELS = {
    ["iniciar leitura"] = true,
    ["ler"] = true,
    ["continuar"] = true,
    ["read"] = true,
    ["abrir"] = true,
}

local IGNORED_IMG_TOKENS = {
    "logo", "avatar", "icon", "flagcdn", "gravatar", "emoji", "banner", "doubleclick", ".svg", ".gif",
}

function M.siteBySource(source_id)
    if type(source_id) ~= "string" then return nil end
    return SITE_BY_SOURCE[source_id:lower()]
end

function M.siteByKey(key)
    return SITE_BY_KEY[key]
end

local function extractSlugFromUrl(url)
    if type(url) ~= "string" then return nil end
    local clean = Text.trim(url):gsub("/+$", "")
    local slug = clean:match("/([^/]+)$")
    if slug and slug ~= "" then return slug end
    return nil
end

local function normalizeChapterRelPath(href)
    if type(href) ~= "string" then return nil end
    local idx = href:lower():find("/capitulo/", 1, true)
    if not idx then return nil end
    local rel = href:sub(idx + 1):gsub("^/+", ""):gsub("/+$", "")
    if rel ~= "" then return rel end
    return nil
end

local function isBetterLabel(candidate, current)
    local clow = candidate:lower()
    local curlow = current:lower()
    local cur_gen = GENERIC_LABELS[curlow] or curlow == ""
    local cand_gen = GENERIC_LABELS[clow] or clow == ""
    if cand_gen then return false end
    if cur_gen then return true end
    return #candidate > #current
end

local function extractChapterNumber(label, rel_path)
    local low_label = Text.asciiLower(label)
    local num = low_label:match("capitulo%s*([0-9]+%.?[0-9]*)")
        or low_label:match("cap%.?%s*([0-9]+%.?[0-9]*)")
        or low_label:match("chapter%s*([0-9]+%.?[0-9]*)")
        or low_label:match("ch%.?%s*([0-9]+%.?[0-9]*)")
    if num and num ~= "" then return num end

    local a, b = rel_path:match("capitulo%-([0-9]+)%-([0-9]+)")
    if a and b then return a .. "." .. b end
    local c = rel_path:match("capitulo%-([0-9]+)")
        or rel_path:match("cap%-([0-9]+)")
        or rel_path:match("chapter%-([0-9]+)")
        or rel_path:match("%-([0-9]+)/?$")
    return c
end

local function cleanChapterTitle(raw_label, number)
    if not raw_label or raw_label == "" or GENERIC_LABELS[raw_label:lower()] then
        return nil
    end
    local after_colon = raw_label:match(":%s*(.+)$")
    local cleaned = (after_colon and after_colon ~= "") and Text.trim(after_colon) or raw_label
    if number then
        local sc = Text.slugify(cleaned)
        if sc == Text.slugify("capitulo " .. number) or sc == Text.slugify(tostring(number)) then
            return nil
        end
    end
    return cleaned ~= "" and cleaned or nil
end

function M.searchSite(site, query, msg_or_widget)
    local q = Text.trim(query)
    if q == "" then return {}, nil end
    local url = site.base_url .. "/wp-json/wp/v2/manga?search=" .. Net.urlEncode(q) .. "&_embed=1&per_page=10"
    local arr, err = Net.fetchJSON(url, nil, msg_or_widget, 8, 20)
    if not arr then return {}, err end

    local seen = {}
    local out = {}
    for _, obj in ipairs(arr) do
        if type(obj) == "table" then
            local slug = (type(obj.slug) == "string" and obj.slug ~= "" and Text.trim(obj.slug))
                or extractSlugFromUrl(obj.link)
            if slug and not seen[slug] then
                seen[slug] = true
                local raw_title = type(obj.title) == "table" and obj.title.rendered or ""
                local title = Text.decodeHtml(raw_title, true)
                if title == "" then title = slug:gsub("%-", " ") end

                local raw_desc = type(obj.content) == "table" and obj.content.rendered or ""
                local desc = Text.decodeHtml(raw_desc, true)

                local cover
                if type(obj._embedded) == "table" and type(obj._embedded["wp:featuredmedia"]) == "table" then
                    local media = obj._embedded["wp:featuredmedia"][1]
                    if type(media) == "table" and type(media.source_url) == "string" and media.source_url:match("^https?://") then
                        cover = media.source_url
                    end
                end

                out[#out + 1] = {
                    id = "wpmg_item__" .. site.key .. "__" .. slug,
                    wp_site_key = site.key,
                    wp_slug = slug,
                    source = site.source_id,
                    title = title,
                    alt_pt_br = title,
                    description = desc,
                    cover_url = cover,
                }
            end
        end
    end
    return out, nil
end

function M.parseChaptersFromHtml(html, site)
    if type(html) ~= "string" or html == "" then return {} end
    local grouped = {}
    local order = {}

    for href, inner in html:gmatch("<[aA][^>]+href=[\"']([^\"'#?]-/capitulo/[^\"'#?]+/?)[\"'][^>]*>(.-)</[aA]>") do
        local rel_path = normalizeChapterRelPath(Text.trim(href))
        if rel_path then
            local label = Text.decodeHtml(inner, true)
            if not grouped[rel_path] then
                grouped[rel_path] = label
                order[#order + 1] = rel_path
            elseif isBetterLabel(label, grouped[rel_path]) then
                grouped[rel_path] = label
            end
        end
    end

    if #order == 0 then return {} end

    local chapters = {}
    for _, rel_path in ipairs(order) do
        local raw_label = grouped[rel_path]
        local num = extractChapterNumber(raw_label, rel_path)
        chapters[#chapters + 1] = {
            id = "wpmg__" .. site.key .. "__" .. rel_path,
            wp_site_key = site.key,
            wp_rel_path = rel_path,
            source = site.source_id,
            number = num,
            title = cleanChapterTitle(raw_label, num),
            lang = "pt-br",
            pages_count = 0,
            group = site.label,
        }
    end

    table.sort(chapters, function(a, b)
        local na = tonumber(a.number) or -1
        local nb = tonumber(b.number) or -1
        if na ~= nb then return na > nb end
        return tostring(a.id) > tostring(b.id)
    end)

    return chapters
end

function M.getChaptersBySlug(site, slug, msg_or_widget)
    local html, err = Net.fetchText(site.base_url .. "/manga/" .. slug .. "/", nil, msg_or_widget, 10, 25)
    if not html then return {}, err end
    return M.parseChaptersFromHtml(html, site), nil
end

function M.findChaptersForManga(manga, only_site, msg_or_widget)
    local sites = only_site and { only_site } or M.SITES
    local titles = {}
    local seen_t = {}
    for _, t in ipairs({ manga.alt_pt_br, manga.title, manga.alt_en }) do
        if type(t) == "string" and t ~= "" and not seen_t[t] then
            seen_t[t] = true
            titles[#titles + 1] = t
        end
    end

    for _, site in ipairs(sites) do
        local tried_slugs = {}
        for _, title in ipairs(titles) do
            local hits, s_err = M.searchSite(site, title, msg_or_widget)
            if s_err == "CANCELLED" then
                return {}, nil, "CANCELLED"
            end

            local matched_slug
            for _, h in ipairs(hits) do
                if Text.titlesMatch(h.title, title) then
                    matched_slug = h.wp_slug
                    break
                end
            end
            if not matched_slug then
                local s = Text.slugify(title)
                if s ~= "" then matched_slug = s end
            end

            if matched_slug and not tried_slugs[matched_slug] then
                tried_slugs[matched_slug] = true
                local chs, c_err = M.getChaptersBySlug(site, matched_slug, msg_or_widget)
                if c_err == "CANCELLED" then
                    return {}, nil, "CANCELLED"
                end
                if #chs > 0 then
                    return chs, site, nil
                end
            end
        end
    end
    return {}, nil, nil
end

local IMG_ATTR_PATTERNS = {
    "data%-lazy%-src=[\"']([^\"']+)[\"']",
    "data%-src=[\"']([^\"']+)[\"']",
    "data%-original=[\"']([^\"']+)[\"']",
    "src=[\"']([^\"']+)[\"']",
}

local function pickImageSrc(tag)
    for _, pat in ipairs(IMG_ATTR_PATTERNS) do
        local candidate = tag:match(pat)
        if candidate then
            candidate = Text.trim(candidate)
            if candidate ~= "" and not candidate:lower():match("^data:") then
                return candidate
            end
        end
    end
    return nil
end

local function extractPagesFromHtml(html, base_url)
    if type(html) ~= "string" or html == "" then return {} end

    local start_idx
    for _, marker in ipairs({ "chapter-content", "reading-content", "chapter-images" }) do
        local idx = html:find(marker, 1, true)
        if idx and (not start_idx or idx < start_idx) then
            start_idx = idx
        end
    end

    local scoped = html
    if start_idx then
        local tail = html:sub(start_idx)
        local end_idx
        for _, marker in ipairs({ "chapter-nav", "<footer", 'id="comments"' }) do
            local idx = tail:find(marker, 1, true)
            if idx and (not end_idx or idx < end_idx) then
                end_idx = idx
            end
        end
        scoped = end_idx and tail:sub(1, end_idx) or tail
    end

    local clean_base = base_url:gsub("/+$", "")
    local seen = {}
    local pages = {}

    for tag in scoped:gmatch("<[iI][mM][gG][^>]+>") do
        local raw_src = pickImageSrc(tag)
        if raw_src then
            local url
            if raw_src:sub(1, 2) == "//" then
                url = "https:" .. raw_src
            elseif raw_src:sub(1, 1) == "/" then
                url = clean_base .. raw_src
            elseif raw_src:lower():match("^https?://") then
                url = raw_src
            end

            if url then
                local low = url:lower()
                local ignored = false
                for _, tok in ipairs(IGNORED_IMG_TOKENS) do
                    if low:find(tok, 1, true) then
                        ignored = true
                        break
                    end
                end
                local path_only = low:match("^([^?#]+)") or low
                if not ignored and (path_only:match("%.webp$") or path_only:match("%.jpe?g$") or path_only:match("%.png$")) then
                    if not seen[url] then
                        seen[url] = true
                        pages[#pages + 1] = url
                    end
                end
            end
        end
    end

    return pages
end

--- Direct (non-Trapper) call for use inside download subprocesses.
function M.getPagesDirect(site_key, rel_path)
    local site = SITE_BY_KEY[site_key]
    if not site then return nil, "Site WP desconhecido" end
    local url = site.base_url .. "/" .. rel_path .. "/"
    local ok, code, html = Net.httpGet(url, { ["Referer"] = site.base_url .. "/" }, 12, 30)
    if not ok then return nil, tostring(html or code) end
    if code ~= 200 then return nil, "HTTP " .. tostring(code) end
    local pages = extractPagesFromHtml(html, site.base_url)
    if #pages == 0 then
        return nil, "Nenhuma página encontrada (possível bloqueio Cloudflare/HTML)"
    end
    return pages, nil
end

return M
