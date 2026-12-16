--- KOReader e-ink Visual UI for Kairo Manga.
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local Menu = require("ui/widget/menu")
local ReaderUI = require("apps/reader/readerui")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Screen = Device.screen

local Net = require("kairo/net")
local SourceMgr = require("kairo/manager")
local Storage = require("kairo/storage")
local Downloader = require("kairo/downloader")

local M = {}

local active_widgets = {}
local home_widget
local COVER_CACHE_DIR = DataStorage:getDataDir() .. "/cache/kairo_covers"

--------------------------------------------------------------------------------
-- Utilitários gerais e gerenciamento de telas
--------------------------------------------------------------------------------

local function ensureDir(path)
    if lfs.attributes(path, "mode") ~= "directory" then
        util.makePath(path)
    end
end

local function refreshHome()
    if home_widget and active_widgets[home_widget] then
        home_widget:build()
        UIManager:setDirty(home_widget, "ui")
    end
end

local function showMsg(text, timeout)
    UIManager:show(InfoMessage:new{
        text = text,
        timeout = timeout or 3,
    })
end

local function openCbzInReader(cbz_path)
    UIManager:nextTick(function()
        ReaderUI:showReader(cbz_path)
    end)
end

local function trackWidget(w)
    if w then
        active_widgets[w] = true
    end
    return w
end

local function closeWidget(w)
    if w then
        active_widgets[w] = nil
        if w == home_widget then
            home_widget = nil
        end
        UIManager:close(w)
    end
end

local function closeAllWidgets()
    local list = {}
    for w, _ in pairs(active_widgets) do
        list[#list + 1] = w
    end
    active_widgets = {}
    home_widget = nil
    for _, w in ipairs(list) do
        UIManager:close(w)
    end
end

local function getSourceTag(source)
    if source == "mangadex" or source == "mangadex_pt" or source == "mangadex_en" then
        return "MD"
    elseif source == "mangalivre" then
        return "MLivre"
    elseif source == "mangaler" then
        return "MLer"
    elseif source == "kakamanga" then
        return "Kaka"
    end
    return tostring(source or "WEB")
end

local function getInitials(title)
    local t = tostring(title or "?"):gsub("^%s+", "")
    local a, b = t:match("(%S)%S*%s+(%S)")
    if a and b then
        return (a .. b):upper()
    end
    return t:sub(1, 2):upper()
end

--------------------------------------------------------------------------------
-- Cache e download de capas (e-ink friendly)
--------------------------------------------------------------------------------

local function hashKey(str)
    local h = 5381
    for i = 1, #str do
        h = ((h * 33) + str:byte(i)) % 2147483647
    end
    return string.format("%08x", h)
end

local function getCoverUrl(manga)
    if not manga then return nil end
    local direct = manga.cover_url or manga.cover or manga.thumbnail or manga.thumb or manga.image_url or manga.image
    if direct and direct ~= "" then
        return direct
    end
    if manga.source == "mangadex" and manga.id and manga.cover_filename and manga.cover_filename ~= "" then
        return string.format("https://uploads.mangadex.org/covers/%s/%s.256.jpg", tostring(manga.id), tostring(manga.cover_filename))
    end
    return nil
end

local function getCoverCachePath(url)
    ensureDir(COVER_CACHE_DIR)
    return COVER_CACHE_DIR .. "/cov_" .. hashKey(url) .. ".img"
end

local function isValidImageFile(path)
    local f = io.open(path, "rb")
    if not f then return false end
    local head = f:read(12)
    f:close()
    if not head or #head < 4 then return false end
    -- JPEG, PNG, GIF, WEBP
    if head:sub(1, 2) == "\255\216" then return true end
    if head:sub(1, 4) == "\137PNG" then return true end
    if head:sub(1, 4) == "GIF8" then return true end
    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then return true end
    return false
end

local function getCachedCoverPath(manga)
    local url = getCoverUrl(manga)
    if not url then return nil, nil end
    local path = getCoverCachePath(url)
    if lfs.attributes(path, "mode") == "file" and isValidImageFile(path) then
        return path, url
    end
    return nil, url
end

local function downloadCoverSync(url, dest_path)
    if not url or url == "" then return false end
    local ok = Net.downloadFile(url, dest_path, { ["Accept"] = "image/*" }, 4, 8)
    if ok and isValidImageFile(dest_path) then
        return true
    end
    os.remove(dest_path)
    return false
end

local function buildCoverWidget(manga, w, h)
    local cached_path = getCachedCoverPath(manga)
    if cached_path then
        return FrameContainer:new{
            width = w,
            height = h,
            padding = 0,
            margin = 0,
            bordersize = Size.border.thin,
            color = Blitbuffer.COLOR_BLACK,
            background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = w - 2, h = h - 2 },
                ImageWidget:new{
                    file = cached_path,
                    width = w - 2,
                    height = h - 2,
                    scale_factor = 0,
                    original_in_nightmode = false,
                },
            },
        }
    end

    -- Fallback tipográfico elegante para e-ink quando não há capa
    local src_tag = getSourceTag(manga and manga.source)
    return FrameContainer:new{
        width = w,
        height = h,
        padding = Size.padding.small,
        margin = 0,
        bordersize = Size.border.thin,
        color = Blitbuffer.COLOR_DARK_GRAY,
        background = Blitbuffer.COLOR_GRAY_E,
        CenterContainer:new{
            dimen = Geom:new{ w = w - Size.padding.small * 2 - 2, h = h - Size.padding.small * 2 - 2 },
            VerticalGroup:new{
                align = "center",
                TextWidget:new{
                    text = getInitials(manga and manga.title),
                    face = Font:getFace("tfont", 24),
                    fgcolor = Blitbuffer.COLOR_BLACK,
                },
                VerticalSpan:new{ width = Size.span.vertical_default },
                FrameContainer:new{
                    padding = Size.padding.tiny,
                    padding_left = Size.padding.small,
                    padding_right = Size.padding.small,
                    bordersize = Size.border.thin,
                    color = Blitbuffer.COLOR_BLACK,
                    background = Blitbuffer.COLOR_WHITE,
                    TextWidget:new{
                        text = src_tag,
                        face = Font:getFace("xx_smallinfofont"),
                        fgcolor = Blitbuffer.COLOR_BLACK,
                    },
                },
            },
        },
    }
