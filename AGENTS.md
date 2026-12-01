# Agent Instructions

## Coding practices

- Make small changes that fix the cause. Follow KISS and YAGNI. Do not add dependencies, settings, or abstractions for possible future features.
- Keep KOReader integration, reading UI, verse data, and the sleep card separate. Keep existing settings keys and preserve reading position across restarts.
- Use KOReader widgets and layouts that are easy to read on a 6-inch e-ink screen. Keep reading and comparison fully offline.
- Keep search weights and text normalization identical to the benchmarked pipeline. Measure on the held-out benchmark before you change them.
- Preserve verse text and published verse ranges. Do not treat a missing verse as a match. Check the license before you add or update an edition.

## Local development

Use LuaJIT for tests and Python 3.10 or later to rebuild the data. No package installation is necessary.

```sh
luajit tests/corpus.lua
luajit tests/search.lua
python3 prepare_plugin_data.py /path/to/source-zips biblia.koplugin/data
python3 prepare_search_data.py /path/to/p1_v8_soberano_19mb.bin /path/to/tsk_graph_top5.npy
```

Get the VPL ZIPs from the sources in `biblia.koplugin/LICENCIAS.txt`. Name them `spaRV1909.zip`, `spaonbv.zip`, `spavbl.zip`, `spapddpt.zip`, and `spabes.zip`. Also get the corresponding `_usfx.zip` files for ONBV, PDDPT, and BES. Regenerate in a separate directory first and review changes before replacing the committed data.

## Branches and releases

- Use a branch for work. If you need a second checkout, put the worktree next to this one, not in `/tmp`. Keep temporary files outside the repo.
- Commit only the public plugin and its development files. Never commit private translations, EPUBs, Kindle backups, device identifiers, or jailbreak files. Review the staged files before a push.
- Run the tests and verify UI changes before merging. Build the release ZIP from the tagged commit, not the working directory:

```sh
git archive --format=zip -o Biblia-para-KOReader.zip <tag> biblia.koplugin
```

## Verify UI work

Use KOReader with a separate test profile. For Kindle Basic, test at 1072 × 1448. Check the changed controls with taps or gestures, then inspect a screenshot. Test reading, comparison, and resume when a change touches navigation. Test suspension on a physical Kindle when you change the sleep integration.

## Docs

Keep installation and controls in `README.md`. Keep edition sources, credit, and license terms in `biblia.koplugin/LICENCIAS.txt`. Update this map when paths or commands change.

## App map

| Area | Paths |
|---|---|
| Plugin entry, menu, KOReader shortcut | `biblia.koplugin/{main,_meta}.lua` |
| Reader UI, page turns, marks, return point | `biblia.koplugin/biblia_app.lua` |
| Corpus lookup and ranges | `biblia.koplugin/biblia_corpus.lua` |
| Sleep card and suspend integration | `biblia.koplugin/biblia_sleep.lua` |
| Offline search engine | `biblia.koplugin/biblia_search.lua`, `biblia.koplugin/data/busqueda/` |
| Text data and source notices | `biblia.koplugin/data/`, `biblia.koplugin/LICENCIAS.txt` |
| Data generation and checks | `prepare_plugin_data.py`, `prepare_search_data.py`, `tests/` |
