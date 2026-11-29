local Corpus = {}
Corpus.__index = Corpus

function Corpus.open(path)
    local file = io.open(path .. "/books.tsv", "r")
    if not file then return nil end
    local self = setmetatable({ path = path, books = {}, indexes = {}, cache = {}, versions = {}, names = {} }, Corpus)
    for line in file:lines() do
        local code, name = line:match("^([%w]+)\t(.+)$")
        if code then
            local index = #self.books + 1
            self.books[index] = { code = code, name = name, testament = index <= 39 and 1 or 2 }
            self.indexes[code] = index
        end
    end
    file:close()
    if #self.books ~= 66 then return nil end
    file = io.open(path .. "/versions.tsv", "r")
    if not file then return nil end
    for line in file:lines() do
        local code, name = line:match("^([%w]+)\t(.+)$")
        if code and not self.names[code] then
            self.versions[#self.versions + 1] = code
            self.names[code] = name
        end
    end
    file:close()
    if not self.names.RV1909 or #self.versions < 2 then return nil end
    return self
end

function Corpus:credits()
    local file = io.open(self.path .. "/../LICENCIAS.txt", "r")
    if not file then return "Consulta el archivo LICENCIAS.txt del plugin." end
    local text = file:read("*a")
    file:close()
    return text
end

function Corpus.verseLabel(chapter, first)
    local last = chapter.ends[first]
    return first == last and tostring(first) or (first .. "–" .. last)
end

function Corpus.row(chapter, verse)
    local index = chapter and chapter.index[verse]
    if not index then return nil end
    local first = chapter.order[index]
    return chapter.rows[first], first, chapter.ends[first]
end

function Corpus:getBook(code)
    return self.books[self.indexes[code]]
end

function Corpus:chapters(code, version)
    if not (self.indexes[code] and self.names[version]) then return nil end
    if self.code ~= code then
        self.code, self.cache = code, {}
    end
    if self.cache[version] then return self.cache[version] end
    local file = io.open(self.path .. "/" .. version .. "/" .. code .. ".tsv", "r")
    if not file then return nil end
    local chapters = {}
    for line in file:lines() do
        local c, first, last, text = line:match("^(%d+)\t(%d+)\t(%d+)\t(.*)$")
        if c then
            c, first, last = tonumber(c), tonumber(first), tonumber(last)
            local chapter = chapters[c] or { order = {}, rows = {}, index = {}, ends = {} }
            local index = #chapter.order + 1
            chapter.order[index] = first
            chapter.rows[first], chapter.ends[first] = text, last
            if last > first then chapter.uses_ranges = true end
            for verse = first, last do chapter.index[verse] = index end
            chapters[c] = chapter
        end
    end
    file:close()
    self.cache[version] = chapters
    return chapters
end

function Corpus:neighbor(code, chapter, step, version)
    local chapters = self:chapters(code, version)
    if chapters and chapters[chapter + step] then return code, chapter + step end
    local book = self.books[(self.indexes[code] or 0) + step]
    if not book then return nil end
    if step > 0 then return book.code, 1 end
    local previous = self:chapters(book.code, version)
    if previous then return book.code, #previous end
end

return Corpus
