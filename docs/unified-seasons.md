# Season projection (phase 1)

The catalog distinguishes actual source groups from presentation seasons. The
TMDB series binding requires an exact, unique title/original-title match and
persists season episode counts. The resolver recognizes explicit season/part
labels, complete continuous numbering, and uniquely corroborated counts.
Unknown mappings remain playable, but do not receive automatic TMDB artwork.
Source playlist indices and history keys are preserved. A second cour with
reset numbering is not silently mapped to the beginning of its season.

Limitations: this commit does not crawl other extension catalogs, merge
favorites/history, or download the external AniDB mapping datasets. The next
phase is a bounded directory of separately listed seasons, with exact alias
and episode evidence. Quality ranking is independent.
