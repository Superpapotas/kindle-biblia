-- Offline meaning search over BES passages: supports P1 models BIBP1V01,
-- BIBP1V02 (trigrams, negation, 3-ch gate), BIBP1V03 (Hopfield, Peak-Max,
-- SwiGLU, Aspect-Split, fixed Alpha-QE), and BIBP1V04 "Soberano" (zero-collision
-- partitioned lexical/char hash space, balanced dual-family pooling, 4-ch
-- unbiased adaptive gate able to turn any channel off to 0.00, and aspect-aware
-- gated Alpha-QE), plus BM25 over BES+RV1909 and 1-hop OpenBible.info TSK.
-- Plain LuaJIT, no KOReader dependency, so tests can run it directly.
local bit = require("bit")
local ffi = require("ffi")

local Search = {}
Search.__index = Search

local TOPIC_MIN, TOPIC_WEIGHT = 0.25, 0.12
local LEXICAL_WEIGHT, LEXICAL_DEPTH = 0.16, 40
local GRAPH_WEIGHT, GRAPH_SOURCES = 0.06, 3
local TWO32 = 4294967296
local NEG_WORDS = { no = true, ni = true, sin = true, nunca = true, jamas = true, nada = true, tampoco = true }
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

local function sigmoid(x)
    if x > 30 then return 1 elseif x < -30 then return 0 end
    return 1 / (1 + math.exp(-x))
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

function Search.features(words, buckets, v2)
    local ids = {}
    local function add(s)
        if #ids < 2048 then ids[#ids + 1] = fnv(s) % buckets end
    end
    for i, word in ipairs(words) do
        add("w:" .. word)
        if words[i + 1] then
            add("b:" .. word .. "_" .. words[i + 1])
            if v2 and words[i + 2] then add("t:" .. word .. "_" .. words[i + 1] .. "_" .. words[i + 2]) end
        end
        if v2 and NEG_WORDS[word] then
            if words[i + 1] then add("neg:" .. word .. "_" .. words[i + 1]) end
            if words[i + 2] then add("neg:" .. word .. "_" .. words[i + 2]) end
        end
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

function Search.features_v4(words, b_lex, b_char)
    local lex_ids, char_ids = {}, {}
    local function add_lex(s)
        if #lex_ids < 512 then lex_ids[#lex_ids + 1] = fnv(s) % b_lex end
    end
    for i, word in ipairs(words) do
        add_lex("w:" .. word)
        if words[i + 1] then
            add_lex("b:" .. word .. "_" .. words[i + 1])
            if words[i + 2] then add_lex("t:" .. word .. "_" .. words[i + 1] .. "_" .. words[i + 2]) end
        end
        if NEG_WORDS[word] then
            if words[i + 1] then add_lex("neg:" .. word .. "_" .. words[i + 1]) end
            if words[i + 2] then add_lex("neg:" .. word .. "_" .. words[i + 2]) end
        end
        if #word >= 3 and #char_ids < 1536 then
            local padded = "<" .. word .. ">"
            for g = 3, 5 do
                for j = 1, #padded - g + 1 do
                    if #char_ids < 1536 then char_ids[#char_ids + 1] = b_lex + (fnv("c:" .. padded:sub(j, j + g - 1)) % b_char) end
                end
            end
        end
    end
    if #lex_ids == 0 then lex_ids[1] = 0 end
    return lex_ids, char_ids
end