end

--------------------------------------------------------------------------------
-- Componente clicável reutilizável (TapCard)
--------------------------------------------------------------------------------

local TapCard = InputContainer:extend{
    on_tap = nil,
    on_hold = nil,
}

function TapCard:init()
    self.dimen = self[1]:getSize()
    self.ges_events = {
        TapCardAction = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        },
        HoldCardAction = {
            GestureRange:new{
                ges = "hold",
                range = function() return self.dimen end,
            },
        },
    }
end

function TapCard:onTapCardAction()
    if self.on_tap then
        self.on_tap()
        return true
    end
    return false
end

function TapCard:onHoldCardAction()
    if self.on_hold then
        self.on_hold()
        return true
    end
    return false
end

--------------------------------------------------------------------------------
-- Helper de Menu padrão (para configurações e listas simples)
--------------------------------------------------------------------------------

local function makeMenu(title, items, on_return, extra_opts)
    local menu
    local opts = {
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        single_line = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onReturn = on_return,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
            return true
        end,
        close_callback = function()
            active_widgets[menu] = nil
            if menu == home_widget then
                home_widget = nil
            end
        end,
    }
    if extra_opts then
        for k, v in pairs(extra_opts) do
            opts[k] = v
        end
    end
    menu = Menu:new(opts)
    return trackWidget(menu)
end

--------------------------------------------------------------------------------
-- Tela de Detalhes do Mangá + Lista de Capítulos
--------------------------------------------------------------------------------

local MangaDetailWidget = InputContainer:extend{
    manga = nil,
    chapters = nil,
    loaded_source = nil,
    loaded_lang = nil,
    parent_menu = nil,
    reversed = false,
}

function MangaDetailWidget:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.covers_fullscreen = true
    self:build()
end

function MangaDetailWidget:refreshSelf()
    self:build()
    UIManager:setDirty(self, "ui")
end

