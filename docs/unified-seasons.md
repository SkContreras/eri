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

## Phase 3 — unified catalog and playback

The episode key is (AniList release ID, release-relative episode number), not an
extension URL or TMDB display number. Verified full source groups and verified
season boundaries project into the same canonical inventory. Discovery is bounded
by 25 seconds, 12 installed non-adult runtimes, 3 concurrent workers, and per-source
request limits. Previously verified destinations are version-scoped and rechecked.
The original episode view remains available for unknown, fractional or special
episodes and conflicting matches. The catalog does not claim availability until
a source destination has been verified.

Selection respects explicit source and audio preferences. Local observations of
resolution, playback attempts, successes and startup time contribute to ranking;
HLS master metadata is sampled for up to 3 candidates for the selected episode,
under a nine-second selection budget. Unknown quality is not represented as a
measured resolution. Manual mode never chooses another extension. The player
receives the resolved target's original URL, group and index, and canonical keys
for verified episodes in that playlist. Cross-source seek is allowed only when
saved and actual duration agree within a small tolerance. No legacy history or
favorite is deleted automatically. Verified duplicate series are collapsed in the
catalog and home library, and an explicit favorite toggle can remove the verified
series' favorite records. AniList tracking IDs are not auto-bound by the catalog.

Limitations: live playback failover after a stream has started is not automatic;
return to the unified detail and choose a different source. Automatic selection
compares only the bounded candidates and known observations, not every server
or every stream variant. Special episodes and incomplete or ambiguous source
numbering remain on the original source view. External mapping import requires
reviewed/appropriately licensed data; no third-party database is bundled.
