local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local Frame = require("ui/widget/container/framecontainer")
local Horizontal = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local Line = require("ui/widget/linewidget")
local ScrollText = require("ui/widget/scrolltextwidget")
local Text = require("ui/widget/textboxwidget")
local Vertical = require("ui/widget/verticalgroup")
local Widget = require("ui/widget/widget")
local lfs = require("libs/libkoreader-lfs")
local Corpus = require("biblia_corpus")
local Search = require("biblia_search")
local Sleep = require("biblia_sleep")

local Screen = Device.screen
local App = InputContainer:extend{ covers_fullscreen = true, modal = true }
local MIN_FONT, DEFAULT_FONT, MAX_FONT = 19, 25, 35
local SERIF = "noto/NotoSerif-Regular.ttf"

local function px(n)
    return Screen:scaleBySize(n)
end

local function spacer(h, w)
    return Widget:new{ dimen = Geom:new{ w = w or 0, h = h or 0 } }
end

local function textValue(value)
    if not value or value == "" or value == "]]" then return "Sin texto en esta traducción." end
    return value
end

-- A block of widgets that runs callback on tap.
local Tappable = InputContainer:extend{}

function Tappable:init()
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
end

function Tappable:onTap()
    self.callback()
    return true
end

local function samePlace(a, b)
    return a and a.code == b.code and a.chapter == b.chapter and a.verse == b.verse and a.version == b.version
end

function App:init()
    local saved = type(self.saved) == "table" and self.saved or {}
    local code = self.corpus:getBook(saved.code) and saved.code or "JOH"
    local version = self.corpus.names[saved.version] and saved.version or "RV1909"
    local chapters = self.corpus:chapters(code, version) or {}
    local chapter = chapters[saved.chapter] and saved.chapter or 1
    local rows = chapters[chapter]
    local verse = type(saved.verse) == "number" and saved.verse >= 1 and saved.verse % 1 == 0 and saved.verse
        or (rows and rows.order[1]) or 1
    self.state = { code = code, chapter = chapter, verse = verse, version = version,
        font = math.max(MIN_FONT, math.min(MAX_FONT, tonumber(saved.font) or DEFAULT_FONT)) }
    self.compare_version = self.corpus.names[saved.compare_version] and saved.compare_version or nil
    local origin = saved.return_to
    if type(origin) == "table" and self.corpus:getBook(origin.code) and self.corpus.names[origin.version]
        and type(origin.chapter) == "number" and type(origin.verse) == "number" and not samePlace(origin, self.state) then
        self.return_to = origin
    end
    self.marks = G_reader_settings:readSetting("biblia_marks") or {}
    self.search_path = self.corpus.path .. "/busqueda"
    self.can_search = lfs.attributes(self.search_path .. "/modelo.bin", "mode") == "file"
    self.mode = "read"
    self:resetPageHistory()
    self.key_events.AppBack = { { "Back" }, { "Esc" } }
    self:registerTouchZones({
        {
            id = "biblia_page_swipe", ges = "swipe",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges)
                if ges.direction == "west" then
                    if self.mode == "read" then return self:turnPage(-1) end
                    return self:onAppBack()
                end
                if ges.direction == "east" then return self:turnPage(1) end
                return false
            end,
        },
        {
            id = "biblia_page_left", ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0.12, ratio_w = 0.12, ratio_h = 0.76 },
            handler = function() return self:turnPage(-1) end,
        },
        {
            id = "biblia_page_right", ges = "tap",
            screen_zone = { ratio_x = 0.88, ratio_y = 0.12, ratio_w = 0.12, ratio_h = 0.76 },
            handler = function() return self:turnPage(1) end,
        },
    })
    self:render()
end

function App:turnPage(step)
    if self.mode ~= "read" then return false end
    self:page(step)
    return true
end

function App:save()
    local s = self.state
    G_reader_settings:saveSetting("biblia_state", {
        code = s.code, chapter = s.chapter, verse = s.verse, version = s.version, font = s.font,
        compare_version = self.compare_version, return_to = self.return_to,
    })
