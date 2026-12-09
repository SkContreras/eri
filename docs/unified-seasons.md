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

## Phase 4 — Manami local identity index

Manami's official public JSONL release is downloaded explicitly (or weekly after opt-in) from GitHub, checked against the release asset SHA-256 and length, then indexed in a worker isolate. Updates compare the digest and skip identical snapshots; upstream publishes whole snapshots, not row deltas. The disk index is separate from Isar/Hive user records. It stores record offsets in 256 immutable shards and retains at most six in RAM. One previous generation survives activation. No new native SQLite dependency or Isar schema migration is required. The initial release can be about 60 MiB uncompressed; temporary space and indexes require additional storage. The app does not bundle Manami data.

Source: https://github.com/manami-project/anime-offline-database . License: ODbL 1.0 + DbCL 1.0 (see the upstream release LICENSE; attribution and source metadata are preserved). Derived index remains local. If redistributed, comply with ODbL/DbCL and provide the corresponding database and license notices as required. Manami identities supply alias, year, episode-count and cross-provider ID evidence, not an adult flag or TV season graph. Exact aliases require unique corroboration; source IDs cannot resolve otherwise ambiguous matches. Discover uses the local index before online title lookup, Home uses it for already-known anime, and Details enriches verified AniList releases or shows an incomplete local-only release when metadata is unavailable. No title is transmitted to GitHub; online provider permissions remain separate. When no typed graph is available, the original playable list remains authoritative.

## Phase 5 — explicit playback recovery

A per-series/global opt-in enables recovery to another verified source after a failed opening or a stalled fatal playback error. Strict manual mode disables recovery, and unknown audio editions cannot switch automatically. The old player saves canonical progress and the detail controller awaits the actual native disposal barrier before opening another player. Up to three playback attempts are allowed; the same canonical release and episode are required. A duration mismatch prevents seeking to a guessed position. Verified partial release lists now contribute their known numbered episodes; ambiguous partial, fractional, or special episodes retain legacy playback. Live recovery still requires native integration testing on Linux/Windows.

The local-only detail view can be used even when online metadata consent is off; it uses only the source that was already opened and does not discover other providers. When a dataset is replaced or removed, screen-scoped identity matches are invalidated. Cross-catalog source recovery remains opt-in. No automatic lookup changes a manual AniList tracking ID.

## Phase 6 — advanced episode mapping

Episode ordinals preserve existing positive integer keys. Zero, fractional
numbers and numbered specials have separate collision-free keys. Airing
releases use the known aired count, plus independently verified available
rows; planned episodes are not marked playable. Sources may provide
`episodeOrdinal` and `edition` fields without breaking older extensions.

Anime-Lists XML is imported locally through Settings, indexed by AniDB ID,
and linked to TMDB only through explicitly named TMDB fields and corroborated
Manami cross-identifiers. TVDB IDs and offsets are never substituted. The
upstream repository does not declare a redistribution license, so the app
neither bundles nor auto-downloads its data. The user can replace the imported
snapshot. Complex mappings without known media cut times are displayed as
relations, not guessed physical offsets.

Details > Playback intervals supports reviewed per-source maps for a combined
file or split episodes. Each map is version-scoped and records source URL,
raw group/index, media duration, exact physical start/end and canonical start.
Overlapping or incomplete maps are rejected. The built-in player checks the
actual media duration and seeks while paused before playing a reviewed interval.
On segment completion it persists canonical progress and waits for native
player disposal before opening the next segment. External players, DLNA,
torrents and in-session server/quality switching are not supported for reviewed
intervals; original lists remain available. Canonical resume now considers
edition and source scope, as well as duration. Native segment playback still
requires integration testing on the target OS; unit tests do not validate mpv.

## Phase E — source quality evaluation

The default automatic score combines image estimate (40%), measured stability (25%), startup speed (15%), available canonical episode coverage (10%), and audio/subtitle evidence (10%). Quality, stability, data-saving, favorite and strict manual use different scoring/filters. Numeric HLS manifest capability includes width/height, peak and average aggregate bandwidth, codec family, FPS and SDR/PQ/HLG. Codec/bitrate factors are heuristics, not visual-fidelity measurements. Unknown/ambiguous metadata stays unknown; MP4 and other direct media are not downloaded for probing. Selection checks at most three compatible distinct providers within nine seconds, with a two-second and 256 KiB budget per master. No segments or cross-host redirects. Favorite succeeds without probing alternatives; manual is strict. Home uses the same historical scoring and never calls watch to discover recommendations.

The native player measures actual advancing video, startup latency, buffer time, stalls and fatal playback faults. User pauses, seeks and abandoned attempts do not count as network failures. Aggregates are version-scoped, server names hashed, 30-day expiry, 500-entry bound and serialized writes; no titles, stream URLs, headers or watch history sent to a telemetry service. Only a unique matching manifest variant can supplement measured dimensions. Profile-specific HLS locking and manual quality selection require same-origin standalone variants; adaptive master is retained for alternate rendition groups, session keys, steering and ambiguous variants. The built-in player provides the actual measurements; external players and DLNA cannot supply them. Bitrate and MB/h are advertised estimates, not measured bytes or a quality guarantee. The settings panel provides global mode/favorite, optional preflight and learning, reset of statistics, while per-anime overrides remain available. Native playback and behavior with real authorized providers still need OS integration testing.

The v2 quality store deliberately starts new measurements instead of presenting v1 URL-open counts as verified video starts. Reset removes both stores. Low-data mode uses a current manifest bitrate for ranking only if the selected variant can actually be locked safely; otherwise it falls back to history/unknown. Manual selection is rechecked at the resolver boundary, and the coverage panel reports compatible audio/edition coverage even when a different source is manually selected.
