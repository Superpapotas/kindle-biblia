-- Offline meaning search over BES passages: the P1-v4 model (hashed n-gram
-- embeddings + topic head), a BM25 lexicon over BES and RV1909, and one hop
-- of OpenBible.info cross-references. Plain LuaJIT, no KOReader dependency,
-- so tests can run it directly. Weights match the benchmarked pipeline.
local bit = require("bit")
local ffi = require("ffi")

local Search = {}
Search.__index = Search

local TOPIC_MIN, TOPIC_WEIGHT = 0.25, 0.12
local LEXICAL_WEIGHT, LEXICAL_DEPTH = 0.16, 40
local GRAPH_WEIGHT, GRAPH_SOURCES = 0.06, 3
local TWO32 = 4294967296
local FOLD = { -- second byte of UTF-8 "\195.." Latin-1 letters used in Spanish
    [0xA1] = "a", [0x81] = "a", [0xA0] = "a", [0x80] = "a", [0xA4] = "a", [0x84] = "a",
    [0xA9] = "e", [0x89] = "e", [0xA8] = "e", [0x88] = "e", [0xAB] = "e", [0x8B] = "e",
    [0xAD] = "i", [0x8D] = "i", [0xAC] = "i", [0x8C] = "i", [0xAF] = "i", [0x8F] = "i",
    [0xB3] = "o", [0x93] = "o", [0xB2] = "o", [0x92] = "o", [0xB6] = "o", [0x96] = "o",
    [0xBA] = "u", [0x9A] = "u", [0xB9] = "u", [0x99] = "u", [0xBC] = "u", [0x9C] = "u",
    [0xB1] = "n", [0x91] = "n",
}