function MangaDetailWidget:build()
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad = Size.padding.large
    local manga = self.manga
    local chapters = self.chapters or {}
    local last_read = Storage.getLastRead(manga.id)
    local is_fav = Storage.isFavorite(manga.id)

    local title_bar = TitleBar:new{
        width = screen_w,
        title = tostring(manga.title),
        with_bottom_line = true,
        align = "left",
        close_callback = function()
            closeWidget(self)
        end,
    }

    -- Cabeçalho visual: Capa + Metadados
    local cover_w = math.floor(screen_w * 0.22)
    local cover_h = math.floor(cover_w * 1.45)
    local info_w = screen_w - (pad * 2) - cover_w - Size.padding.large

    local status_line = last_read and last_read.chapter_number
        and ("Último lido: Cap. " .. tostring(last_read.chapter_number))
        or "Ainda não iniciado"

    local header_info = VerticalGroup:new{
        align = "left",
        TextBoxWidget:new{
            text = tostring(manga.title),
            face = Font:getFace("smalltfont"),
            width = info_w,
            height = math.floor(cover_h * 0.45),
        },
        VerticalSpan:new{ width = Size.span.vertical_default },
        TextWidget:new{
            text = string.format("Fonte: %s • %s", getSourceTag(self.loaded_source), tostring(self.loaded_lang or "auto")),
            face = Font:getFace("xx_smallinfofont"),
            max_width = info_w,
        },
        VerticalSpan:new{ width = Size.padding.tiny },
        TextWidget:new{
            text = string.format("%d capítulos disponíveis", #chapters),
            face = Font:getFace("xx_smallinfofont"),
            max_width = info_w,
        },
        VerticalSpan:new{ width = Size.padding.tiny },
        TextWidget:new{
            text = status_line,
            face = Font:getFace("xx_smallinfofont"),
            fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            max_width = info_w,
        },
    }

    local hero_row = FrameContainer:new{
        width = screen_w,
        padding = pad,
        padding_top = Size.padding.default,
        padding_bottom = Size.padding.default,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            align = "top",
            buildCoverWidget(manga, cover_w, cover_h),
            HorizontalSpan:new{ width = Size.padding.large },
            header_info,
        },
    }

    -- Barra de ações separada dos capítulos
    local action_bar = ButtonTable:new{
        width = screen_w - (pad * 2),
        buttons = {
            {
                {
                    text = is_fav and "★ Favorito" or "☆ Favoritar",
                    callback = function()
                        local now_fav = Storage.toggleFavorite(manga)
                        showMsg(now_fav and "Adicionado aos Favoritos!" or "Removido dos Favoritos.", 2)
                        self:refreshSelf()
                        refreshHome()
                    end,
                },
                {
                    text = "Fonte",
                    callback = function()
                        self:openSourcePicker()
                    end,
                },
                {
                    text = "+5 Caps",
                    enabled = #chapters > 0,
                    callback = function()
                        self:downloadNextFive(last_read)
                    end,
                },
                {
                    text = self.reversed and "↑ Ordem" or "↓ Ordem",
                    enabled = #chapters > 1,
                    callback = function()
                        self.reversed = not self.reversed
                        self:refreshSelf()
                    end,
                },
            },
        },
    }

    local action_wrap = CenterContainer:new{
        dimen = Geom:new{ w = screen_w, h = action_bar:getSize().h + Size.padding.default },
        action_bar,
    }

    local divider = LineWidget:new{
        dimen = Geom:new{ w = screen_w, h = Size.line.medium },
        background = Blitbuffer.COLOR_BLACK,
    }

    -- Monta a lista de capítulos limpa
    local ordered = {}
    if self.reversed then
        for i = #chapters, 1, -1 do
            ordered[#ordered + 1] = chapters[i]
        end
    else
        ordered = chapters
    end

    local ch_items = {}
    if #ordered == 0 then
        ch_items[1] = {
            text = "Nenhum capítulo encontrado nesta fonte.",
            mandatory = "Troque a fonte",
            callback = function() self:openSourcePicker() end,
        }
    else
        for _, ch in ipairs(ordered) do
            local downloaded = Storage.isChapterDownloaded(manga, ch)
            local is_last = last_read and last_read.chapter_id == ch.id

            local num_str = ch.number and ("Cap. " .. tostring(ch.number)) or "Capítulo"
            local title_str = (ch.title and ch.title ~= "") and (" — " .. ch.title) or ""
            local prefix = is_last and "● " or ""

            local status_parts = {}
            if downloaded then status_parts[#status_parts + 1] = "✓" end
            if ch.lang and ch.lang ~= "" then status_parts[#status_parts + 1] = tostring(ch.lang) end
            if ch.group and ch.group ~= "" then status_parts[#status_parts + 1] = tostring(ch.group):sub(1, 14) end

            ch_items[#ch_items + 1] = {
                text = prefix .. num_str .. title_str,
                mandatory = table.concat(status_parts, " • "),
                mandatory_dim = not downloaded,
                callback = function()
                    self:openOrDownloadChapter(ch)
                end,
                hold_callback = function()
                    self:openChapterHoldDialog(ch, num_str)
                end,
            }
        end
    end

    local used_h = title_bar:getSize().h + hero_row:getSize().h + action_wrap:getSize().h + divider:getSize().h
    local list_h = math.max(150, screen_h - used_h)

    local chapter_list = Menu:new{
        item_table = ch_items,
        no_title = true,
        is_borderless = true,
        is_popout = false,
        single_line = false,
        width = screen_w,
        height = list_h,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
            return true
        end,
    }

    self[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "left",
            title_bar,
            hero_row,
            action_wrap,
            divider,
            chapter_list,
        },
    }

    -- Se a capa ainda não estiver em cache, baixa em background leve após pintar
    local cached, url = getCachedCoverPath(manga)
    if not cached and url and not self._cover_tried then
        self._cover_tried = true
        UIManager:nextTick(function()
            if active_widgets[self] and downloadCoverSync(url, getCoverCachePath(url)) then
                self:refreshSelf()
            end
        end)
    end
end

function MangaDetailWidget:openSourcePicker()
    local dlg
    local function pick(src)
        UIManager:close(dlg)
        closeWidget(self)
        M.openMangaChapters(self.manga, src, self.parent_menu)
    end
    dlg = ButtonDialog:new{
        title = "Escolher fonte para " .. tostring(self.manga.title),
        buttons = {
            { { text = "Automático (Cascata)", callback = function() pick(nil) end } },
            { { text = "MangaDex (PT-BR)", callback = function() pick("mangadex_pt") end } },
            { { text = "MangaDex (EN)", callback = function() pick("mangadex_en") end } },
            { { text = "MangaLivre (PT-BR)", callback = function() pick("mangalivre") end } },
            { { text = "MangaLer (PT-BR)", callback = function() pick("mangaler") end } },
            { { text = "KakaManga (EN)", callback = function() pick("kakamanga") end } },
            { { text = "Cancelar", callback = function() UIManager:close(dlg) end } },
        },
    }
    UIManager:show(dlg)
end

function MangaDetailWidget:downloadNextFive(last_read)
    local manga = self.manga
    local chapters = self.chapters or {}
    Net.runWhenOnlineFast(function()
        Trapper:wrap(function()
            local last_idx
            if last_read and last_read.chapter_id then
                for idx, ch in ipairs(chapters) do
                    if ch.id == last_read.chapter_id then
                        last_idx = idx
                        break
                    end
                end
            end

            if last_idx == 1 then
                showMsg("Você já está no capítulo mais recente!", 2)
                return
            end

            local start_idx = last_idx and (last_idx - 1) or #chapters
            local to_dl = {}
            for i = start_idx, 1, -1 do
                local ch = chapters[i]
                if not Storage.isChapterDownloaded(manga, ch) then
                    to_dl[#to_dl + 1] = ch
                    if #to_dl >= 5 then break end
                end
            end
            if #to_dl == 0 then
                showMsg("Todos os próximos capítulos já estão baixados!", 2)
                return
            end
            local done = 0
            local failed = 0
            local last_err
            local cancelled = false
            for _, ch in ipairs(to_dl) do
                local path, dl_err = Downloader.downloadChapter(manga, ch)
                if dl_err == "CANCELLED" then
                    cancelled = true
                    showMsg(string.format("Download cancelado (%d/%d concluídos).", done, #to_dl), 3)
                    break
                elseif path then
                    done = done + 1
                else
                    failed = failed + 1
                    last_err = dl_err
                end
            end
            if done > 0 then
                if not cancelled then
                    if failed > 0 then
                        showMsg(string.format("Baixados %d capítulo(s); %d falhou(aram):\n%s", done, failed, tostring(last_err or "erro")), 4)
                    else
                        showMsg(string.format("Concluído: %d capítulo(s) baixado(s)!", done), 3)
                    end
                end
                self:refreshSelf()
                refreshHome()
            elseif not cancelled and failed > 0 then
                showMsg("Erro ao baixar capítulos:\n" .. tostring(last_err or "Falha no download"), 4)
            end
        end)
    end)
end

function MangaDetailWidget:openOrDownloadChapter(ch)
    local manga = self.manga
    if Storage.isChapterDownloaded(manga, ch) then
        local path = Storage.getChapterCbzPath(manga, ch)
        Storage.markChapterRead(manga, ch)
        closeAllWidgets()
        openCbzInReader(path)
        return
    end

    Net.runWhenOnlineFast(function()
        Trapper:wrap(function()
            local cbz_path, dl_err = Downloader.downloadChapter(manga, ch)
            if dl_err == "CANCELLED" then return end
            if not cbz_path then
                showMsg("Erro ao baixar capítulo:\n" .. tostring(dl_err), 4)
                return
            end
            Storage.markChapterRead(manga, ch)
            closeAllWidgets()
            openCbzInReader(cbz_path)
        end)
    end)
end

function MangaDetailWidget:openChapterHoldDialog(ch, num_str)
    local manga = self.manga
    local dlg
    local btns = {}
    if Storage.isChapterDownloaded(manga, ch) then
        btns[#btns + 1] = {
            {
                text = "Apagar download (.cbz)",
                callback = function()
                    os.remove(Storage.getChapterCbzPath(manga, ch))
                    UIManager:close(dlg)
                    self:refreshSelf()
                end,
            },
        }
    else
        btns[#btns + 1] = {
            {
                text = "Baixar sem abrir",
                callback = function()
                    UIManager:close(dlg)
                    Net.runWhenOnlineFast(function()
                        Trapper:wrap(function()
                            local path, dl_err = Downloader.downloadChapter(manga, ch)
                            if dl_err == "CANCELLED" then return end
                            if path then
                                showMsg("Capítulo baixado!", 2)
                                self:refreshSelf()
                            else
                                showMsg("Erro: " .. tostring(dl_err), 4)
                            end
                        end)
                    end)
                end,
            },
        }
    end
    btns[#btns + 1] = { { text = "Fechar", callback = function() UIManager:close(dlg) end } }
    dlg = ButtonDialog:new{
        title = num_str,
        buttons = btns,
    }
    UIManager:show(dlg)
end

function M.openMangaChapters(manga, force_source, parent_menu)
    Net.runWhenOnlineFast(function()
        Trapper:wrap(function()
            local infomsg = InfoMessage:new{
                text = "Carregando capítulos de:\n" .. tostring(manga.title) .. "...",
            }
            UIManager:show(infomsg)
            UIManager:forceRePaint()

            local pref_lang = Storage.getPref("preferred_lang", "pt-br")
            local chapters, loaded_source, loaded_lang, err = SourceMgr.loadChapters(manga, pref_lang, force_source, infomsg)
            UIManager:close(infomsg)

            if err == "CANCELLED" then return end
            if err and (#chapters == 0) then
                showMsg("Erro ao carregar capítulos:\n" .. tostring(err), 4)
                return
            end

            M.showChapterMenu(manga, chapters, loaded_source, loaded_lang, parent_menu)
        end)
    end)
end

function M.showChapterMenu(manga, chapters, loaded_source, loaded_lang, parent_menu)
    local detail = trackWidget(MangaDetailWidget:new{
        manga = manga,
        chapters = chapters,
        loaded_source = loaded_source,
        loaded_lang = loaded_lang,
        parent_menu = parent_menu,
    })
    UIManager:show(detail)
end

--------------------------------------------------------------------------------
-- Catálogo em Grade de Capas (3x2)
--------------------------------------------------------------------------------

local MangaGridWidget = InputContainer:extend{
    title = "Catálogo",
    mangas = nil,
    has_next_cb = nil,
    has_prev_cb = nil,
    page = 1,
    cols = 3,
    rows = 2,
}

function MangaGridWidget:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.covers_fullscreen = true
    self.mangas = self.mangas or {}
    self.per_page = self.cols * self.rows
    self._fetched_urls = {}
    self:build()
end

function MangaGridWidget:getPageSlice()
    local start_i = (self.page - 1) * self.per_page + 1
    local end_i = math.min(#self.mangas, start_i + self.per_page - 1)
    local slice = {}
    for i = start_i, end_i do
        slice[#slice + 1] = self.mangas[i]
    end
    return slice
end

function MangaGridWidget:fetchMissingCoversForCurrentPage()
    local slice = self:getPageSlice()
    local pending = {}
    for _, m in ipairs(slice) do
        local cached, url = getCachedCoverPath(m)
        if not cached and url and not self._fetched_urls[url] then
            self._fetched_urls[url] = true
            pending[#pending + 1] = url
        end
    end
    if #pending == 0 then return end

    UIManager:nextTick(function()
        local any_ok = false
        for _, url in ipairs(pending) do
            if not active_widgets[self] then return end
            if downloadCoverSync(url, getCoverCachePath(url)) then
                any_ok = true
            end
        end
        if any_ok and active_widgets[self] then
            self:build()
            UIManager:setDirty(self, "ui")
        end
    end)
end

function MangaGridWidget:build()
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad = Size.padding.large
    local gap = Size.padding.default
    local total_pages = math.max(1, math.ceil(#self.mangas / self.per_page))
    if self.page > total_pages then self.page = total_pages end

    local title_bar = TitleBar:new{
        width = screen_w,
        title = self.title,
        subtitle = string.format("%d título(s) • Pág. %d/%d", #self.mangas, self.page, total_pages),
        with_bottom_line = true,
        align = "left",
        close_callback = function()
            closeWidget(self)
        end,
    }

    -- Rodapé de paginação
    local footer_buttons = {
        {
            text = (self.page == 1 and self.has_prev_cb) and "‹‹ Lote ant." or "‹ Anterior",
            enabled = (self.page > 1) or (self.has_prev_cb ~= nil),
            callback = function()
                if self.page > 1 then
                    self.page = self.page - 1
                    self:build()
                    UIManager:setDirty(self, "ui")
                elseif self.has_prev_cb then
                    closeWidget(self)
                    self.has_prev_cb()
                end
            end,
        },
        {
            text = string.format("%d / %d", self.page, total_pages),
            enabled = false,
        },
        {
            text = (self.page == total_pages and self.has_next_cb) and "Mais ››" or "Próxima ›",
            enabled = (self.page < total_pages) or (self.has_next_cb ~= nil),
            callback = function()
                if self.page < total_pages then
                    self.page = self.page + 1
                    self:build()
                    UIManager:setDirty(self, "ui")
                elseif self.has_next_cb then
                    closeWidget(self)
                    self.has_next_cb()
                end
            end,
        },
    }

    local footer_bar = ButtonTable:new{
        width = screen_w - (pad * 2),
        buttons = { footer_buttons },
    }
    local footer_wrap = CenterContainer:new{
        dimen = Geom:new{ w = screen_w, h = footer_bar:getSize().h + Size.padding.large },
        footer_bar,
    }

    -- Área útil da grade
    local grid_area_h = screen_h - title_bar:getSize().h - footer_wrap:getSize().h - (pad * 2)
    local card_w = math.floor((screen_w - (pad * 2) - (gap * (self.cols - 1))) / self.cols)
    local card_h = math.floor((grid_area_h - (gap * (self.rows - 1))) / self.rows)
    local text_h = math.max(54, math.floor(card_h * 0.28))
    local cover_w = card_w - Size.padding.small * 2
    local cover_h = math.min(card_h - text_h - Size.padding.small * 3, math.floor(cover_w * 1.48))
    cover_w = math.min(cover_w, math.floor(cover_h / 1.42))

    local slice = self:getPageSlice()
    local grid_rows = VerticalGroup:new{ align = "center" }

    if #slice == 0 then
        grid_rows[#grid_rows + 1] = CenterContainer:new{
            dimen = Geom:new{ w = screen_w, h = grid_area_h },
            TextWidget:new{
                text = "Nenhum mangá encontrado.",
                face = Font:getFace("smallinfofont"),
            },
        }
    else
        for r = 1, self.rows do
            local row_group = HorizontalGroup:new{ align = "top" }
            for c = 1, self.cols do
                local idx = (r - 1) * self.cols + c
                local m = slice[idx]
                if m then
                    local is_fav = Storage.isFavorite(m.id)
                    local badge = (is_fav and "★ " or "") .. getSourceTag(m.source)
                    local card_content = FrameContainer:new{
                        width = card_w,
                        height = card_h,
                        padding = Size.padding.small,
                        margin = 0,
                        bordersize = Size.border.thin,
                        color = Blitbuffer.COLOR_GRAY,
                        background = Blitbuffer.COLOR_WHITE,
                        VerticalGroup:new{
                            align = "center",
                            buildCoverWidget(m, cover_w, cover_h),
                            VerticalSpan:new{ width = Size.padding.tiny },
                            TextBoxWidget:new{
                                text = tostring(m.title),
                                face = Font:getFace("xx_smallinfofont"),
                                width = card_w - Size.padding.small * 2,
                                height = math.max(32, text_h - 18),
                                alignment = "center",
                            },
                            TextWidget:new{
                                text = badge,
                                face = Font:getFace("xx_smallinfofont", 12),
                                fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                                max_width = card_w - Size.padding.small * 2,
                            },
                        },
                    }
                    row_group[#row_group + 1] = TapCard:new{
                        card_content,
                        on_tap = function()
                            M.openMangaChapters(m, nil, self)
                        end,
                        on_hold = function()
                            local now_fav = Storage.toggleFavorite(m)
                            showMsg(now_fav and ("★ " .. tostring(m.title) .. " favoritado!") or "Removido dos favoritos.", 2)
                            self:build()
                            UIManager:setDirty(self, "ui")
                        end,
                    }
                else
                    row_group[#row_group + 1] = HorizontalSpan:new{ width = card_w }
                end
                if c < self.cols then
                    row_group[#row_group + 1] = HorizontalSpan:new{ width = gap }
                end
            end
            grid_rows[#grid_rows + 1] = row_group
            if r < self.rows then
                grid_rows[#grid_rows + 1] = VerticalSpan:new{ width = gap }
            end
        end
    end

    self[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "center",
            title_bar,
            VerticalSpan:new{ width = pad },
            CenterContainer:new{
                dimen = Geom:new{ w = screen_w, h = grid_area_h },
                grid_rows,
            },
            VerticalSpan:new{ width = pad },
            LineWidget:new{
                dimen = Geom:new{ w = screen_w, h = Size.line.thin },
                background = Blitbuffer.COLOR_GRAY,
            },
            footer_wrap,
        },
    }

    self:fetchMissingCoversForCurrentPage()
end

local function showMangaList(title, mangas, has_next_cb, has_prev_cb)
    local grid = trackWidget(MangaGridWidget:new{
        title = title,
        mangas = mangas or {},
        has_next_cb = has_next_cb,
        has_prev_cb = has_prev_cb,
    })
    UIManager:show(grid)
end

--------------------------------------------------------------------------------
-- Busca, Populares, Favoritos, Histórico e Configurações
--------------------------------------------------------------------------------

--- Busca com paginação por lotes de 20.
-- openSearch()            -> abre o diálogo de entrada
-- openSearch(q, offset)   -> executa a busca e mostra a grade
function M.openSearch(query, offset)
    offset = offset or 0
    if not query then
        local dlg
        dlg = InputDialog:new{
            title = "Buscar Mangá",
            input = "",
            input_hint = "Ex: Solo Leveling, One Piece, Berserk...",
            buttons = {
                {
                    {
                        text = "Cancelar",
                        callback = function() UIManager:close(dlg) end,
                    },
                    {
                        text = "Buscar",
                        is_enter_default = true,
                        callback = function()
                            local q = dlg:getInputText()
                            UIManager:close(dlg)
                            if not q or q:gsub("^%s+", ""):gsub("%s+$", "") == "" then return end
                            M.openSearch(q, 0)
                        end,
                    },
                },
            },
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
        return
    end

    Net.runWhenOnlineFast(function()
        Trapper:wrap(function()
            local infomsg = InfoMessage:new{ text = "Buscando: " .. query .. "..." }
            UIManager:show(infomsg)
            UIManager:forceRePaint()
            local include_wp = Storage.getPref("include_wp_search", true)
            local results, err = SourceMgr.search(query, offset, 20, include_wp, infomsg)
            UIManager:close(infomsg)
            if err == "CANCELLED" then return end
            if not results then
                showMsg("Erro na busca:\n" .. tostring(err), 4)
                return
            end
            local prev_cb
            if offset >= 20 then
                prev_cb = function()
                    M.openSearch(query, offset - 20)
                end
            end
            local next_cb
            if #results >= 20 then
                next_cb = function()
                    M.openSearch(query, offset + 20)
                end
            end
            showMangaList(
                string.format("Busca: %s (lote %d)", query, math.floor(offset / 20) + 1),
                results,
                next_cb,
                prev_cb
            )
        end)
    end)
end

function M.openPopular(sort, offset, title_prefix)
    offset = offset or 0
    Net.runWhenOnlineFast(function()
        Trapper:wrap(function()
            local infomsg = InfoMessage:new{ text = "Carregando catálogo..." }
            UIManager:show(infomsg)
            UIManager:forceRePaint()
            local results, err = SourceMgr.popular(offset, 20, sort, infomsg)
            UIManager:close(infomsg)
            if err == "CANCELLED" then return end
            if not results then
                showMsg("Erro ao carregar:\n" .. tostring(err), 4)
                return
            end
            local prev_cb
            if offset >= 20 then
                prev_cb = function()
                    M.openPopular(sort, offset - 20, title_prefix)
                end
            end
            local next_cb
            if #results >= 20 then
                next_cb = function()
                    M.openPopular(sort, offset + 20, title_prefix)
                end
            end
            showMangaList(string.format("%s (lote %d)", title_prefix, math.floor(offset / 20) + 1), results, next_cb, prev_cb)
        end)
    end)
end

function M.openFavorites()
    local favs = Storage.getFavorites()
    if #favs == 0 then
        showMsg("Você ainda não tem mangás favoritos.\nDica: segure em qualquer capa para favoritar.", 3)
        return
    end
    showMangaList("★ Favoritos (" .. #favs .. ")", favs)
end

function M.openHistory()
    local hist = Storage.getHistoryList()
    if #hist == 0 then
        showMsg("Nenhum capítulo lido recentemente.", 2)
        return
    end
    local hist_menu
    local items = {}
    for _, entry in ipairs(hist) do
        local cap = entry.chapter_number and ("Cap. " .. tostring(entry.chapter_number)) or "Cap."
        items[#items + 1] = {
            text = tostring(entry.title),
            mandatory = string.format("%s • %s", cap, getSourceTag(entry.source)),
            callback = function()
                M.openMangaChapters({
                    id = entry.manga_id,
                    title = entry.title,
                    cover_url = entry.cover_url,
                    alt_pt_br = entry.alt_pt_br,
                    alt_en = entry.alt_en,
                    wp_site_key = entry.wp_site_key,
                    wp_slug = entry.wp_slug,
                    source = entry.source or "mangadex",
                }, nil, hist_menu)
            end,
        }
    end
    hist_menu = makeMenu("Histórico de Leitura", items)
    UIManager:show(hist_menu)
end

--------------------------------------------------------------------------------
-- Biblioteca offline: capítulos baixados (.cbz), sem precisar de Wi-Fi
--------------------------------------------------------------------------------

function M.openLibrary()
    local lib = Storage.getDownloadedMangas()
    if #lib == 0 then
        showMsg("Nenhum capítulo baixado ainda.\n\nOs downloads ficam em koreader/kairo_downloads/ e podem ser lidos sem Wi-Fi. Segure em uma capa para favoritar e use \"+5 Caps\" para baixar em lote.", 5)
        return
    end
    local library_menu
    local items = {}
    for _, manga_entry in ipairs(lib) do
        items[#items + 1] = {
            text = manga_entry.title,
            mandatory = string.format("%d cap. • %.1f MB",
                #manga_entry.chapters, manga_entry.total_size / (1024 * 1024)),
            callback = function()
                M.openLibraryManga(manga_entry, library_menu)
            end,
            hold_callback = function()
                UIManager:show(ConfirmBox:new{
                    text = "Apagar TODOS os downloads de\n" .. manga_entry.title .. "?",
                    ok_text = "Apagar",
                    cancel_text = "Cancelar",
                    ok_callback = function()
                        Storage.deleteMangaDownloads(manga_entry.dir)
                        showMsg("Downloads apagados.", 2)
                        closeWidget(library_menu)
                        refreshHome()
                        if #Storage.getDownloadedMangas() > 0 then
                            M.openLibrary()
                        end
                    end,
                })
            end,
        }
    end
    library_menu = makeMenu("Biblioteca Offline (" .. tostring(#lib) .. ")", items)
    UIManager:show(library_menu)
end

function M.openLibraryManga(entry, parent_menu)
    local ch_menu
    local items = {}
    for _, ch in ipairs(entry.chapters) do
        local label = ch.number and ("Cap. " .. tostring(ch.number)) or ch.name:gsub("%.cbz$", "")
        local src_tag = ch.source and (" • " .. tostring(ch.source)) or ""
        items[#items + 1] = {
            text = label,
            mandatory = string.format("%.1f MB%s", ch.size / (1024 * 1024), src_tag),
            callback = function()
                closeAllWidgets()
                openCbzInReader(ch.path)
            end,
            hold_callback = function()
                UIManager:show(ConfirmBox:new{
                    text = "Apagar o arquivo\n" .. ch.name .. "?",
                    ok_text = "Apagar",
                    cancel_text = "Cancelar",
                    ok_callback = function()
                        os.remove(ch.path)
                        local has_more_cbz = false
                        if lfs.attributes(entry.dir, "mode") == "directory" then
                            for f in lfs.dir(entry.dir) do
                                if f:sub(-4) == ".cbz" then
                                    has_more_cbz = true
                                    break
                                end
                            end
                        end
                        if not has_more_cbz then
                            Storage.deleteMangaDownloads(entry.dir)
                        end
                        showMsg("Capítulo apagado.", 2)
                        closeWidget(ch_menu)
                        if parent_menu and active_widgets[parent_menu] then
                            closeWidget(parent_menu)
                        end
                        refreshHome()
                        if #Storage.getDownloadedMangas() > 0 then
                            M.openLibrary()
                        end
                    end,
                })
            end,
        }
    end
    ch_menu = makeMenu(entry.title, items)
    UIManager:show(ch_menu)
end

function M.openSettings()
    local settings_menu
    local pref_lang = Storage.getPref("preferred_lang", "pt-br")
    local data_saver = Storage.getPref("data_saver", true)
    local include_wp = Storage.getPref("include_wp_search", true)

    local items = {
        {
            text = "Idioma preferido",
            mandatory = (pref_lang == "pt-br" and "Português (PT-BR)" or "Inglês (EN)"),
            callback = function()
                local next_lang = pref_lang == "pt-br" and "en" or "pt-br"
                Storage.setPref("preferred_lang", next_lang)
                closeWidget(settings_menu)
                M.openSettings()
            end,
        },
        {
            text = "Economia de dados (Data Saver)",
            mandatory = data_saver and "Ativado" or "Desativado",
            callback = function()
                Storage.setPref("data_saver", not data_saver)
                closeWidget(settings_menu)
                M.openSettings()
            end,
        },
        {
            text = "Incluir MangaLivre/MangaLer na busca",
            mandatory = include_wp and "Sim" or "Não",
            callback = function()
                Storage.setPref("include_wp_search", not include_wp)
                closeWidget(settings_menu)
                M.openSettings()
            end,
        },
        {
            text = "Limpar cache de capas",
            mandatory = "Liberar espaço",
            callback = function()
                if lfs.attributes(COVER_CACHE_DIR, "mode") == "directory" then
                    local count = 0
                    for file in lfs.dir(COVER_CACHE_DIR) do
                        if file ~= "." and file ~= ".." then
                            os.remove(COVER_CACHE_DIR .. "/" .. file)
                            count = count + 1
                        end
                    end
                    showMsg(string.format("%d capa(s) removida(s) do cache.", count), 2)
                else
                    showMsg("Cache de capas já está vazio.", 2)
                end
            end,
        },
    }
    settings_menu = makeMenu("Configurações Kairo", items)
    UIManager:show(settings_menu)
end

--------------------------------------------------------------------------------
-- Tela Inicial (Kairo Hub)
--------------------------------------------------------------------------------

local HomeHubWidget = InputContainer:extend{}

function HomeHubWidget:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.covers_fullscreen = true
    self:build()
end

function HomeHubWidget:build()
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad = Size.padding.large
    local inner_w = screen_w - (pad * 2)

    local favs = Storage.getFavorites()
    local hist = Storage.getHistoryList()
    local pref_lang = Storage.getPref("preferred_lang", "pt-br")

    -- Conta capítulos baixados para o atalho da Biblioteca offline
    local lib_count = 0
    for _, dl in ipairs(Storage.getDownloadedMangas()) do
        lib_count = lib_count + #dl.chapters
    end

    local title_bar = TitleBar:new{
        width = screen_w,
        title = "KAIRO MANGA",
        subtitle = string.format("Biblioteca E-Ink • %s", pref_lang:upper()),
        with_bottom_line = true,
        align = "left",
        close_callback = function()
            closeWidget(self)
        end,
    }

    -- Botão de busca em destaque
    local search_btn = Button:new{
        text = "Buscar mangá por título...",
        width = inner_w,
        bordersize = Size.border.thick,
        padding_v = Size.padding.large,
        text_font_face = "smallinfofont",
        callback = function()
            M.openSearch()
        end,
    }

    -- Card "Continuar Lendo" se houver histórico
    local continue_section
    if hist and #hist > 0 then
        local last = hist[1]
        local mini_w = math.floor(screen_w * 0.16)
        local mini_h = math.floor(mini_w * 1.42)
        local text_w = inner_w - mini_w - (Size.padding.large * 3)
        local cap_str = last.chapter_number and ("Cap. " .. tostring(last.chapter_number)) or "Continuar"

        local last_manga = {
            id = last.manga_id,
            title = last.title,
            cover_url = last.cover_url,
            alt_pt_br = last.alt_pt_br,
            alt_en = last.alt_en,
            wp_site_key = last.wp_site_key,
            wp_slug = last.wp_slug,
            source = last.source or "mangadex",
        }

        local card_box = FrameContainer:new{
            width = inner_w,
            padding = Size.padding.default,
            bordersize = Size.border.default,
            color = Blitbuffer.COLOR_BLACK,
            background = Blitbuffer.COLOR_WHITE,
            HorizontalGroup:new{
                align = "center",
                buildCoverWidget(last_manga, mini_w, mini_h),
                HorizontalSpan:new{ width = Size.padding.large },
                VerticalGroup:new{
                    align = "left",
                    TextWidget:new{
                        text = "CONTINUAR LENDO",
                        face = Font:getFace("xx_smallinfofont", 13),
                        fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                    },
                    VerticalSpan:new{ width = Size.padding.tiny },
                    TextBoxWidget:new{
                        text = tostring(last.title),
                        face = Font:getFace("smalltfont"),
                        width = text_w,
                        height = math.floor(mini_h * 0.5),
                    },
                    TextWidget:new{
                        text = string.format("%s  •  %s  ›", cap_str, getSourceTag(last.source)),
                        face = Font:getFace("xx_smallinfofont"),
                        max_width = text_w,
                    },
                },
            },
        }

        continue_section = TapCard:new{
            card_box,
            on_tap = function()
                M.openMangaChapters(last_manga, nil, self)
            end,
        }
    else
        continue_section = FrameContainer:new{
            width = inner_w,
            padding = Size.padding.large,
            bordersize = Size.border.thin,
            color = Blitbuffer.COLOR_GRAY,
            background = Blitbuffer.COLOR_GRAY_E,
            TextBoxWidget:new{
                text = "Nenhuma leitura recente ainda. Use a busca acima ou explore os Populares abaixo.",
                face = Font:getFace("xx_smallinfofont"),
                width = inner_w - (Size.padding.large * 2),
                alignment = "center",
            },
        }
    end

    -- Grade de navegação principal (3 linhas x 2 colunas)
    -- NOTA: textos em linha única — o Button/TextWidget do KOReader não
    -- suporta "\n" (renderizaria caracteres quebrados no e-ink).
    local nav_table = ButtonTable:new{
        width = inner_w,
        buttons = {
            {
                {
                    text = "Favoritos (" .. tostring(#favs) .. ")",
                    callback = function() M.openFavorites() end,
                },
                {
                    text = "Histórico (" .. tostring(#hist) .. ")",
                    callback = function() M.openHistory() end,
                },
            },
            {
                {
                    text = "Populares",
                    callback = function() M.openPopular("followed", 0, "Populares") end,
                },
                {
                    text = "Recentes",
                    callback = function() M.openPopular("latest", 0, "Recentes") end,
                },
            },
            {
                {
                    text = "Biblioteca offline (" .. tostring(lib_count) .. ")",
                    callback = function() M.openLibrary() end,
                },
                {
                    text = "Configurações",
                    callback = function() M.openSettings() end,
                },
            },
        },
    }

    local body = VerticalGroup:new{
        align = "center",
        title_bar,
        VerticalSpan:new{ width = Size.padding.large },
        search_btn,
        VerticalSpan:new{ width = Size.padding.large },
        continue_section,
        VerticalSpan:new{ width = Size.padding.large },
        LeftContainer:new{
            dimen = Geom:new{ w = inner_w, h = Size.padding.large + 16 },
            TextWidget:new{
                text = "EXPLORAR & BIBLIOTECA",
                face = Font:getFace("xx_smallinfofont", 13),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            },
        },
        nav_table,
    }

    self[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        body,
    }
end

function M.openHome()
    if home_widget then
        closeWidget(home_widget)
    end
    home_widget = trackWidget(HomeHubWidget:new{})
    UIManager:show(home_widget)
end

return M
