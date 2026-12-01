# Hyphenation patterns

`Sources/OfficeText/HyphenationData.swift` embeds Liang/TeX hyphenation
patterns from the hyph-utf8 project (https://github.com/hyphenation/tex-hyphen,
`patterns/txt/`). Each language keeps its own licence; the notices are in the
upstream `hyph-<lang>.tex` files and must travel with any redistribution.

| language | licence (as stated upstream) |
|---|---|
| en-US | Copyright Gerard D.C. Kuiken; copying and distribution permitted provided the notice is retained |
| en-GB | MIT (Wujastyk, Toal) |
| nl | MIT (Piet Tutelaers) |
| de-1996 | MIT |
| es | MIT/X11 (Javier Bezos) |
| fr | MIT (Flipo, Gaulle, Reutenauer) |

Three are switched on (`Hyphenator.enabled`): en-US (which every English
tag uses, en-GB included, as Word does), es and fr, the languages whose
hyphenation dictionaries the reference Word for Windows has installed.
en-GB, nl and de-1996 are bundled but off.
Regenerate the data file from the upstream `.pat.txt`/`.hyp.txt` files.
