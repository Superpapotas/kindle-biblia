package.path = "biblia.koplugin/?.lua;" .. package.path
local Search = require("biblia_search")
local search = assert(Search.open("biblia.koplugin/data/busqueda"), "Missing or invalid search data")

-- Book index (books.tsv order), chapter and first verse of the best result.
local function first(query)
    local result = assert(search:find(query, 8)[1], query)
    return result.book .. " " .. result.chapter .. ":" .. result.first
end

-- Hashing must match the trained model bit for bit.
assert(table.concat(Search.words("¿Qué PASA después?  Ñandú"), " ") == "que pasa despues nandu")
assert(Search.features({ "fe" }, 24576)[1] == 11769, "FNV-1a hash changed")
local lex4, char4 = Search.features_v4({ "no", "temas" }, 32768, 16384)
assert(#lex4 >= 4 and #char4 >= 1, "v4 dual features")
for _, id in ipairs(lex4) do assert(id >= 0 and id < 32768, "lex partition") end
for _, id in ipairs(char4) do assert(id >= 32768 and id < 49152, "char partition") end

assert(first("tengo miedo de morir y me siento muy ansioso") == "19 23:3", "meaning")
assert(first("tengo miedo al futuro y no puedo dormir") == "40 6:31", "emotional")
assert(first("ese versículo del valle de sombra de muerte") == "19 23:3", "RV1909 quote")
assert(first("donde aparece Melquisedec") == "58 7:15", "rare name")
assert(first("siento mucha culpa y no puedo perdonarme por mis errores") == "62 1:7", "counterfactual B")
assert(first("no puedo perdonar a un amigo que me traicionó") == "40 18:21", "counterfactual A")
assert(#search:find("¿?", 8) == 0)

local results = search:find("amor", 8)
assert(#results == 8)
for i, a in ipairs(results) do
    for j = i + 1, #results do
        local b = results[j]
        assert(not (a.book == b.book and a.chapter == b.chapter and a.first <= b.last and b.first <= a.last), "overlap")
    end
end
print("Search OK.")
