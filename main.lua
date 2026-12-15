--- Kairo Manga plugin entry point for KOReader.
local InputContainer = require("ui/widget/container/inputcontainer")
local Dispatcher = require("dispatcher")
local _ = require("gettext")
local KairoUI = require("kairo/ui")

local Kairo = InputContainer:new{
    name = "kairo",
    is_doc_only = false,
}

function Kairo:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Kairo:onDispatcherRegisterActions()
    Dispatcher:registerAction("kairo_manga_open", {
        category = "none",
        event = "OpenKairoManga",
        title = _("Kairo Manga"),
        general = true,
    })
end

function Kairo:onOpenKairoManga()
    KairoUI.openHome()
end

function Kairo:addToMainMenu(menu_items)
    menu_items.kairo_manga = {
        text = _("Kairo Manga"),
        sorting_hint = "tools",
        callback = function()
            KairoUI.openHome()
        end,
    }
end

return Kairo
