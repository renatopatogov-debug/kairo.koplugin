--- Chapter downloader & CBZ packer with batched Trapper progress, retry, and cancellation.
local Trapper = require("ui/trapper")
local util = require("util")
local lfs = require("libs/libkoreader-lfs")
local Net = require("kairo/net")
local Cbz = require("kairo/cbz")
local SourceMgr = require("kairo/manager")
local Storage = require("kairo/storage")
local WpManga = require("kairo/wp_manga")

local M = {}

local BATCH_SIZE = 4
local tmp_seq = 0

local function cleanupDir(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for entry in lfs.dir(dir) do
        if entry ~= "." and entry ~= ".." then
            os.remove(dir .. "/" .. entry)
        end
    end
    lfs.rmdir(dir)
end

local function cleanupStaleTmpDirs(manga_dir)
    if lfs.attributes(manga_dir, "mode") ~= "directory" then return end
    for entry in lfs.dir(manga_dir) do
        if entry:sub(1, 5) == ".tmp_" then
            local full = manga_dir .. "/" .. entry
            if lfs.attributes(full, "mode") == "directory" then
                cleanupDir(full)
            end
        end
    end
end

local function guessExt(url)
    local clean = url:match("^([^?#]+)") or url
    local ext = clean:match("%.([a-zA-Z0-9]+)$")
    if ext then
        ext = ext:lower()
        if ext == "jpg" or ext == "jpeg" or ext == "png" or ext == "webp" then
            return ext
        end
    end
    return "jpg"
end

local function refererForChapter(chapter)
    if chapter.wp_site_key then
        local site = WpManga.siteByKey(chapter.wp_site_key)
        if site then return site.base_url .. "/" end
    elseif chapter.source == "kakamanga" then
        return "https://www.kakamanga.com/"
    end
    return nil
end

--- Download a single chapter to CBZ. Must be called inside Trapper:wrap().
--- Returns: cbz_path, err
function M.downloadChapter(manga, chapter)
    local cbz_path = Storage.getChapterCbzPath(manga, chapter)
    if lfs.attributes(cbz_path, "mode") == "file" then
        return cbz_path, nil
    end

    local manga_dir = Storage.getMangaDir(manga)
    cleanupStaleTmpDirs(manga_dir)

    local use_data_saver = Storage.getPref("data_saver", true)
    local label = chapter.number and ("Cap. " .. tostring(chapter.number)) or "Capítulo"

    local go_on = Trapper:info(label .. ": buscando páginas...")
    if not go_on then
        Trapper:clear()
        return nil, "CANCELLED"
    end

    local completed, pages, page_err = Trapper:dismissableRunInSubprocess(function()
        return SourceMgr.getPagesDirect(chapter, use_data_saver)
    end, false)

    if not completed then
        Trapper:clear()
        return nil, "CANCELLED"
    end
    if not pages or #pages == 0 then
        Trapper:clear()
        return nil, tostring(page_err or "Nenhuma página encontrada")
    end

    tmp_seq = tmp_seq + 1
    local tmp_dir = manga_dir .. "/.tmp_" .. tostring(os.time()) .. "_" .. tostring(tmp_seq)
    util.makePath(tmp_dir)

    local ref = refererForChapter(chapter)
    local img_headers = ref and { ["Referer"] = ref } or nil
    local entries = {}
    local total = #pages

    for start_idx = 1, total, BATCH_SIZE do
        local end_idx = math.min(start_idx + BATCH_SIZE - 1, total)
        local keep_going = Trapper:info(
            string.format("%s: baixando páginas %d-%d de %d...", label, start_idx, end_idx, total),
            false,
            true
        )
        if not keep_going then
            cleanupDir(tmp_dir)
            Trapper:clear()
            return nil, "CANCELLED"
        end

        local batch = {}
        for idx = start_idx, end_idx do
            local img_url = pages[idx]
            local ext = guessExt(img_url)
            local fname = string.format("%03d.%s", idx, ext)
            batch[#batch + 1] = {
                url = img_url,
                name = fname,
                path = tmp_dir .. "/" .. fname,
            }
        end

        local dl_ok, batch_entries = Trapper:dismissableRunInSubprocess(function()
            local ok_list = {}
            for _, item in ipairs(batch) do
                local ok = Net.downloadFile(item.url, item.path, img_headers, 15, 45)
                if not ok then
                    -- 1 automatic retry for transient page errors
                    ok = Net.downloadFile(item.url, item.path, img_headers, 15, 45)
                end
                if ok and lfs.attributes(item.path, "mode") == "file" then
                    local sz = lfs.attributes(item.path, "size") or 0
                    if sz > 0 then
                        ok_list[#ok_list + 1] = { name = item.name, path = item.path }
                    end
                end
            end
            return ok_list
        end, false)

        if not dl_ok then
            cleanupDir(tmp_dir)
            Trapper:clear()
            return nil, "CANCELLED"
        end

        if type(batch_entries) == "table" then
            for _, entry in ipairs(batch_entries) do
                entries[#entries + 1] = entry
            end
        end
    end

    if #entries == 0 then
        cleanupDir(tmp_dir)
        Trapper:clear()
        return nil, "Falha ao baixar todas as páginas"
    end

    -- Nunca empacotar um capítulo pela metade: um CBZ com páginas faltando
    -- seria tratado como "já baixado" para sempre pelo Storage, e o leitor
    -- não mostraria nenhum aviso de página ausente.
    if #entries < total then
        cleanupDir(tmp_dir)
        Trapper:clear()
        return nil, string.format(
            "Download incompleto: %d de %d páginas baixadas. Tente novamente.",
            #entries, total
        )
    end

    Trapper:info(string.format("%s: empacotando CBZ (%d páginas)...", label, #entries), false, true)
    local packed, pack_err = Cbz.createFromFiles(entries, cbz_path)
    cleanupDir(tmp_dir)
    Trapper:clear()

    if not packed then
        return nil, tostring(pack_err or "Erro ao criar CBZ")
    end

    return cbz_path, nil
end

return M