function Search.open(path)
    local model, lexicon, graph = readAll(path .. "/modelo.bin"), readAll(path .. "/lexico.bin"), readAll(path .. "/grafo.bin")
    if not (model and lexicon and graph) or lexicon:sub(1, 9) ~= "BIBLEX01\n" then return nil end
    local magic = model:sub(1, 8)
    local ver = ({ BIBP1V01 = 1, BIBP1V02 = 2, BIBP1V03 = 3, BIBP1V04 = 4 })[magic]
    if not ver then return nil end
    local h = ffi.cast("const uint32_t *", ffi.cast("const char *", model) + 8)
    local self = setmetatable({
        model = model, lexicon = lexicon, graph_data = graph, ver = ver,
        buckets = h[0], dim = h[1], hidden = h[2], topics = h[3], count = h[4], links = h[5],
        extra = ver >= 3 and h[9] or 0,
        b_lex = ver == 4 and h[10] or h[0],
    }, Search)
    self.b_char = self.buckets - self.b_lex
    local base, offset = ffi.cast("const uint8_t *", model), 68
    local function take(ctype, n, size)
        local p = ffi.cast(ctype, base + offset)
        offset = offset + n * size
        return p
    end
    local function align() offset = bit.band(offset + 3, bit.bnot(3)) end
    local B, D, H, T, P, E = self.buckets, self.dim, self.hidden, self.topics, self.count, self.extra
    self.emb = take("const int8_t *", B * D, 1); align()
    self.scale = take("const float *", B, 4)
    self.salience = take("const float *", B, 4)
    if ver >= 3 then
        self.att_w = take("const float *", D * D, 4)
        if ver == 4 then self.char_g = take("const float *", D, 4) end
        self.peak_g = take("const float *", D, 4)
        self.wg = take("const float *", H * D, 4)
        self.bg = take("const float *", H, 4)
        self.wv = take("const float *", H * D, 4)
        self.bv = take("const float *", H, 4)
        self.wo = take("const float *", D * H, 4)
        self.bo = take("const float *", D, 4)
    else
        self.w1 = take("const float *", H * D, 4)
        self.b1 = take("const float *", H, 4)
        self.w2 = take("const float *", D * H, 4)
        self.b2 = take("const float *", D, 4)
    end
    self.topic_w = take("const float *", T * D, 4)
    self.topic_b = take("const float *", T, 4)
    if ver == 4 then
        self.gate_w = take("const float *", 4 * D, 4)
        self.gate_b = take("const float *", 4, 4)
    elseif ver >= 2 then
        self.gate_w = take("const float *", 3 * D, 4)
        self.gate_b = take("const float *", 3, 4)
    end
    if ver == 3 then self.qe = take("const float *", 2, 4) end
    self.passages = take("const int8_t *", P * D, 1); align()
    if ver >= 3 then
        self.extra_pass = take("const int8_t *", E * D, 1); align()
        self.extra_parent = take("const uint16_t *", E, 2); align()
    end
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
    self.win_extra = ffi.new("int32_t[?]", P)
    return self
end

function Search:swiglu_project(pooled)
    local D, H = self.dim, self.hidden
    local hidden = ffi.new("float[?]", H)
    for i = 0, H - 1 do
        local ag, av = self.bg[i], self.bv[i]
        local rg, rv = self.wg + i * D, self.wv + i * D
        for d = 0, D - 1 do
            local pd = pooled[d]
            ag = ag + rg[d] * pd
            av = av + rv[d] * pd
        end
        hidden[i] = (ag * sigmoid(ag)) * av
    end
    local query, norm = ffi.new("float[?]", D), 1e-12
    for d = 0, D - 1 do
        local acc, row = pooled[d] + self.bo[d], self.wo + d * H
        for i = 0, H - 1 do acc = acc + row[i] * hidden[i] end
        query[d], norm = acc, norm + acc * acc
    end
    norm = 1 / math.sqrt(norm)
    for d = 0, D - 1 do query[d] = query[d] * norm end
    return query
end