end

function App:go(mode)
    self.mode = mode
    self:render()
    return true
end

function App:resetPageHistory()
    self.page_history = { [-1] = {}, [1] = {} }
end

function App:readAt(code, chapter, verse, version, turning_page)
    if not turning_page then self:resetPageHistory() end
    local s = self.state
    s.code, s.chapter, s.verse = code, chapter, verse
    if version and version ~= s.version then
        self.compare_version = s.version
        s.version = version
    end
    if samePlace(self.return_to, s) then self.return_to = nil end
    self:save()
    return self:go("read")
end

function App:jumpTo(code, chapter, verse, version)
    local s = self.state
    if not self.return_to and not samePlace(s, { code = code, chapter = chapter, verse = verse, version = version or s.version }) then
        self.return_to = { code = s.code, chapter = s.chapter, verse = s.verse, version = s.version }
    end
    return self:readAt(code, chapter, verse, version)
end

function App:returnToReading()
    local origin = self.return_to
    if not origin then return end
    self.return_to = nil
    return self:readAt(origin.code, origin.chapter, origin.verse, origin.version)
end

function App:reference(verse)
    local s = self.state
    local title = self.corpus:getBook(s.code).name .. " " .. s.chapter
    return verse and (title .. ":" .. verse) or title
end

function App:onAppBack()
    if self.mode == "read" then
        UIManager:close(self)
    elseif self.mode == "verses" then
        return self:go("chapters")
    elseif self.mode == "compare_versions" then
        return self:go("compare")
    elseif self.mode == "credits" then
        return self:go("settings")
    else
        return self:go("read")
    end
    return true
end

function App:onCloseWidget()
    self:save()
    if self.closed then self.closed() end
    self:clear()
    UIManager:setDirty(nil, "ui")
end

function App:button(label, width, action, style)
    style = style or {}
    return Button:new{
        text = label, width = width, max_width = style.max_width, height = px(style.height or 43),
        padding_h = px(style.padding or 5), padding_v = px(2),
        bordersize = style.borderless and 0 or math.max(1, px(1)), radius = px(4),
        text_font_size = style.size or 16, text_font_bold = style.bold ~= false,
        text_font_face = style.face or "cfont", align = style.align or "center",
        background = style.selected and Blitbuffer.COLOR_LIGHT_GRAY or nil,
        callback = action, hold_callback = style.hold, enabled = action ~= nil,
    }
end

function App:label(value, size, bold, width, face, color, align)
    return Text:new{
        text = value, face = Font:getFace(face or "cfont", size), bold = bold,
        width = width or self.w, line_height = 0.32, alignment = align or "left",
        fgcolor = color or Blitbuffer.COLOR_BLACK, lang = "es", auto_para_direction = false,
    }
end

function App:line()
    return Line:new{
        dimen = Geom:new{ w = self.w, h = math.max(1, px(1)) }, background = Blitbuffer.COLOR_LIGHT_GRAY,
    }
end

