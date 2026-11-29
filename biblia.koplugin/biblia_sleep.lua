local Blitbuffer = require("ffi/blitbuffer")
local Corpus = require("biblia_corpus")
local Device = require("device")
local Font = require("ui/font")
local TextBox = require("ui/widget/textboxwidget")
local logger = require("logger")

local Sleep = { setting = "biblia_sleep_card" }
local Screen = Device.screen
local SERIF = "noto/NotoSerif-Regular.ttf"
local passages = {
    { "PSA", 23, 1 }, { "JOH", 14, 27 }, { "PSA", 119, 105 },
    { "MAT", 11, 28 }, { "1JO", 4, 19 }, { "PSA", 46, 1 },
    { "PHI", 4, 4 }, { "JAM", 1, 5 }, { "PSA", 121, 2 },
    { "ROM", 12, 12 }, { "PRO", 17, 17 }, { "COL", 3, 14 },
    { "MAT", 5, 9 }, { "LAM", 3, 23 }, { "PSA", 34, 8 },
    { "ROM", 15, 13 }, { "1TH", 5, 18 }, { "MAT", 6, 21 },
}

local function verse(corpus, code, chapter, number, edition)
    local chapters = corpus:chapters(code, edition)
    local text, first, last = Corpus.row(chapters and chapters[chapter], number)
    local label = first and last ~= first and (first .. "–" .. last) or number
    local ref = corpus:getBook(code).name .. " " .. chapter .. ":" .. label
    if text == "" or text == "]]" then text = nil end
    return text, ref
end

local function render(app)
    local w, h = Screen:getWidth(), Screen:getHeight()
    if w > h then w, h = h, w end -- the native cover screensaver paints in portrait
    local margin = math.floor(w * 0.09)
    local width = w - 2 * margin
    local s = app.state
    local reading, ref = verse(app.corpus, s.code, s.chapter, s.verse, s.version)
    local step = tonumber(G_reader_settings:readSetting("biblia_sleep_passage")) or 0
    local next_step, daily, daily_ref
    for offset = 1, #passages do
        next_step = (step + offset - 1) % #passages + 1
        local code, chapter, number = unpack(passages[next_step])
        if code ~= s.code or chapter ~= s.chapter or number ~= s.verse then
            daily, daily_ref = verse(app.corpus, code, chapter, number, "BES")
            if daily then break end
        end
    end
    if not daily then return end

    local items, height = {}, 0
    local function space(fraction)
        height = height + math.floor(h * fraction)
    end
    local function add(text, face, size, bold, limit)
        local item = TextBox:new{
            text = text, face = Font:getFace(face, size), width = width,
            bold = bold, alignment = "center", lang = "es", line_height = 0.27,
            height = limit and math.floor(h * limit), height_adjust = true,
            height_overflow_show_ellipsis = true,
        }
        items[#items + 1] = { widget = item, y = height }
        height = height + item:getSize().h
    end

    add("ÚLTIMA LECTURA", "cfont", 14, true)
    space(0.018)
    add(ref, SERIF, 33, true)
    space(0.01)
    add(s.version, "cfont", 14, false)
    if reading then
        space(0.025)
        add(reading, SERIF, 22, false, 0.17)
    end
    space(0.05)
    local rule_y = height
    space(0.05)
    add("PARA MEDITAR", "cfont", 14, true)
    space(0.024)
    add(daily, SERIF, 27, false, 0.27)
    space(0.023)
    add(daily_ref .. " · BES", "cfont", 15, true)

    local top = math.max(0, math.floor((h - height) * 0.45))
    local image = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    image:fill(Blitbuffer.COLOR_WHITE)
    local rule_w = math.floor(w * 0.15)
    image:paintRect(math.floor((w - rule_w) / 2), top + rule_y, rule_w, 2, Blitbuffer.COLOR_GRAY_7)
    for _, item in ipairs(items) do
        item.widget:paintTo(image, margin, top + item.y)
        item.widget:free(true)
    end
    return image, next_step
end

function Sleep.attach(app)
    if not Device:supportsScreensaver() then return end
    local saver = require("ui/screensaver")
    -- Kindle prepares the native screen before it broadcasts Suspend.
    local setup = saver.setup
    local function setupBiblia(self, event, ...)
        setup(self, event, ...)
        if event or not self.ui or G_reader_settings:isFalse(Sleep.setting) then return end
        local ok, image, step = pcall(render, app)
        if not ok then
            logger.warn("Biblia: no se pudo dibujar la pantalla de suspensión", image)
            return
        end
        if not image then return end
        if self.image then self.image:free() end -- replace the native cover buffer, if any
        self.image, self.image_file = image, nil
        self.screensaver_type, self.screensaver_background = "cover", "white"
        self.show_message, self.overlay_message = false, nil
        G_reader_settings:saveSetting("biblia_sleep_passage", step)
    end
    saver.setup = setupBiblia
    return function()
        if saver.setup == setupBiblia then saver.setup = setup end
    end
end

return Sleep
