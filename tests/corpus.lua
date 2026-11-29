local Corpus = dofile("biblia.koplugin/biblia_corpus.lua")
local corpus = assert(Corpus.open("biblia.koplugin/data"))
assert(table.concat(corpus.versions, " ") == "RV1909 ONBV VBL PDDPT BES", "Unexpected public edition list")
assert(#corpus.books == 66)

for _, version in ipairs(corpus.versions) do
    local chapter_count, range_count = 0, 0
    for _, book in ipairs(corpus.books) do
        local chapters = assert(corpus:chapters(book.code, version), book.code .. ": " .. version)
        for _, chapter in ipairs(chapters) do
            chapter_count = chapter_count + 1
            assert(#chapter.order > 0)
            local previous = 0
            for _, first in ipairs(chapter.order) do
                local last = chapter.ends[first]
                assert(first > previous and last >= first, "Overlapping or invalid range")
                if last > first then range_count = range_count + 1 end
                for number = first, last do
                    local text, start, stop = Corpus.row(chapter, number)
                    assert(type(text) == "string" and start == first and stop == last)
                end
                previous = last
            end
        end
    end
    assert(chapter_count == 1189, version .. ": incorrect chapter count")
    if version == "ONBV" or version == "PDDPT" then assert(range_count > 0) end
    assert(Corpus.row(corpus:chapters("JOH", version)[3], 16))
end

assert(corpus:neighbor("MAL", 4, 1, "BES") == "MAT")
assert(corpus:neighbor("REV", 22, 1, "BES") == nil)
print("Corpus OK: 5 editions, 66 books and 1189 chapters per edition.")
