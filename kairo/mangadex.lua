--- MangaDex API v5 provider for Kairo Manga.
local Net = require("kairo/net")
local Text = require("kairo/text")
local json = require("rapidjson")

local M = {}

local MD_API = "https://api.mangadex.org"
local MD_UPLOADS = "https://uploads.mangadex.org"

local function firstString(tbl)
    if type(tbl) ~= "table" then return nil end
    for _, v in pairs(tbl) do
        if type(v) == "string" and v ~= "" then return v end
    end
    return nil
end

local function pickAlt(alt_list, lang)
    if type(alt_list) ~= "table" then return nil end
    for _, item in ipairs(alt_list) do
        if type(item) == "table" and type(item[lang]) == "string" and item[lang] ~= "" then
            return item[lang]
        end
    end
    return nil
end

local function pickTitle(attrs)
    local title_map = type(attrs.title) == "table" and attrs.title or {}
    local alt_list = type(attrs.altTitles) == "table" and attrs.altTitles or {}
    return pickAlt(alt_list, "pt-br")
        or title_map["en"]
        or pickAlt(alt_list, "en")
        or firstString(title_map)
        or "Sem título"
end

local function toMangaItem(raw)
    if type(raw) ~= "table" or not raw.id or type(raw.attributes) ~= "table" then
        return nil
    end
    local attrs = raw.attributes
    local title_map = type(attrs.title) == "table" and attrs.title or {}
    local alt_list = type(attrs.altTitles) == "table" and attrs.altTitles or {}
    local desc_map = type(attrs.description) == "table" and attrs.description or {}

    local cover_file
    if type(raw.relationships) == "table" then
        for _, rel in ipairs(raw.relationships) do
            if rel.type == "cover_art" and type(rel.attributes) == "table" then
                cover_file = rel.attributes.fileName
                break
            end
        end
    end

    return {
        id = raw.id,
        source = "mangadex",
        title = pickTitle(attrs),
        alt_pt_br = pickAlt(alt_list, "pt-br"),
        alt_en = title_map["en"] or pickAlt(alt_list, "en") or title_map["ja-ro"],
        description = desc_map["pt-br"] or desc_map["en"] or "",
        status = attrs.status,
        year = tonumber(attrs.year),
        cover_url = cover_file and (MD_UPLOADS .. "/covers/" .. raw.id .. "/" .. cover_file .. ".256.jpg") or nil,
    }
end

local function mdGet(path, params, msg_or_widget, timeout)
    local qs = Net.buildQueryString(params)
    local url = MD_API .. path .. (qs ~= "" and ("?" .. qs) or "")
    return Net.fetchJSON(url, nil, msg_or_widget, timeout or 10, 30)
end

