--- Unified source orchestrator: MangaDex + MangaLivre + MangaLer + KakaManga.
local MangaDex = require("kairo/mangadex")
local WpManga = require("kairo/wp_manga")
local KakaManga = require("kairo/kakamanga")
local Text = require("kairo/text")

local M = {}

function M.popular(offset, limit, sort, msg_or_widget)
    return MangaDex.popular(offset, limit, sort, msg_or_widget)
end

function M.search(query, offset, limit, include_wp, msg_or_widget)
    local md_results, err = MangaDex.search(query, offset, limit, msg_or_widget)
    if err == "CANCELLED" then return nil, "CANCELLED" end
    md_results = md_results or {}

    if not include_wp or (offset or 0) > 0 or #md_results >= (limit or 20) then
        if #md_results == 0 and err then return nil, err end
        return md_results, nil
    end

    local seen_titles = {}
    for _, md in ipairs(md_results) do
        for _, t in ipairs({ md.title, md.alt_pt_br, md.alt_en }) do
            local s = Text.slugify(t)
            if s ~= "" then seen_titles[s] = true end
        end
    end

    local merged = {}
    for _, item in ipairs(md_results) do merged[#merged + 1] = item end

    for _, site in ipairs(WpManga.SITES) do
        local wp_hits, wp_err = WpManga.searchSite(site, query, msg_or_widget)
        if wp_err == "CANCELLED" then return nil, "CANCELLED" end
        for _, item in ipairs(wp_hits) do
            local sk = Text.slugify(item.title)
            if sk ~= "" and not seen_titles[sk] then
                seen_titles[sk] = true
                merged[#merged + 1] = item
                if #merged >= (limit or 20) then
                    return merged, nil
                end
            end
        end
    end

    return merged, nil
end

--- Resolve a MangaDex UUID for a non-MangaDex manga item by searching its title.
local function resolveMangaDexId(manga, msg_or_widget)
    if manga.source == "mangadex" and not manga.wp_site_key then
        return manga.id, nil
    end

    local queries = {}
    local seen_q = {}
    for _, t in ipairs({ manga.alt_en, manga.title, manga.alt_pt_br }) do
        if type(t) == "string" and t ~= "" and not seen_q[t] then
            seen_q[t] = true
            queries[#queries + 1] = t
        end
    end

    for _, q in ipairs(queries) do
        local hits, err = MangaDex.search(q, 0, 5, msg_or_widget)
        if err == "CANCELLED" then return nil, "CANCELLED" end
        if hits and #hits > 0 then
            for _, md in ipairs(hits) do
                for _, cand in ipairs({ md.title, md.alt_pt_br, md.alt_en }) do
                    if Text.titlesMatch(cand, q) or Text.titlesMatch(cand, manga.title) then
                        return md.id, nil
                    end
                end
            end
            return hits[1].id, nil
        end
    end

    return nil, "Mangá não encontrado no MangaDex"
end

--- Load chapters using Kairo's cascade (or a forced source).
--- Returns: chapters, loaded_source, loaded_lang, err
function M.loadChapters(manga, preferred_lang, force_source, msg_or_widget)
    preferred_lang = preferred_lang or "pt-br"

    -- Forced source override
    if force_source then
        local wp_site = WpManga.siteBySource(force_source)
        if wp_site then
            if manga.wp_site_key == wp_site.key and manga.wp_slug then
                local chs, err = WpManga.getChaptersBySlug(wp_site, manga.wp_slug, msg_or_widget)
                return chs or {}, wp_site.source_id, "pt-br", err
            end
            local chs, _, wp_err = WpManga.findChaptersForManga(manga, wp_site, msg_or_widget)
            return chs, wp_site.source_id, "pt-br", wp_err
        elseif force_source == "kakamanga" then
            local chs, k_err = KakaManga.findChaptersForManga(manga, msg_or_widget)
            return chs, "kakamanga", "en", k_err
        elseif force_source == "mangadex_en" or force_source == "mangadex_pt" then
            local target_lang = (force_source == "mangadex_en") and "en" or "pt-br"
            local md_id, res_err = resolveMangaDexId(manga, msg_or_widget)
            if not md_id then
                return {}, "mangadex", target_lang, res_err
            end
            local chs, err = MangaDex.getChapters(md_id, target_lang, msg_or_widget)
            return chs or {}, "mangadex", target_lang, err
        end
    end

    -- Direct WordPress manga item
    if manga.wp_site_key and manga.wp_slug then
        local site = WpManga.siteByKey(manga.wp_site_key)
        if site then
            local chs, err = WpManga.getChaptersBySlug(site, manga.wp_slug, msg_or_widget)
            return chs or {}, site.source_id, "pt-br", err
        end
    end

    -- Non-MangaDex direct/fallback sources (e.g. opened from history/favorites without wp_slug)
    if manga.source == "kakamanga" then
        local kaka_chs, k_err = KakaManga.findChaptersForManga(manga, msg_or_widget)
        if k_err == "CANCELLED" then return {}, "kakamanga", "en", k_err end
        if #kaka_chs > 0 then
            return kaka_chs, "kakamanga", "en", nil
        end
    elseif manga.source and manga.source ~= "mangadex" then
        local wp_site = WpManga.siteBySource(manga.source)
        if wp_site then
            local wp_chs, found_site, wp_err = WpManga.findChaptersForManga(manga, wp_site, msg_or_widget)
            if wp_err == "CANCELLED" then return {}, wp_site.source_id, "pt-br", wp_err end
            if #wp_chs > 0 and found_site then
                return wp_chs, found_site.source_id, "pt-br", nil
            end
        end
    end

    -- Cascade: MangaDex (preferred) -> WP PT-BR (MangaLivre/MangaLer) -> MangaDex EN -> KakaManga EN
    if not manga.source or manga.source == "mangadex" then
        local chs, err = MangaDex.getChapters(manga.id, preferred_lang, msg_or_widget)
        if err == "CANCELLED" then return {}, "mangadex", preferred_lang, err end
        if chs and #chs > 0 then
            return chs, "mangadex", preferred_lang, nil
        end

        if preferred_lang == "pt-br" then
            local wp_chs, wp_site, wp_err = WpManga.findChaptersForManga(manga, nil, msg_or_widget)
            if wp_err == "CANCELLED" then return {}, "mangadex", preferred_lang, wp_err end
            if #wp_chs > 0 and wp_site then
                return wp_chs, wp_site.source_id, "pt-br", nil
            end
        end

        for _, fallback_lang in ipairs({ "en", "es-la", "es" }) do
            if fallback_lang ~= preferred_lang then
                local f_chs, f_err = MangaDex.getChapters(manga.id, fallback_lang, msg_or_widget)
                if f_err == "CANCELLED" then return {}, "mangadex", fallback_lang, f_err end
                if f_chs and #f_chs > 0 then
                    return f_chs, "mangadex", fallback_lang, nil
                end
            end
        end

        local kaka_chs, k_err = KakaManga.findChaptersForManga(manga, msg_or_widget)
        if k_err == "CANCELLED" then return {}, "kakamanga", "en", k_err end
        if #kaka_chs > 0 then
            return kaka_chs, "kakamanga", "en", nil
        end
    end

    return {}, manga.source or "mangadex", preferred_lang, nil
end

--- Direct (non-Trapper) page resolution for subprocess downloads.
function M.getPagesDirect(chapter, use_data_saver)
    if chapter.wp_site_key and chapter.wp_rel_path then
        return WpManga.getPagesDirect(chapter.wp_site_key, chapter.wp_rel_path)
    elseif chapter.kaka_slug and chapter.kaka_chapter_slug then
        return KakaManga.getPagesDirect(chapter.kaka_slug, chapter.kaka_chapter_slug)
    else
        return MangaDex.getPagesDirect(chapter.id, use_data_saver)
    end
end

return M
