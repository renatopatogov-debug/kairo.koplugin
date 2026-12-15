--- Persistent favorites, reading history, settings, and download paths.
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local util = require("util")
local lfs = require("libs/libkoreader-lfs")
local Text = require("kairo/text")

local M = {}

local settings_instance
local function getSettings()
    if not settings_instance then
        settings_instance = LuaSettings:open(DataStorage:getSettingsDir() .. "/kairo_manga.lua")
    end
    return settings_instance
end

function M.getDownloadsRoot()
    local root = DataStorage:getDataDir() .. "/kairo_downloads"
    util.makePath(root)
    return root
end

function M.getMangaDir(manga)
    local folder = Text.sanitizeFilename(manga.title or manga.id)
    local dir = M.getDownloadsRoot() .. "/" .. folder
    util.makePath(dir)
    return dir
end

function M.getChapterCbzPath(manga, chapter)
    local dir = M.getMangaDir(manga)
    local num = chapter.number and tostring(chapter.number) or "0"
    local safe_num = num:gsub("[^%w%.%-]", "_")
    local src = Text.sanitizeFilename(chapter.source or "md")
    local id_tail = tostring(chapter.id or "0"):gsub("[^%w]", "")
    if #id_tail > 8 then
        id_tail = id_tail:sub(-8)
    elseif id_tail == "" then
        id_tail = "0"
    end
    return dir .. "/Cap_" .. safe_num .. "_" .. src .. "_" .. id_tail .. ".cbz"
end

function M.isChapterDownloaded(manga, chapter)
    local path = M.getChapterCbzPath(manga, chapter)
    return lfs.attributes(path, "mode") == "file"
end

function M.getPref(key, default)
    local s = getSettings()
    local val = s:readSetting(key)
    if val == nil then return default end
    return val
end

function M.setPref(key, val)
    local s = getSettings()
    s:saveSetting(key, val)
    s:flush()
end

function M.getFavorites()
    return getSettings():readSetting("favorites") or {}
end

function M.isFavorite(manga_id)
    local favs = M.getFavorites()
    for _, item in ipairs(favs) do
        if item.id == manga_id then return true end
    end
    return false
end

function M.toggleFavorite(manga)
    local s = getSettings()
    local favs = s:readSetting("favorites") or {}
    for i, item in ipairs(favs) do
        if item.id == manga.id then
            table.remove(favs, i)
            s:saveSetting("favorites", favs)
            s:flush()
            return false
        end
    end
    table.insert(favs, 1, {
        id = manga.id,
        source = manga.source,
        title = manga.title,
        alt_pt_br = manga.alt_pt_br,
        alt_en = manga.alt_en,
        wp_site_key = manga.wp_site_key,
        wp_slug = manga.wp_slug,
        cover_url = manga.cover_url,
    })
    s:saveSetting("favorites", favs)
    s:flush()
    return true
end

function M.markChapterRead(manga, chapter)
    local s = getSettings()
    local hist = s:readSetting("history") or {}
    hist[manga.id] = {
        manga_id = manga.id,
        title = manga.title,
        alt_pt_br = manga.alt_pt_br,
        alt_en = manga.alt_en,
        wp_site_key = manga.wp_site_key,
        wp_slug = manga.wp_slug,
        chapter_id = chapter.id,
        chapter_number = chapter.number,
        source = manga.source or chapter.source,
        updated_at = os.time(),
    }
    s:saveSetting("history", hist)
    s:flush()
end

function M.getLastRead(manga_id)
    local hist = getSettings():readSetting("history") or {}
    return hist[manga_id]
end

function M.getHistoryList()
    local hist = getSettings():readSetting("history") or {}
    local list = {}
    for _, entry in pairs(hist) do
        list[#list + 1] = entry
    end
    table.sort(list, function(a, b)
        return (a.updated_at or 0) > (b.updated_at or 0)
    end)
    return list
end

return M