local function buildListParams(limit, offset, sort, query)
    local params = {
        { "includes[]", "cover_art" },
        { "contentRating[]", "safe" },
        { "contentRating[]", "suggestive" },
        { "hasAvailableChapters", "true" },
        { "limit", tostring(math.min(math.max(limit or 20, 1), 32)) },
        { "offset", tostring(math.max(offset or 0, 0)) },
    }
    if query and query ~= "" then
        params[#params + 1] = { "title", Text.trim(query) }
    end
    local order_key = "order[followedCount]"
    if sort == "latest" then
        order_key = "order[latestUploadedChapter]"
    elseif sort == "rating" then
        order_key = "order[rating]"
    elseif sort == "relevance" then
        order_key = "order[relevance]"
    end
    params[#params + 1] = { order_key, "desc" }
    return params
end

function M.popular(offset, limit, sort, msg_or_widget)
    local data, err = mdGet("/manga", buildListParams(limit or 20, offset or 0, sort or "followed", nil), msg_or_widget)
    if not data then return nil, err end
    local out = {}
    if type(data.data) == "table" then
        for _, raw in ipairs(data.data) do
            local item = toMangaItem(raw)
            if item then out[#out + 1] = item end
        end
    end
    return out, nil
end

function M.search(query, offset, limit, msg_or_widget)
    local q = Text.trim(query)
    if q == "" then return {}, nil end
    local data, err = mdGet("/manga", buildListParams(limit or 20, offset or 0, "relevance", q), msg_or_widget)
    if not data then return nil, err end
    local out = {}
    if type(data.data) == "table" then
        for _, raw in ipairs(data.data) do
            local item = toMangaItem(raw)
            if item then out[#out + 1] = item end
        end
    end
    return out, nil
end

function M.getChapters(manga_id, lang, msg_or_widget)
    lang = lang or "pt-br"
    local function feedParams(offset)
        return {
            { "limit", "500" },
            { "offset", tostring(offset) },
            { "order[chapter]", "desc" },
            { "translatedLanguage[]", lang },
            { "contentRating[]", "safe" },
            { "contentRating[]", "suggestive" },
            { "includeExternalUrl", "0" },
            { "includes[]", "scanlation_group" },
        }
    end

    local first, err = mdGet("/manga/" .. manga_id .. "/feed", feedParams(0), msg_or_widget, 12)
    if not first then return nil, err end

    local all_raw = {}
    if type(first.data) == "table" then
        for _, item in ipairs(first.data) do all_raw[#all_raw + 1] = item end
    end

    local total = math.min(tonumber(first.total) or #all_raw, 2000)
    local offset = 500
    while offset < total do
        local page_data, page_err = mdGet("/manga/" .. manga_id .. "/feed", feedParams(offset), msg_or_widget, 12)
        if page_err == "CANCELLED" then
            return nil, "CANCELLED"
        end
        if page_data and type(page_data.data) == "table" then
            for _, item in ipairs(page_data.data) do all_raw[#all_raw + 1] = item end
        else
            break
        end
        offset = offset + 500
    end

    local seen = {}
    local chapters = {}
    for _, raw in ipairs(all_raw) do
        local cid = raw.id
        if cid and not seen[cid] and type(raw.attributes) == "table" then
            seen[cid] = true
            local attrs = raw.attributes
            local group_name
            if type(raw.relationships) == "table" then
                for _, rel in ipairs(raw.relationships) do
                    if rel.type == "scanlation_group" and type(rel.attributes) == "table" then
                        group_name = rel.attributes.name
                        break
                    end
                end
            end
            chapters[#chapters + 1] = {
                id = cid,
                source = "mangadex",
                number = type(attrs.chapter) == "string" and attrs.chapter or nil,
                title = type(attrs.title) == "string" and attrs.title or nil,
                lang = type(attrs.translatedLanguage) == "string" and attrs.translatedLanguage or lang,
                pages_count = tonumber(attrs.pages) or 0,
                group = group_name,
                publish_at = type(attrs.publishAt) == "string" and attrs.publishAt or "",
            }
        end
    end

    return chapters, nil
end

--- Direct (non-Trapper) call for use inside download subprocesses.
function M.getPagesDirect(chapter_id, use_data_saver)
    local url = MD_API .. "/at-home/server/" .. chapter_id
    local ok, code, body = Net.httpGet(url, { ["Accept"] = "application/json" }, 12, 30)
    if not ok then return nil, tostring(body or code) end
    if code ~= 200 then return nil, "HTTP " .. tostring(code) end

    local ok_j, res = pcall(json.decode, body)
    if not ok_j or type(res) ~= "table" or type(res.chapter) ~= "table" then
        return nil, "Resposta inválida do MangaDex@Home"
    end

    local base_url = type(res.baseUrl) == "string" and res.baseUrl:gsub("/+$", "") or MD_UPLOADS
    local ch = res.chapter
    local hash = ch.hash
    if type(hash) ~= "string" or hash == "" then
        return nil, "Hash de páginas ausente"
    end

    local data_list = type(ch.data) == "table" and ch.data or {}
    local saver_list = type(ch.dataSaver) == "table" and ch.dataSaver or {}

    local files, quality
    if use_data_saver and #saver_list > 0 then
        files = saver_list
        quality = "data-saver"
    elseif #data_list > 0 then
        files = data_list
        quality = "data"
    else
        files = saver_list
        quality = "data-saver"
    end

    local pages = {}
    for _, fname in ipairs(files) do
        pages[#pages + 1] = base_url .. "/" .. quality .. "/" .. hash .. "/" .. fname
    end
    return pages, nil
end

return M