function Search:hopfield_pool(fids)
    local D = self.dim
    local pooled, weight = ffi.new("float[?]", D), 1e-6
    for _, id in ipairs(fids) do
        local w = self.salience[id]
        local s, row = self.scale[id] / 127 * w, self.emb + id * D
        for d = 0, D - 1 do pooled[d] = pooled[d] + row[d] * s end
        weight = weight + w
    end
    local q0n = 1e-12
    for d = 0, D - 1 do
        pooled[d] = pooled[d] / weight
        q0n = q0n + pooled[d] * pooled[d]
    end
    q0n = 1 / math.sqrt(q0n)
    local q0 = ffi.new("float[?]", D)
    for d = 0, D - 1 do q0[d] = pooled[d] * q0n end

    local k_ctx = ffi.new("float[?]", D)
    for d = 0, D - 1 do
        local acc, row = 0, self.att_w + d * D
        for j = 0, D - 1 do acc = acc + row[j] * q0[j] end
        k_ctx[d] = acc
    end
    local n_f = #fids
    local logits, max_l = ffi.new("float[?]", n_f), -1e9
    local p_max = ffi.new("float[?]", D)
    for d = 0, D - 1 do p_max[d] = -1e9 end
    for idx = 1, n_f do
        local id = fids[idx]
        local sc, row = self.scale[id] / 127, self.emb + id * D
        local dot = 0
        for d = 0, D - 1 do
            local v = row[d] * sc
            dot = dot + v * k_ctx[d]
            if v > p_max[d] then p_max[d] = v end
        end
        local l = math.log(self.salience[id]) + dot
        logits[idx - 1] = l
        if l > max_l then max_l = l end
    end
    local sum_e = 1e-9
    for d = 0, D - 1 do pooled[d] = 0 end
    for idx = 1, n_f do
        local dl = logits[idx - 1] - max_l
        local a = dl > -30 and math.exp(dl) or 0
        sum_e = sum_e + a
        local id = fids[idx]
        local sc, row = self.scale[id] / 127 * a, self.emb + id * D
        for d = 0, D - 1 do pooled[d] = pooled[d] + row[d] * sc end
    end
    for d = 0, D - 1 do pooled[d] = pooled[d] / sum_e end
    return pooled, p_max
end

function Search:encode(words)
    local D, H = self.dim, self.hidden
    if self.ver == 4 then
        local lex_ids, char_ids = Search.features_v4(words, self.b_lex, self.b_char)
        local pooled, p_max = self:hopfield_pool(lex_ids)
        if #char_ids > 0 then
            local p_char, cw = ffi.new("float[?]", D), 1e-6
            for _, id in ipairs(char_ids) do
                local w = self.salience[id]
                local s, row = self.scale[id] / 127 * w, self.emb + id * D
                for d = 0, D - 1 do p_char[d] = p_char[d] + row[d] * s end
                cw = cw + w
            end
            for d = 0, D - 1 do pooled[d] = pooled[d] + self.char_g[d] * (p_char[d] / cw) + self.peak_g[d] * p_max[d] end
        else
            for d = 0, D - 1 do pooled[d] = pooled[d] + self.peak_g[d] * p_max[d] end
        end
        return self:swiglu_project(pooled)
    end

    local fids = Search.features(words, self.buckets, self.ver >= 2)
    if self.ver == 3 then
        local pooled, p_max = self:hopfield_pool(fids)
        for d = 0, D - 1 do pooled[d] = pooled[d] + self.peak_g[d] * p_max[d] end
        return self:swiglu_project(pooled)
    end

    -- BIBP1V01 / BIBP1V02: Salience average + Residual ReLU MLP
    local pooled, weight = ffi.new("float[?]", D), 1e-6
    for _, id in ipairs(fids) do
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
    return ranked, scores
end