local function readAll(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

-- Lowercase, fold accents, keep [a-z0-9]; other characters split words.
function Search.words(text)
    local out, i, n = {}, 1, #text
    while i <= n do
        local c = text:byte(i)
        if c >= 65 and c <= 90 then out[#out + 1] = string.char(c + 32); i = i + 1
        elseif (c >= 97 and c <= 122) or (c >= 48 and c <= 57) then out[#out + 1] = string.char(c); i = i + 1
        elseif c == 0xC3 and i < n then out[#out + 1] = FOLD[text:byte(i + 1)] or " "; i = i + 2
        else
            out[#out + 1] = " "
            i = i + (c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1)
        end
    end
    local words = {}
    for word in table.concat(out):gmatch("%S+") do
        if #words == 128 then break end
        words[#words + 1] = word:sub(1, 63)
    end
    return words
end

local function fnv(s)
    local h = 2166136261
    for i = 1, #s do
        h = bit.bxor(h, s:byte(i)) % TWO32
        -- h * 16777619 mod 2^32, kept exact in doubles: 16777619 = 2^24 + 403.
        h = (bit.lshift(h, 24) % TWO32 + h * 403) % TWO32
    end
    return h
end

function Search.features(words, buckets)
    local ids = {}
    local function add(s)
        if #ids < 2048 then ids[#ids + 1] = fnv(s) % buckets end
    end
    for i, word in ipairs(words) do
        add("w:" .. word)
        if words[i + 1] then add("b:" .. word .. "_" .. words[i + 1]) end
        if #word >= 3 then
            local padded = "<" .. word .. ">"
            for g = 3, 5 do
                for j = 1, #padded - g + 1 do add("c:" .. padded:sub(j, j + g - 1)) end
            end
        end
    end
    if #ids == 0 then ids[1] = 0 end
    return ids
end

function Search.open(path)
    local model, lexicon, graph = readAll(path .. "/modelo.bin"), readAll(path .. "/lexico.bin"), readAll(path .. "/grafo.bin")
    if not (model and lexicon and graph) or model:sub(1, 8) ~= "BIBP1V01" or lexicon:sub(1, 9) ~= "BIBLEX01\n" then
        return nil
    end
    local h = ffi.cast("const uint32_t *", ffi.cast("const char *", model) + 8)
    local self = setmetatable({ model = model, lexicon = lexicon, graph_data = graph,
        buckets = h[0], dim = h[1], hidden = h[2], topics = h[3], count = h[4], links = h[5] }, Search)
    local base, offset = ffi.cast("const uint8_t *", model), 68
    local function take(ctype, n, size)
        local p = ffi.cast(ctype, base + offset)
        offset = offset + n * size
        return p
    end
    local function align() offset = bit.band(offset + 3, bit.bnot(3)) end
    local B, D, H, T, P = self.buckets, self.dim, self.hidden, self.topics, self.count
    self.emb = take("const int8_t *", B * D, 1); align()
    self.scale = take("const float *", B, 4)
    self.salience = take("const float *", B, 4)
    self.w1 = take("const float *", H * D, 4)
    self.b1 = take("const float *", H, 4)
    self.w2 = take("const float *", D * H, 4)
    self.b2 = take("const float *", D, 4)
    self.topic_w = take("const float *", T * D, 4)
    self.topic_b = take("const float *", T, 4)
    self.passages = take("const int8_t *", P * D, 1); align()
    take("const int32_t *", P, 4) -- passage ids equal row + 1
    self.refs = take("const uint8_t *", P, 4)
    self.topic_links = take("const uint16_t *", self.links, 4)
    if offset > #model or #graph ~= P * 10 then return nil end
    self.graph = ffi.cast("const int16_t *", graph)
    local split = lexicon:find("\n\n", 10, true)
    if not split then return nil end
    self.vocab = lexicon:sub(9, split) -- "\nword\tstart\tcount\n..."
    self.postings = ffi.cast("const uint8_t *", lexicon) + split + 1
    self.scores = ffi.new("float[?]", P)
    self.boost = ffi.new("float[?]", P)
    return self
end

function Search:encode(words)
    local D, H = self.dim, self.hidden
    local pooled, weight = ffi.new("float[?]", D), 1e-6
    for _, id in ipairs(Search.features(words, self.buckets)) do
        local w = self.salience[id]
        local s, row = self.scale[id] / 127 * w, self.emb + id * D
        for d = 0, D - 1 do pooled[d] = pooled[d] + row[d] * s end
        weight = weight + w
    end
    for d = 0, D - 1 do pooled[d] = pooled[d] / weight end
    local hidden = ffi.new("float[?]", H)
    for i = 0, H - 1 do
        local acc, row = self.b1[i], self.w1 + i * D
        for d = 0, D - 1 do acc = acc + row[d] * pooled[d] end
        hidden[i] = acc > 0 and acc or 0
    end
    local query, norm = ffi.new("float[?]", D), 1e-12
    for d = 0, D - 1 do
        local acc, row = pooled[d] + self.b2[d], self.w2 + d * H
        for i = 0, H - 1 do acc = acc + row[i] * hidden[i] end
        query[d], norm = acc, norm + acc * acc
    end
    norm = 1 / math.sqrt(norm)
    for d = 0, D - 1 do query[d] = query[d] * norm end
    return query
end

-- Best n rows by score, highest first.
local function best(scores, count, n)
    local rows, values = {}, {}
    for r = 0, count - 1 do
        local v = scores[r]
        if #rows < n or v > values[#rows] then
            local i = math.min(#rows + 1, n)
            while i > 1 and values[i - 1] < v do
                rows[i], values[i] = rows[i - 1], values[i - 1]
                i = i - 1
            end
            rows[i], values[i] = r, v
        end
    end
    return rows
end

function Search:lexical(words)
    local scores, seen = {}, {}
    for _, word in ipairs(words) do
        if #word >= 3 and not seen[word] then
            seen[word] = true
            local _, stop = self.vocab:find("\n" .. word .. "\t", 1, true)
            local start, count
            if stop then start, count = self.vocab:match("^(%d+)\t(%d+)", stop + 1) end
            if start then
                local p, row = self.postings + tonumber(start), 0
                for _ = 1, tonumber(count) do
                    local delta, shift = 0, 0
                    repeat
                        local b = p[0]; p = p + 1
                        delta = delta + bit.lshift(bit.band(b, 0x7F), shift)
                        shift = shift + 7
                    until b < 0x80
                    row = row + delta
                    scores[row] = (scores[row] or 0) + p[0]
                    p = p + 1
                end
            end
        end
    end
    local ranked = {}
    for row in pairs(scores) do ranked[#ranked + 1] = row end
    table.sort(ranked, function(a, b) return scores[a] > scores[b] or (scores[a] == scores[b] and a < b) end)
    return ranked
end

-- Best n model rows (0-based) for a query.
function Search:rank(text, n)
    local words = Search.words(text)
    if #words == 0 then return {} end
    local D, T, P = self.dim, self.topics, self.count
    local query, scores, boost = self:encode(words), self.scores, self.boost
    ffi.fill(boost, P * 4)
    local probability = {}
    for t = 0, T - 1 do
        local logit, row = self.topic_b[t], self.topic_w + t * D
        for d = 0, D - 1 do logit = logit + row[d] * query[d] end
        probability[t] = 1 / (1 + math.exp(-logit))
    end
    for i = 0, self.links - 1 do
        local pr, row = probability[self.topic_links[2 * i]], self.topic_links[2 * i + 1]
        if pr and pr >= TOPIC_MIN and row < P and TOPIC_WEIGHT * pr > boost[row] then boost[row] = TOPIC_WEIGHT * pr end
    end
    for r = 0, P - 1 do
        local row, dot = self.passages + r * D, 0
        for d = 0, D - 1 do dot = dot + query[d] * row[d] end
        scores[r] = dot / 127 + boost[r]
    end
    local sources = best(scores, P, GRAPH_SOURCES)
    local dense = {}
    for i, r in ipairs(sources) do dense[i] = scores[r] end
    for rank, r in ipairs(self:lexical(words)) do
        if rank > LEXICAL_DEPTH then break end
        scores[r] = scores[r] + LEXICAL_WEIGHT * 40 / (40 + rank)
    end
    for rank, r in ipairs(sources) do
        if dense[rank] > 0 then
            for k = 0, 4 do
                local target = self.graph[r * 5 + k]
                if target >= 0 then scores[target] = scores[target] + GRAPH_WEIGHT * dense[rank] / rank end
            end
        end
    end
    return best(scores, P, n)
end

-- Returns { { book = 1-based index, chapter, first, last }, ... }, best first.
-- Overlapping windows from one chapter are shown once.
function Search:find(text, limit)
    local results = {}
    for _, r in ipairs(self:rank(text, limit * 4)) do
        local ref = self.refs + r * 4
        local item = { row = r, book = ref[0] + 1, chapter = ref[1], first = ref[2], last = ref[3] }
        local overlaps = false
        for _, other in ipairs(results) do
            if other.book == item.book and other.chapter == item.chapter
                and item.first <= other.last and other.first <= item.last then overlaps = true; break end
        end
        if not overlaps then results[#results + 1] = item end
        if #results == limit then break end
    end
    return results
end

return Search
