local Device = require("device")
local InputContainer = require("ui/widget/container/inputcontainer")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local App = require("biblia_app")
local Corpus = require("biblia_corpus")
local Sleep = require("biblia_sleep")

local Biblia = InputContainer:extend{ name = "biblia", is_doc_only = false }

function Biblia:init()
    self.ui.menu:registerToMainMenu(self)
    if not Device:isTouchDevice() then return end
    local corner = G_defaults:readSetting("DTAP_ZONE_TOP_RIGHT")
    self.ui:registerTouchZones({ {
        id = "biblia_open_corner",
        ges = "hold",
        screen_zone = { ratio_x = corner.x, ratio_y = corner.y, ratio_w = corner.w, ratio_h = corner.h },
        overrides = { "hold_top_right_corner", "readerhighlight_hold" },
        handler = function()
            if G_reader_settings:isFalse("biblia_corner_shortcut") then return false end
            self:open()
            return true
        end,
    } })
end

function Biblia:addToMainMenu(menu_items)
    menu_items.biblia = {
        text = "Biblia",
        sorting_hint = "tools",
        callback = function() self:open() end,
    }
end

function Biblia:open()
    if self.app then return end
    local corpus = Corpus.open(self.path .. "/data")
    if not corpus then
        UIManager:show(InfoMessage:new{ text = "Faltan los textos de la Biblia. Reinstala el plugin completo." })
        return
    end
    local detach_sleep
    self.app = App:new{
        corpus = corpus,
        saved = G_reader_settings:readSetting("biblia_state"),
        closed = function()
            if detach_sleep then detach_sleep() end
            self.app = nil
            G_reader_settings:flush()
        end,
    }
    detach_sleep = Sleep.attach(self.app)
    UIManager:show(self.app)
end

return Biblia