-- Best n model rows (0-based) for a query.
function Search:rank(text, n)
    local words = Search.words(text)
    if #words == 0 then return {} end
    local D, T, P = self.dim, self.topics, self.count
    local query, scores, boost = self:encode(words), self.scores, self.boost

    local w_lex, w_top, w_grp, w_qe, qe_alpha = LEXICAL_WEIGHT, TOPIC_WEIGHT, GRAPH_WEIGHT, 0, 0.45
    if self.ver == 4 then
        local g = {}
        for c = 0, 3 do
            local acc, row = self.gate_b[c], self.gate_w + c * D
            for d = 0, D - 1 do acc = acc + row[d] * query[d] end
            g[c + 1] = sigmoid(acc)
        end
        w_lex, w_top, w_grp, w_qe = 0.45 * g[1], 0.24 * g[2], 0.12 * g[3], 0.35 * g[4]
    elseif self.ver >= 2 then
        local g = {}
        for c = 0, 2 do
            local acc, row = self.gate_b[c], self.gate_w + c * D
            for d = 0, D - 1 do acc = acc + row[d] * query[d] end
            g[c + 1] = sigmoid(acc)
        end
        w_lex, w_top, w_grp = 0.06 + 0.50 * g[1], 0.02 + 0.22 * g[2], 0.02 + 0.10 * g[3]
        if self.ver == 3 then qe_alpha, w_qe = self.qe[0], self.qe[1] end
    end

    for r = 0, P - 1 do
        local row, dot = self.passages + r * D, 0
        for d = 0, D - 1 do dot = dot + query[d] * row[d] end
        scores[r] = dot / 127
        self.win_extra[r] = -1
    end
    if self.ver >= 3 and self.extra > 0 then
        for a = 0, self.extra - 1 do
            local row, dot = self.extra_pass + a * D, 0
            for d = 0, D - 1 do dot = dot + query[d] * row[d] end
            local s, par = dot / 127, self.extra_parent[a]
            if s > scores[par] then scores[par], self.win_extra[par] = s, a end
        end
    end

    if w_top > 1e-4 then
        ffi.fill(boost, P * 4)
        local probability = {}
        for t = 0, T - 1 do
            local logit, row = self.topic_b[t], self.topic_w + t * D
            for d = 0, D - 1 do logit = logit + row[d] * query[d] end
            probability[t] = sigmoid(logit)
        end
        for i = 0, self.links - 1 do
            local pr, row = probability[self.topic_links[2 * i]], self.topic_links[2 * i + 1]
            if pr and pr >= TOPIC_MIN and row < P and w_top * pr > boost[row] then boost[row] = w_top * pr end
        end
        for r = 0, P - 1 do scores[r] = scores[r] + boost[r] end
    end

    local sources = best(scores, P, GRAPH_SOURCES)
    local dense = {}
    for i, r in ipairs(sources) do dense[i] = scores[r] end

    if w_lex > 1e-4 then
        local lex_rows, lex_scores = self:lexical(words)
        for rank, r in ipairs(lex_rows) do
            if rank > LEXICAL_DEPTH then break end
            if self.ver >= 2 then
                local mag = math.min(1, lex_scores[r] / 360)
                scores[r] = scores[r] + w_lex * (0.65 * 40 / (40 + rank) + 0.35 * mag)
            else
                scores[r] = scores[r] + w_lex * 40 / (40 + rank)
            end
        end
    end

    if w_grp > 1e-4 then
        for rank, r in ipairs(sources) do
            if dense[rank] > 0 then
                for k = 0, 4 do
                    local target = self.graph[r * 5 + k]
                    if target >= 0 then scores[target] = scores[target] + w_grp * dense[rank] / rank end
                end
            end
        end
    end

    if self.ver >= 3 and qe_alpha > 0 and w_qe > 0.02 then
        local top64 = best(scores, P, 64)
        local k_seeds = math.min(5, #top64)
        local max_s, ws, wsum = scores[top64[1]], {}, 0
        for k = 1, k_seeds do
            local w = math.exp((scores[top64[k]] - max_s) / 0.08)
            ws[k], wsum = w, wsum + w
        end
        local q_ref, norm = ffi.new("float[?]", D), 1e-12
        for d = 0, D - 1 do q_ref[d] = query[d] end
        for k = 1, k_seeds do
            local r = top64[k]
            local we = (self.ver == 4) and self.win_extra[r] or -1
            local row = we >= 0 and (self.extra_pass + we * D) or (self.passages + r * D)
            local c = qe_alpha * ws[k] / wsum / 127
            for d = 0, D - 1 do q_ref[d] = q_ref[d] + c * row[d] end
        end
        for d = 0, D - 1 do norm = norm + q_ref[d] * q_ref[d] end
        norm = 1 / math.sqrt(norm)
        for d = 0, D - 1 do q_ref[d] = q_ref[d] * norm end
        for _, r in ipairs(top64) do
            local we = (self.ver == 4) and self.win_extra[r] or -1
            local row = we >= 0 and (self.extra_pass + we * D) or (self.passages + r * D)
            local dot = 0
            for d = 0, D - 1 do dot = dot + q_ref[d] * row[d] end
            scores[r] = scores[r] + w_qe * (dot / 127)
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