function App:row(...)
    local row = Horizontal:new{ align = "center" }
    for _, item in ipairs({ ... }) do row[#row + 1] = item end
    return row
end

function App:actionRow(items)
    local row = Horizontal:new{ align = "center" }
    local gap = px(8)
    local width = math.floor((self.w - gap * (#items - 1)) / #items)
    for i, item in ipairs(items) do
        if i > 1 then row[#row + 1] = spacer(0, gap) end
        row[#row + 1] = self:button(item[1], width, item[2], item[3])
    end
    return row
end

function App:header(kicker, title, subtitle)
    local button_w = px(86)
    local header = Vertical:new{ align = "left",
        self:row(
            self:button("‹ Atrás", button_w, function() self:onAppBack() end, { borderless = true, size = 16 }),
            self:label(kicker, 15, true, self.w - button_w * 2, nil, nil, "center"),
            self:exitButton(button_w)
        ),
        self:line(), spacer(px(12)),
    }
    if title then
        header[#header + 1] = self:label(title, 34, true, self.w, SERIF)
        if subtitle then header[#header + 1] = self:label(subtitle, 16, false, self.w, nil, Blitbuffer.COLOR_GRAY_5) end
        header[#header + 1] = spacer(px(12))
    end
    return header
end

function App:screen(header, body, footer)
    local rest = self.h - header:getSize().h - body:getSize().h - (footer and footer:getSize().h or 0)
    return Frame:new{
        background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0,
        padding_left = self.margin_x, padding_right = self.full_w - self.w - self.margin_x,
        padding_top = self.margin_y, padding_bottom = self.margin_y,
        Vertical:new{ align = "left", spacer(0, self.w), header, body, spacer(math.max(0, rest)), footer },
    }
end

function App:exitButton(width)
    return self:button("Salir", width, function() UIManager:close(self) end,
        { borderless = true, size = 16 })
end

function App:readHeader(missing)
    local s = self.state
    local version_w, settings_w, chapter_w, exit_w = px(100), px(48), px(67), px(64)
    local search_w = self.can_search and settings_w or 0
    local book_room = self.w - version_w - settings_w - chapter_w - exit_w - search_w
    local book = self:button(self.corpus:getBook(s.code).name .. "  ▾", nil,
        function() self:openBooks() end, { borderless = true, size = 23, face = SERIF, max_width = book_room, padding = 0 })
    local header = Vertical:new{ align = "left",
        self:row(
            book,
            self:button(s.chapter .. "  ▾", chapter_w,
                function() self:openChapters() end, { borderless = true, size = 20, face = SERIF }),
            spacer(0, math.max(0, book_room - book:getSize().w)),
            self:button(s.version .. "  ▾", version_w,
                function() self:go("versions") end, { borderless = true, size = 16 }),
            self.can_search and Button:new{
                icon = "appbar.search", width = search_w, height = px(43), bordersize = 0,
                icon_width = px(26), icon_height = px(26),
                callback = function()
                    if self.search_results then return self:go("search") end
                    self:askSearch()
                end,
            } or spacer(),
            self:button("Aa", settings_w,
                function() self:go("settings") end, { borderless = true, size = 18 }),
            self:exitButton(exit_w)
        ),
        self:line(), spacer(px(14)),
    }
    if missing then
        header[#header + 1] = self:label("El versículo " .. s.verse .. " no figura en esta edición.",
            15, false, self.w, nil, Blitbuffer.COLOR_GRAY_5)
        header[#header + 1] = spacer(px(8))
    end
    return header
end

function App:readFooter(first, last)
    local label = first == last and tostring(first) or first .. "–" .. last
    local width = px(60)
    local arrows = { borderless = true, height = 38, size = 24 }
    local center_w = self.w - width * 2
    local center = self.return_to
        and self:button("↶  Volver a mi lectura", center_w, function() self:returnToReading() end,
            { borderless = true, height = 38, size = 15 })
        or self:label(label, 15, false, center_w, nil, Blitbuffer.COLOR_GRAY_5, "center")
    return Vertical:new{ align = "left", self:line(), self:row(
        self:button("‹", width, self.has_previous and function() self:page(-1) end, arrows),
        center,
        self:button("›", width, self.has_next and function() self:page(1) end, arrows)
    ) }
end

function App:markKey(number)
    local s = self.state
    return table.concat({ s.version, s.code, s.chapter, number }, ":")
end

function App:verseActions(first, last)
    local s, key = self.state, self:markKey(first)
    local mark = self.marks[key] or {
        version = s.version, code = s.code, chapter = s.chapter, first = first, last = last,
    }
    local dialog
    local function toggle(field)
        mark[field] = not mark[field] or nil
        self.marks[key] = (mark.bookmark or mark.underline) and mark or nil
        G_reader_settings:saveSetting("biblia_marks", self.marks)
        G_reader_settings:flush()
        UIManager:close(dialog)
        self:render()
    end
    local label = first == last and first or first .. "–" .. last
    dialog = ButtonDialog:new{
        modal = true, title = self:reference(label),
        buttons = {
            { { text = mark.bookmark and "Quitar marcador" or "Guardar marcador", callback = function() toggle("bookmark") end } },
            { { text = mark.underline and "Quitar subrayado" or "Subrayar", callback = function() toggle("underline") end } },
        },
    }
    UIManager:show(dialog)
end

function App:openMarks()
    local ordered = {}
    for _, mark in pairs(self.marks) do ordered[#ordered + 1] = mark end
    if #ordered == 0 then
        UIManager:show(InfoMessage:new{ modal = true, text = "Mantén pulsado el número de un versículo para marcarlo o subrayarlo." })
        return
    end
    table.sort(ordered, function(a, b)
        if a.code ~= b.code then return self.corpus.indexes[a.code] < self.corpus.indexes[b.code] end
        if a.chapter ~= b.chapter then return a.chapter < b.chapter end
        if a.first ~= b.first then return a.first < b.first end
        return a.version < b.version
    end)
    local items = {}
    for _, mark in ipairs(ordered) do
        local reference = self.corpus:getBook(mark.code).name .. " " .. mark.chapter .. ":" .. mark.first
        if mark.last ~= mark.first then reference = reference .. "–" .. mark.last end
        items[#items + 1] = {
            text = reference .. " · " .. mark.version .. (mark.bookmark and "  ★" or ""),
            callback = function() self:jumpTo(mark.code, mark.chapter, mark.first, mark.version) end,
        }
    end
    local menu
    menu = Menu:new{
        title = "Versículos guardados", width = self.full_w, height = self.full_h,
        modal = true, is_popout = false, item_table = items,
        close_callback = function() UIManager:close(menu) end,
    }
    UIManager:show(menu)
end

function App:verseRow(chapter, number, max_h, anchor)
    local number_w, gap = px(chapter.uses_ranges and 54 or 42), px(9)
    local text_w = self.w - number_w - gap
    local value = textValue(chapter.rows[number])
    local mark = self.marks[self:markKey(number)]
    local underline_h = mark and mark.underline and math.max(3, px(4)) or 0
    if max_h then max_h = max_h - underline_h end
    local content = self:label(value, self.state.font, false, text_w, SERIF)
    if max_h and content:getSize().h > max_h then
        content:free(true)
        content = ScrollText:new{
            text = value, width = text_w, height = max_h,
            face = Font:getFace(SERIF, self.state.font), lang = "es", scroll_by_pan = false,
        }
    end
    if underline_h > 0 then
        content = Vertical:new{ align = "left", content, spacer(underline_h - 2), Line:new{
            dimen = Geom:new{ w = text_w, h = 2 }, background = Blitbuffer.COLOR_GRAY_7,
        } }
    end
    return Horizontal:new{ align = "top",
        self:button(Corpus.verseLabel(chapter, number), number_w, function()
            self.comparison = anchor or number
            self:go("compare")
        end, { height = 40, size = 15, padding = 0, borderless = true, selected = mark and mark.bookmark,
            hold = function() self:verseActions(number, chapter.ends[number]) end }),
        spacer(0, gap), content,
    }
end

function App:readScreen()
    local s = self.state
    local chapters = self.corpus:chapters(s.code, s.version)
    local chapter = chapters and chapters[s.chapter]
    if not chapter then
        return self:screen(self:readHeader(), self:label("No se pudo abrir este capítulo.", 21))
    end
    local start = chapter.index[s.verse]
    local header = self:readHeader(not start)
    if not start then
        start = #chapter.order
        for i, number in ipairs(chapter.order) do
            if number > s.verse then start = i; break end
        end
    end
    self.read_start = start
    local base_footer = self:readFooter(chapter.order[start], chapter.ends[chapter.order[start]])
    local gap = px(11)
    self.read_budget = math.max(px(60), self.h - header:getSize().h - base_footer:getSize().h - px(5))
    base_footer:free()
    local body, used, last = Vertical:new{ align = "left" }, 0, start
    for i = start, #chapter.order do
        local number = chapter.order[i]
        local row = self:verseRow(chapter, number, i == start and self.read_budget or nil,
            chapter.index[s.verse] == i and s.verse or nil)
        local height = row:getSize().h
        if i > start and used + gap + height > self.read_budget then
            row:free()
            break
        end
        if i > start then body[#body + 1] = spacer(gap) end
        body[#body + 1] = row
        used, last = used + (i > start and gap or 0) + height, i
    end
    self.next_index = last + 1
    self.has_previous = start > 1 or s.chapter > 1 or self.corpus.indexes[s.code] > 1
    self.has_next = self.next_index <= #chapter.order or s.chapter < #chapters or self.corpus.indexes[s.code] < #self.corpus.books
    return self:screen(header, body, self:readFooter(chapter.order[start], chapter.ends[chapter.order[last]]))
end

function App:page(step)
    local s = self.state
    local function turnTo(code, chapter, verse)
        local history = self.page_history[-step]
        if #history == 128 then table.remove(history, 1) end
        history[#history + 1] = { code = s.code, chapter = s.chapter, verse = s.verse }
        return self:readAt(code, chapter, verse, nil, true)
    end
    local last = table.remove(self.page_history[step])
    if last then return turnTo(last.code, last.chapter, last.verse) end
    if (step == 1 and not self.has_next) or (step == -1 and not self.has_previous) then return false end
    local chapters = self.corpus:chapters(s.code, s.version)
    local chapter = chapters and chapters[s.chapter]
    if not chapter then return false end
    local start = self.read_start or 1
    if step > 0 and chapter.order[self.next_index] then
        return turnTo(s.code, s.chapter, chapter.order[self.next_index])
    end
    local code, number, end_index = s.code, s.chapter, start - 1
    if step > 0 or end_index == 0 then
        code, number = self.corpus:neighbor(s.code, s.chapter, step, s.version)
        if not code then return false end
        local destination = self.corpus:chapters(code, s.version)
        chapter = destination and destination[number]
        if not chapter then return false end
        if step > 0 then return turnTo(code, number, chapter.order[1]) end
        end_index = #chapter.order
    end
    local index, used, gap = end_index, 0, px(11)
    for i = end_index, 1, -1 do
        local row = self:verseRow(chapter, chapter.order[i])
        local height = row:getSize().h
        row:free()
        if i < end_index and used + gap + height > self.read_budget then break end
        index, used = i, used + (i < end_index and gap or 0) + height
    end
    return turnTo(code, number, chapter.order[index])
end

function App:openBooks()
    self.book_testament = self.corpus:getBook(self.state.code).testament
    self.pick_pages = {}
    self:go("books")
end

function App:pickBook(book)
    if book.code == self.state.code then return self:go("read") end
    local chapters = self.corpus:chapters(book.code, self.state.version)
    local first = chapters and chapters[1]
    if first then return self:jumpTo(book.code, 1, first.order[1]) end
end

function App:openChapters()
    self.pick_pages = {}
    self.pick_code = self.state.code
    self:go("chapters")
end

function App:pickChapter(chapter)
    self.pick_chapter = chapter
    self.pick_pages.verses = nil
    self:go("verses")
end

function App:picker()
    local header, top, columns, items = nil, nil, 5, {}
    local books = self.mode == "books"
    local cell_style = { borderless = true, height = books and 37 or 43, size = books and 15 or 16 }
    local measure = self:button("1", px(60), nil, cell_style)
    local cell_h, gap = measure:getSize().h, px(books and 5 or 8)
    measure:free()
    if books then
        columns = self.w >= px(395) and 3 or 2
        header = self:header("LIBROS")
        top = self:actionRow({
            { "Antiguo Testamento", function() self.book_testament, self.pick_pages.books = 1, nil; self:render() end,
                { selected = self.book_testament == 1, borderless = true, size = 15 } },
            { "Nuevo Testamento", function() self.book_testament, self.pick_pages.books = 2, nil; self:render() end,
                { selected = self.book_testament == 2, borderless = true, size = 15 } },
        })
        for _, book in ipairs(self.corpus.books) do
            if book.testament == self.book_testament then
                items[#items + 1] = { book.name, function() self:pickBook(book) end, book.code == self.state.code }
            end
        end
    else
        local book = self.corpus:getBook(self.pick_code)
        local chapters = self.corpus:chapters(book.code, self.state.version)
        if self.mode == "chapters" then
            header = self:header("IR A PASAJE", book.name, "Elige un capítulo")
            for c = 1, #(chapters or {}) do
                items[#items + 1] = { tostring(c), function() self:pickChapter(c) end, c == self.state.chapter }
            end
        else
            header = self:header("IR A PASAJE", book.name .. " " .. self.pick_chapter, "Elige un versículo")
            local chapter = chapters and chapters[self.pick_chapter]
            for _, v in ipairs(chapter and chapter.order or {}) do
                local selected = self.state.chapter == self.pick_chapter and chapter.index[self.state.verse] == chapter.index[v]
                items[#items + 1] = { Corpus.verseLabel(chapter, v), function() self:jumpTo(book.code, self.pick_chapter, v) end,
                    selected }
            end
        end
    end
    local room = self.h - header:getSize().h - (top and top:getSize().h + gap or 0)
    local max_rows = math.floor(room / (cell_h + gap))
    if #items > columns * max_rows then
        max_rows = math.floor((room - px(60)) / (cell_h + gap))
    end
    local per_page = columns * math.max(1, max_rows)
    local page_count = math.max(1, math.ceil(#items / per_page))
    local current = self.pick_pages[self.mode]
    if not current then
        current = 1
        for i, item in ipairs(items) do
            if item[3] then current = math.ceil(i / per_page); break end
        end
    end
    current = math.max(1, math.min(current, page_count))
    self.pick_pages[self.mode] = current
    local body = Vertical:new{ align = "left" }
    if top then body[#body + 1] = top; body[#body + 1] = spacer(gap) end
    local cell_w = math.floor((self.w - gap * (columns - 1)) / columns)
    for i = (current - 1) * per_page + 1, math.min(#items, current * per_page), columns do
        local row = Horizontal:new{ align = "top" }
        for col = 0, columns - 1 do
            if col > 0 then row[#row + 1] = spacer(0, gap) end
            local item = items[i + col]
            if not item then break end
            row[#row + 1] = self:button(item[1], cell_w, item[2], {
                borderless = true, height = cell_style.height, size = cell_style.size, selected = item[3],
            })
        end
        body[#body + 1] = row
        body[#body + 1] = self:line()
        body[#body + 1] = spacer(gap - math.max(1, px(1)))
    end
    local footer
    if page_count > 1 then
        local width = math.floor(self.w / 3)
        footer = self:row(
            self:button("‹ Anterior", width, current > 1 and function() self.pick_pages[self.mode] = current - 1; self:render() end or nil),
            self:label(current .. " / " .. page_count, 15, false, self.w - width * 2, nil, nil, "center"),
            self:button("Siguiente ›", width, current < page_count and function() self.pick_pages[self.mode] = current + 1; self:render() end or nil)
        )
    end
    return self:screen(header, body, footer)
end

function App:askSearch()
    local dialog
    local function run()
        local query = dialog:getInputText():gsub("^%s+", ""):gsub("%s+$", "")
        if query == "" then return end
        UIManager:close(dialog)
        self.search = self.search or Search.open(self.search_path)
        if not self.search then
            UIManager:show(InfoMessage:new{ modal = true, text = "Faltan los datos de búsqueda del plugin." })
            return
        end
        self.search_query, self.search_results = query, self.search:find(query, 8)
        self:go("search")
    end
    dialog = InputDialog:new{
        modal = true, title = "Buscar en la Biblia", input = self.search_query or "",
        input_hint = "Un tema, una frase o cómo te sientes",
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Buscar", is_enter_default = true, callback = run },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Text of verses first..last in the reading edition, for result previews.
function App:passageText(code, chapter, first, last)
    local chapters = self.corpus:chapters(code, self.state.version)
    local rows, parts = chapters and chapters[chapter], {}
    for verse = first, last do
        local text, start = Corpus.row(rows, verse)
        if text and start == verse and text ~= "" then parts[#parts + 1] = text end
    end
    return table.concat(parts, " ")
end

function App:searchScreen()
    local header = self:header("BUSCAR")
    header[#header + 1] = self:button("«" .. self.search_query .. "»  ✎", self.w,
        function() self:askSearch() end, { borderless = true, align = "left", padding = 0, size = 18 })
    header[#header + 1] = spacer(px(10))
    local body, used, half = Vertical:new{ align = "left" }, 0, px(7)
    local separator = 2 * half + math.max(1, px(1))
    local room = self.h - header:getSize().h
    for i, item in ipairs(self.search_results) do
        local book = self.corpus.books[item.book]
        item.text = item.text or self:passageText(book.code, item.chapter, item.first, item.last)
        local block = Tappable:new{
            callback = function() self:jumpTo(book.code, item.chapter, item.first) end,
            Vertical:new{ align = "left",
                self:label(book.name .. " " .. item.chapter .. ":" .. item.first
                    .. (item.last > item.first and "–" .. item.last or ""), 18, true),
                spacer(px(3)),
                Text:new{
                    text = textValue(item.text), face = Font:getFace(SERIF, 17), width = self.w,
                    height = px(64), height_adjust = true, height_overflow_show_ellipsis = true,
                    fgcolor = Blitbuffer.COLOR_GRAY_3, lang = "es", auto_para_direction = false,
                },
            },
        }
        local height = block:getSize().h + (i > 1 and separator or 0)
        if used + height > room then
            block:free()
            break
        end
        if i > 1 then
            body[#body + 1] = spacer(half)
            body[#body + 1] = self:line()
            body[#body + 1] = spacer(half)
        end
        body[#body + 1] = block
        used = used + height
    end
    return self:screen(header, body)
end

function App:comparisonVersion()
    local current = self.state.version
    if self.compare_version and self.compare_version ~= current then return self.compare_version end
    return current == "RV1909" and (self.corpus.names.VBL and "VBL" or self.corpus.versions[2]) or "RV1909"
end

function App:compareScreen()
    local s, verse, alternate = self.state, self.comparison, self:comparisonVersion()
    local header = self:header("COMPARA", self:reference(verse))
    header[#header + 1] = self:button("Comparar con " .. alternate .. "  ▾", self.w,
        function() self:go("compare_versions") end, { borderless = true, align = "left", padding = 0 })
    header[#header + 1] = spacer(px(8))
    local body, values, actions = Vertical:new{ align = "left" }, {}, {}
    for i, version in ipairs({ s.version, alternate }) do
        local chapters = self.corpus:chapters(s.code, version)
        local chapter = chapters and chapters[s.chapter]
        local text, first, last = Corpus.row(chapter, verse)
        local value = textValue(text)
        local name = self.corpus.names[version]
        if first and first ~= last then name = name .. " · " .. first .. "–" .. last end
        values[i] = name .. "\n" .. value
        actions[i] = { "Seguir en " .. version,
            first and function() self:readAt(s.code, s.chapter, verse, version) end or nil }
        if i > 1 then
            body[#body + 1] = spacer(px(16))
            body[#body + 1] = self:line()
            body[#body + 1] = spacer(px(14))
        end
        body[#body + 1] = self:label(name, 16, true)
        body[#body + 1] = spacer(px(5))
        body[#body + 1] = self:label(value, s.font, false, self.w, SERIF)
    end
    local footer = self:actionRow(actions)
    local room = self.h - header:getSize().h - footer:getSize().h - px(10)
    if body:getSize().h > room then
        body:free()
        body = ScrollText:new{ text = table.concat(values, "\n\n"), width = self.w,
            height = math.max(px(60), room), face = Font:getFace(SERIF, s.font), lang = "es" }
    end
    return self:screen(header, body, footer)
end

function App:versionsScreen()
    local s = self.state
    local for_comparison = self.mode == "compare_versions"
    local selected = for_comparison and self:comparisonVersion() or s.version
    local header = self:header("BIBLIA", for_comparison and "Comparar con…" or "Traducción")
    local body = Vertical:new{ align = "left" }
    for _, version in ipairs(self.corpus.versions) do
        if not for_comparison or version ~= s.version then
            body[#body + 1] = self:button(self.corpus.names[version] .. (version == selected and "  ✓" or ""),
                self.w, function()
                    if for_comparison then
                        self.compare_version = version
                        self:save()
                        return self:go("compare")
                    end
                    return self:readAt(s.code, s.chapter, s.verse, version)
                end, { selected = version == selected, borderless = true, height = 49, align = "left", padding = 11 })
            body[#body + 1] = self:line()
            body[#body + 1] = spacer(px(4))
        end
    end
    return self:screen(header, body)
end

function App:settingsScreen()
    local s = self.state
    local function sizeBy(delta)
        s.font = math.max(MIN_FONT, math.min(MAX_FONT, s.font + delta))
        self:resetPageHistory()
        self:save()
        self:render()
    end
    local header = self:header("BIBLIA", "Tamaño de letra")
    local body = Vertical:new{ align = "left",
        self:actionRow({
            { "A−", s.font > MIN_FONT and function() sizeBy(-2) end or nil },
            { "A+", s.font < MAX_FONT and function() sizeBy(2) end or nil },
        }),
        spacer(px(16)),
        self:label("En el principio era el Verbo, y el Verbo era con Dios, y el Verbo era Dios.", s.font, false, self.w, SERIF),
        spacer(px(20)), self:label("Toca el nombre del libro o el número del capítulo para ir a otro pasaje. "
            .. "Izquierda para retroceder, derecha para avanzar: desliza o toca el borde. "
            .. "Toca el número de un versículo para comparar; mantenlo pulsado para marcarlo."
            .. (self.can_search and " Toca la lupa para buscar un tema, una frase o cómo te sientes." or ""),
            16, false, self.w, nil, Blitbuffer.COLOR_GRAY_5),
        spacer(px(16)), self:button("Versículos guardados", self.w, function() self:openMarks() end),
        spacer(px(8)), self:button("Atajo en esquina: " .. (G_reader_settings:isFalse("biblia_corner_shortcut") and "No" or "Sí"), self.w,
            function() G_reader_settings:flipNilOrTrue("biblia_corner_shortcut"); self:render() end),
    }
    if Device:supportsScreensaver() then
        body[#body + 1] = spacer(px(8))
        body[#body + 1] = self:button("Tarjeta al suspender: " .. (G_reader_settings:isFalse(Sleep.setting) and "No" or "Sí"), self.w,
            function() G_reader_settings:flipNilOrTrue(Sleep.setting); self:render() end)
    end
    body[#body + 1] = spacer(px(8))
    body[#body + 1] = self:button("Ediciones y créditos", self.w, function() self:go("credits") end)
    return self:screen(header, body)
end

function App:creditsScreen()
    local header = self:header("BIBLIA", "Ediciones y créditos")
    return self:screen(header, ScrollText:new{
        text = self.corpus:credits(),
        face = Font:getFace("cfont", 19), width = self.w, height = self.h - header:getSize().h, lang = "es",
    })
end

function App:render()
    self.full_w, self.full_h = Screen:getWidth(), Screen:getHeight()
    self.margin_x, self.margin_y = px(19), px(8)
    self.w = self.full_w - self.margin_x * 2
    self.h = self.full_h - self.margin_y * 2
    self.dimen = Geom:new{ x = 0, y = 0, w = self.full_w, h = self.full_h }
    self:clear()
    if self.mode == "read" then self[1] = self:readScreen()
    elseif self.mode == "compare" then self[1] = self:compareScreen()
    elseif self.mode == "versions" or self.mode == "compare_versions" then self[1] = self:versionsScreen()
    elseif self.mode == "settings" then self[1] = self:settingsScreen()
    elseif self.mode == "credits" then self[1] = self:creditsScreen()
    elseif self.mode == "search" then self[1] = self:searchScreen()
    else self[1] = self:picker() end
    UIManager:setDirty(self, "ui", self.dimen)
end

return App
