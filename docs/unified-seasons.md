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

## Phase 2 — official release structure

The existing metadata permission authorizes bounded AniList release lookup and
reciprocal PREQUEL/SEQUEL traversal (at most 12 distinct IDs, with a 15-second
budget checked before each new request). An exact alias and matching numbered
episode count corroborate an automatic seed; a previously bound AniList ID can
also seed the graph. Ambiguous, unrelated and non-TV entries stay separate.
The graph does not update AniList tracking IDs. TMDB season dates and counts
are persisted and compared against the release chain. Only verified boundaries
map split cours to canonical episode intervals. Original source indices remain
unchanged. Details displays the release structure and marks unmapped entries.

A reviewed cross-provider equivalence adapter is available for future licensed
mapping ingestion; external datasets are not yet bundled or downloaded. No
availability is claimed for independent source entries that have not been found.
