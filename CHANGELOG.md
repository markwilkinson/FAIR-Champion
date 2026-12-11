# Changelog

All notable changes to FAIR Champion are documented here.

## [1.5.0] - 2026-12-11

### Added
- **Load tracking per test server** (`Champion::TestHostLimiter`, new
  `lib/test_host_limiter.rb`). Every call Champion makes to a test server —
  assessment runs, the single-test proxy, `harvest_only`, the metadata-file
  upload — is counted per host, across all requests. The per-assessment cap
  (`CHAMPION_PER_HOST_TEST_CONCURRENCY`, 3) only limits each run on its own,
  so N simultaneous assessments mean up to 3N calls to one server.
  - **Log-only by default** (`CHAMPION_TEST_LIMIT_MODE=log`): never waits or
    fails; logs `[test-host-load] host=… in_flight=… threshold=… peak=…` when a
    host reaches a new peak or a call starts above the threshold
    (`CHAMPION_MAX_CONCURRENT_TESTS_PER_HOST`, default 4). To learn the real
    load before deciding whether any cap is needed.
  - `CHAMPION_TEST_LIMIT_MODE=enforce` caps calls per host instead; a call
    waits up to `CHAMPION_TEST_SLOT_WAIT_SECONDS` (60) for a slot, then that
    test is reported as an `error` (single-test requests get `503` with
    `Retry-After`).

### Fixed
- **Simultaneous assessments could fail at random.** Building each result set
  ran `SPARQL.parse`/`execute`, which is not thread-safe; Champion serves
  requests on several threads, and with 8 assessments finishing at once most
  rounds failed ("'Prologue' operator not implemented", corrupted solutions).
  Now a plain RDF graph pattern (same meaning). New
  `spec/output_concurrency_spec.rb` fails on the old code.
- **Re-scoring a result set via JSON** crashed (`nil.strip`) when no `guid`
  was sent, and the README's documented form (the result set itself as the
  body) passed a parsed object where a string was needed. Now accepted:
  `{"resultset": "<string>"}`, `{"resultset": {…}}`, the result set as the
  body, and a file upload without a `guid` — also when the form's
  `resultset` field is empty (it used to hide the uploaded file). A blank
  `guid` counts as not given.

Decided by the project lead: log the load rather than enforce a cap for now
("exactly the right solution"), after he pointed out that a strict cap would
turn overload into failures for every user. The thread-safety bug surfaced in
the specs for the cap.

## [1.4.1] - 2026-12-11

### Fixed
- `GET /champion/tests/:testid` (JSON) returned the string
  `"#<Champion::Test:0x…>"` instead of the test's details: `Champion::Test` had
  no JSON form, so `to_json` fell back to the object's inspect string. It now
  returns the same object the test list gives for each test (`identifier`,
  `title`, `description`, `endpoint`, `openapi`, `dimension`, `objects`,
  `domain`, `benchmark_or_metric`), via new `Champion::Test#to_h`/`#to_json`
  that both routes share. An unregistered test name gives `404` with an
  `error` message (it returned `null`). The existing spec passed despite the
  bug, because the inspect string is itself valid JSON; it now checks the fields.

Found by the live smoke tests after the switch to the Lean FDP Index; the
project lead asked for it to be fixed.

## [1.4.0] - 2026-12-11

Prepares Champion for the move from FDP-Index-Proxy and the reference FDP
Index to a Lean FDP Index, whose registration endpoint answers `204` at once and
checks the record in the background.

### Added
- **Immediate registration feedback** (`Champion::FDPIndexRegistration`, new
  `lib/fdp_index_registration.rb`). Registering a test or an algorithm now
  waits for the FDP Index's verdict and shows it: accepted, accepted with
  warnings (listed), rejected (with the Index's reason), or — only if the
  Index has not finished within about 30 seconds — not yet confirmed. Works
  with both kinds of `FDP_INDEX_PROXY`: a synchronous proxy (outcome in its
  response, as before) and an asynchronous Index (`204`; Champion reads the
  outcome back from its `GET /entries` and `GET /failures`, having noted the
  Index's state beforehand so a failed re-registration of an existing entry is
  never mistaken for success). An unreachable Index gives the existing `503`.
  - `POST /champion/algorithms/new`: a clean acceptance still redirects to the
    algorithm page; warnings, rejection or no verdict show a result page
    (`200` / `422` / `202`). The old `sleep 10` guess is gone.
  - `POST /champion/tests/new`: the page shows the verdict instead of "If you
    see no errors above… (we will eventually provide more useful output
    here… sorry!)"; JSON clients get `{outcome, message, warnings}` (valid
    JSON — it was built by string interpolation) with a matching status;
    an empty `test_turtle` is a `400`.

### Fixed
- **Test lookup when loading an algorithm** was fuzzy and slow: one query per
  test, each over the whole test catalogue, keeping every test whose identifier
  merely *contained* the name, then taking the first. Live, 3 of 215 tests have
  a near-namesake (e.g. `fc_metadata_includes_license` /
  `…_includes_license_weak`, which is in the project lead's exemplar algorithm);
  the right one came first only by luck of result order. And 39-test
  algorithms took 15–16 s to load — longer than a Lean FDP Index waits for a
  record (15 s), so registering them would have failed. Now one exact query per
  algorithm (`Champion::Core#get_tests_by_identifiers`, matching every
  equivalent identifier form): those algorithms load in about a second, with
  every test resolved, against both the old and the new Index.
- `GET /champion/tests/:testid` matches the test name exactly (it also listed
  `…_weak` for `…`).

### Documentation
- README: registration feedback; `FDP_INDEX_PROXY` may be an FDP Index's own
  registration endpoint, not only a proxy. OpenAPI: the responses of
  `POST /algorithms/new`.

Decided by the project lead: users get the Index's verdict immediately
("rather than a 'go check the index' message"). Found while preparing the
Index switch: the Lean FDP Index lacked 6 tests (3 used by two algorithms) and
all 17 algorithms; the 6 tests were registered on 2026-12-11.

## [1.3.1] - 2026-11-30

### Changed
- When scoring, Champion matches each test result to its spreadsheet row
  whether the two name the test by its deployment URL or by its persistent
  identifier: `https://tests.ostrails.eu/tests/X` ≡
  `https://w3id.org/FAIR_Tests/X`, and `https://tests.ostrails.eu/community-tests/X`
  ≡ `https://w3id.org/FAIR_Tests/community-tests/X`
  (`Algorithm::TEST_ID_EQUIVALENTS`, `Algorithm.equivalent_test_ids`).
  Matching is by exact identifier (`ftr:outputFromTest`), so without this
  an algorithm spreadsheet updated to the w3id form would have scored
  every test "indeterminate (result data not found)", silently, while the
  deployed tests still report their deployment URL (and vice versa once
  the tests move to w3id identifiers). Partners can now update their
  spreadsheets in their own time. Verified that the lookup fails without
  the mapping and succeeds with it.
- **Deploy this version (on every Champion instance partners use) before
  asking partners to update their spreadsheets.**

The ordering problem was found while preparing the project lead's partner
announcement asking for spreadsheets to be moved to w3id test identifiers.

## [1.3.0] - 2026-11-30

### Added
- Optional setting `CHAMPION_BASE_URL`: this instance's public base URL
  (the address of `<host>/champion`; the public instance uses
  `https://w3id.org/FAIR-Champion`). When unset, the address each request
  arrives on is used, and a warning is logged at startup.

### Changed — **check before deploying**
- Algorithm identifiers (and the assessment endpoint and result URIs built
  from them) are now minted under `CHAMPION_BASE_URL` instead of a
  hard-coded `https://w3id.org/FAIR-Champion`. Every deployment previously
  minted public-instance identifiers, so algorithms registered on another
  Champion resolved to, and were executed by, the public instance.
  **The public instance must set `CHAMPION_BASE_URL=https://w3id.org/FAIR-Champion`**,
  or its algorithms get new identifiers (and duplicate FDP Index entries).
  `Algorithm.new` now raises if no base URL is given or configured.
- The example commands on Champion's pages use this instance's base URL
  and `curl -L`, instead of the public instance's address without `-L`
  (which only ever printed the w3id `307`). The per-algorithm OpenAPI
  (`GET /champion/assess/algorithm/*`) likewise uses it as its server.
- `POST /champion/harvest_only` now calls the harvest-only test by its
  persistent identifier, `https://w3id.org/FAIR_Tests/assess/test/fc_harvest_only`
  (`HARVEST_ONLY_TEST_ENDPOINT` in `routes.rb`), instead of a hard-coded
  `tests.ostrails.eu` URL. The w3id record answers with `307`, which
  Champion follows for `POST` since 1.1.24, so the test can move hosts by
  changing only the w3id record. Verified live.
- The OpenAPI document's server URL is now the public instance's
  persistent identifier, `https://w3id.org/FAIR-Champion` (it was
  `tools.ostrails.eu`, with an unused `host` variable).
- The sample `docker-compose.yml` leaves `FDP_INDEX_SPARQL` and
  `FDP_INDEX_PROXY` empty, with a comment describing each, instead of
  filling in the OSTrails Index: an empty value stops Champion at startup
  with a clear message, so no deployment runs against another project's
  Index by accident.

### Fixed
- The test-registration page's example `curl` command posted Champion's
  `{"test_turtle": ...}` body straight to the FDP Index proxy, which expects
  `clientUrl`. It now targets this Champion deployment's own
  `/champion/tests/new`.
- The algorithm-registration page's example posted JSON to a non-existent
  `/algorithms/algorithms`; it now posts the `calculation_uri` form field
  to `/champion/algorithms/new`, which is what that route reads.
- README API examples now use `curl -L`. The examples that already used
  `https://w3id.org/FAIR-Champion` only ever printed its `307`; the rest now
  use that identifier, and `https://w3id.org/FAIR_Tests/...` for test
  endpoints, instead of `tools.ostrails.eu` / `tests.ostrails.eu`. The
  configuration examples are generic placeholders.
- `register-test-or-algorithm.curl` reads the proxy URL from
  `$FDP_INDEX_PROXY` instead of a hard-coded OSTrails URL.

The OSTrails acknowledgement, the `urn:ostrails:` identifiers in result
output, test fixtures and `DEPRECATED/` files are intentionally unchanged.

Prompted by the project lead, once the w3id `FAIR_Tests` record (with the
community-tests rule they caught) had landed; they asked for every page
example to be checked, and chose the optional `CHAMPION_BASE_URL` design.

## [1.2.0] - 2026-11-27

### Changed — **breaking for deployments**
- The two FDP Index settings are now **required** and have **no
  defaults**. Previously, an unset value silently fell back to the OSTrails
  servers, so any deployment that did not set them was quietly using one
  particular project's Index. Champion now refuses to start, listing every
  missing setting, unless both are set.
- The settings are renamed to one consistent pattern:

  | Before 1.2.0 | From 1.2.0 |
  | --- | --- |
  | `FDPINDEX_SPARQL` | `FDP_INDEX_SPARQL` |
  | `FDPINDEXPROXY` | `FDP_INDEX_PROXY` |

  If either old name is still set, Champion stops at startup and names
  the replacement, so a deployment cannot keep running on a value it
  thinks it set. The Ruby accessor `Configuration.fdpindex_sparql` is
  likewise renamed `Configuration.fdp_index_sparql`.
- **To upgrade:** set `FDP_INDEX_SPARQL` and `FDP_INDEX_PROXY` (e.g. in
  `docker-compose.yml`, which now shows both) and remove the old names.

### Removed
- The unused settings `TEST_HOST`, `CHAMP_HOST` and `CHAMPION_HOST`
  (nothing read them). The sample `docker-compose.yml` set `TESTHOST` and
  `CHAMPHOST`, which did not even match those names and so never had any
  effect; both lines are gone.
- `ruby-debug-ide` from the production image. It is a local debugging
  tool (nothing requires it at runtime) and now sits in a `development`
  Gemfile group, which the image already skips; this also drops its
  native `debase` build from the image.

### Documentation and CI
- README: setting names and the required-settings rule; how to run from
  source with them; client-facing notes on `503` (FDP Index unavailable),
  `207` (assessment with error results) and redirect-following test
  endpoints; and "the FDP Index" in place of OSTrails-specific
  registry names, matching the UI.
- `championAPI.yaml` now documents the `207` response of
  `POST /assess/algorithm/{algorithmid}` (returned since 1.1.22).
- CI tests on the latest Ruby 3.2.x (as the `ruby:3.2-bookworm` production
  image does) instead of a pinned 3.2.4, which current GitHub runners no
  longer provide, and skips the `development` group. The generated RDoc
  now covers every file in `lib/` and `app/controllers/` (it listed a
  non-existent `lib/routes.rb` and missed the newer files).

Decisions by the project lead: no silent defaults for the Index settings
(required, fail at startup), and consistent setting names, with the old
names rejected rather than quietly ignored, "so nobody gets fooled".

## [1.1.24] - 2026-11-27

### Changed
- Champion's outbound HTTP now uses http.rb (`http` ~> 6.0) instead of
  rest-client, which has had no release since 2.1.0 (2019). All requests go
  through one wrapper, `Champion::HTTPClient` (new
  `lib/champion_http_client.rb`), used for running tests, the test-execution
  proxy, test and algorithm registration with the FDP Index proxy, the
  algorithm spreadsheet fetch, and the DCAT extractor. `rest-client` is no
  longer a direct dependency (it remains in the bundle only through
  `ftr_ruby` and `linkheaders-processor`). JSON requests still go out with
  `Content-Type: application/json` exactly, as rest-client sent them
  (http.rb's default appends `; charset=utf-8`, which receivers that
  compare the header exactly, Champion's own routes included, reject).
- Removed the unused `HTTPUtils` module (`lib/http.rb`). Besides being dead
  code, its file name could shadow `require 'http'` because Bundler puts
  Champion's `lib/` on the load path.
- Test-only: WebMock updated 3.26.1 → 3.42.0, the first line of WebMock with
  an http.rb 6 adapter.

### Fixed
- Champion can now POST to endpoints that answer with `307`/`308`, such as
  tests published behind `https://w3id.org/FAIR_Tests/...` identifiers.
  rest-client followed redirects only for GET/HEAD and raised on a 307 for
  POST; 307/308 are now followed with the method and body preserved. A
  `301`/`302` after a POST still raises rather than silently becoming a
  GET, and `Authorization`/`Cookie` headers are dropped when a redirect
  crosses to another origin.
- `POST /champion/test-execution-proxy` (metadata-file mode) now forwards
  the upload as a single multipart field named `file`, as intended.
  Previously Sinatra's whole upload hash was passed to rest-client, which
  sent it as five nested fields (`file[filename]`, `file[type]`,
  `file[name]`, `file[tempfile]`, `file[head]`), so the receiving test never
  got a `file` field.
- `Champion::Core#proxy_test` no longer raises `NoMethodError` when the
  test endpoint cannot be reached; it logs the error and returns an empty
  body for the caller's parser to report.

Direction from the project lead: replace rest-client with a maintained
client rather than patching around it, and later migrate the sibling gems
(`ftr_ruby`, `linkheaders-processor`) so rest-client leaves the bundle
entirely.

## [1.1.23] - 2026-11-27

### Fixed
- A failure of the FDP Index's SPARQL endpoint no longer surfaces as an
  unhandled `500 Internal Server Error` (issue #44: the GraphDB-backed
  Index ran out of heap memory on the `Algorithm.list` query, and
  FAIRsharing's algorithm picker received a 500). Any Index failure — an
  error response, an unknown repository, a refused connection, or a
  timeout — now returns `503 Service Unavailable` with a `Retry-After`
  header, on every route that queries the Index (algorithm list, test
  list/detail, algorithm metadata, and algorithm assessment). The body
  explicitly attributes the failure to the downstream FDP Index, not to
  Champion: JSON clients get `{error, message, service, service_endpoint,
  detail}` (where `detail` is the Index's own error text, without the
  echoed query); HTML clients get the error page with the same notice.
  Results are deliberately not cached — a failed Index call is always
  reported, never masked with stale data.
- All Index queries now go through one wrapper, `Champion::FDPIndex.query`
  (new `lib/fdp_index.rb`), which converts Index failures into the new
  `Champion::DownstreamServiceError`. A `MalformedQuery` (HTTP 400 for a
  query Champion itself built) is still treated as a Champion bug and
  remains a 500.
- The service is named generically as "FDP Index" in all user-facing
  messages (the 503 body and page, the OpenAPI description, and the
  existing 404 "algorithm not registered" message, which previously said
  "OSTrails Index"), since Champion deployments use different FDP Indexes.
  The homepage's test-list link and the test-registration page heading
  likewise now say "the FDP Index" instead of "OSTrails Registry" /
  "OSTrails Test Registry".
- In development mode, Sinatra's debug exception page no longer pre-empts
  this handler (`show_exceptions` is set to `:after_handler`), so
  developers see the same 503 that production clients do.

Design input from the project lead: the 503 must say that a *downstream*
service failed rather than Champion itself, every Index failure (not only
the algorithm list) should be reported this way, and no result caching.

## [1.1.22] - 2026-09-11

### Added
- Algorithm test-weight spreadsheets can now define an `Error Weight` column
  alongside `Pass Weight`, `Fail Weight`, and `Indeterminate Weight`, applied
  when a test result's status is `error`. Legacy spreadsheets without the
  column default to a weight of `0.0`.
- `POST /champion/assess/algorithm/*` now returns HTTP `207 Multi-Status`
  (instead of `200 OK`, for both HTML and JSON responses) whenever the
  returned `TestResultSet` contains one or more `error` `TestResult`s, so
  clients can detect an incomplete report without inspecting the body.

### Fixed
- `Algorithm#parse_single_test_response` no longer takes an unused
  `resultset:` parameter — it only ever queried the `@resultsetgraph`
  instance variable, not the argument.
- `Champion::Core#run_test` no longer takes an unused `testid:` parameter,
  and dropped a pointless `testurl = testapi` local-variable alias.

## [1.1.21] - 2026-09-04

### Fixed
- CI was failing intermittently on `GET /champion/algorithms/:algorithmid`'s
  Turtle response: `@dcat.dump(:turtle)` in `app/controllers/routes.rb` let
  `RDF::Writer.for(:turtle)` resolve to `rdf-raptor`'s FFI-based writer,
  which needs the system library `libraptor2` — present on this
  developer's machine but not guaranteed on GitHub Actions' `ubuntu-latest`
  runner, and not installed by the CI workflow. Both `.dump(:turtle)` call
  sites now pass `writer: RDF::Turtle::Writer` explicitly, pinning
  Turtle serialization to the pure-Ruby `rdf-turtle` gem so it no longer
  depends on `libraptor2` being present at all. Also added a
  `libraptor2-0` apt-get step to `.github/workflows/ci.yml` as a
  belt-and-suspenders fix, since `rdf-raptor` is still a direct
  dependency used elsewhere.

## [1.1.20] - 2026-09-03

### Changed
- Each test's name in the algorithm execution report's test results table
  is now a hyperlink to its associated FAIR Metric (the `sio:SIO_000233`
  / "implementation of" value already fetched by `get_tests`, now stored
  as `metric_url` on each `@tests` entry in `lib/algorithm.rb` and
  rendered in `app/views/_test_results.erb`). Falls back to plain text
  when the registry has no metric URL recorded for a test.

## [1.1.19] - 2026-09-03

### Fixed
- **Critical**: every Champion Algorithm execution was failing all of its
  tests. `Champion::Core#test_thread` (`lib/champion_core.rb:253`) rejected
  any result Hash lacking a top-level `@type` key, treating it as
  "unexpected" and replacing it with a synthesized error — but real test
  output (and our own `error_result` helper, both built via
  `FtrRuby::Output#createEvaluationResponse`) always serializes as a
  multi-subject JSON-LD graph, which puts the subjects under a top-level
  `@graph` array instead of a flat `@type`. That shape has therefore never
  matched the check since `error_result` started using the same builder
  (1.1.17), meaning every real, passing test result was being silently
  discarded and reported as an error. Verified against a live test
  endpoint (`tests.ostrails.eu/tests/assess/test/fc_metadata_identifier_persistence`)
  before and after the fix. The check now also accepts a result carrying
  `@graph`; only a response with neither `@type` nor `@graph` (the genuine
  network-error fallback shape) is still treated as unexpected. Added
  regression tests in `spec/champion__core_spec.rb` covering both a
  real graph-wrapped success result and a genuinely malformed response.

## [1.1.18] - 2026-09-03

### Changed
- The algorithm execution report is more informative: the test results
  table now shows each test's registered title (looked up from the FDP
  index via `Champion::Core#get_tests`) alongside its testid, instead of
  just the opaque short CSV reference code (e.g. `T1`). The conclusions
  table now labels each row with the condition's actual description and
  formula (already computed in `Algorithm#load_configuration` but never
  passed to the view) instead of a bare "Condition 1", "Condition 2" index.
- `Algorithm#gather_metadata` now calls `Champion::Core#get_tests` (which
  returns title, description, and endpoint in one SPARQL round trip)
  instead of the narrower `get_test_endpoint_for_testid`, storing the
  title on each test entry for the report to use.

## [1.1.17] - 2026-08-24

### Changed
- `Champion::Core#test_thread` no longer hand-builds error-result hashes
  when a test thread crashes or a test service returns something unusable.
  It now uses `FtrRuby::Output` — the same canonical builder real test
  services use to construct their output — via a new `error_result` helper,
  setting `score = "error"` and logging the failure message. This fixes a
  real inconsistency: the old hand-built hashes used a `'status'` key,
  which nothing downstream reads, while `Algorithm#parse_single_test_response`
  looks for `prov:value` to determine pass/fail/error — so synthesized
  error results were previously invisible to algorithm scoring and showed
  up as "indeterminate (result data not found)" instead of "error". The
  new results carry `prov:value = "error"` like real test output, and their
  `@id` is generated by `FtrRuby::Output` itself rather than by Champion
  code. `ftr:outputFromTest` is reconstructed to match `idpair[:testid]`
  exactly (required for the SPARQL matching in `parse_single_test_response`
  to find them at all).
- Added the `ftr_ruby` gem dependency (`~> 0.1.15`), which required
  loosening two existing Gemfile pins it conflicts with: `rdf-raptor`
  (`~> 3.1.0` → `~> 3.2.0`) and `json` (`~> 2.6.3` → `~> 2.7`). Full spec
  suite passes under the new versions (25 examples, 0 failures); the
  `rdf-raptor` bump does introduce a harmless FFI finalizer warning at
  process exit (`wrong number of arguments (1 for 0)` in
  `raptor_free_world`) that does not affect test results or exit status.

## [1.1.16] - 2026-08-20

### Added
- The algorithm list page (`/champion/algorithms/`) now has the same
  keyword-filter search box as the test list page: a GET form filtering
  results (case-insensitive) by title/description, matching the pattern
  already used for `/champion/tests/`.

## [1.1.15] - 2026-08-20

### Fixed
- `Algorithm.list`'s SPARQL query grouped results by seven fields
  (`?identifier ?title ?description ?endpoint ?openapi ?benchmark
  ?calculation_uri`) instead of by identifier alone. Re-registering an
  already-registered algorithm creates a second resource in the FDP Index
  for the same `dct:identifier` (a duplicate-insert issue in the external
  FDP Index service itself, outside this repo); if that second copy's
  `calculation_uri`/title/description differ from the first by so much as
  trailing whitespace, the old query's multi-field GROUP BY treated them as
  distinct groups and listed the same algorithm twice. `Algorithm.list` now
  groups by `?identifier` only, using `SAMPLE()` for the other scalar
  fields and `GROUP_CONCAT(DISTINCT ...)` for the multi-valued
  objects/domains, so duplicate underlying records collapse into one row —
  matching how the FDP Index's own UI already displays results.

## [1.1.14] - 2026-08-20

### Fixed
- The GUI's "register new algorithm" POST handler built its post-registration
  redirect by taking the `path` component of `Algorithm#algorithm_guid` —
  which lives in the `w3id.org/FAIR-Champion` namespace — and resolving it
  against the current request's host. That sent users to
  `https://tools.ostrails.eu/FAIR-Champion/algorithms/.../display`, a URL
  that doesn't exist on the app (which is actually mounted at
  `/champion/...`), instead of the intended
  `https://tools.ostrails.eu/champion/algorithms/.../display`. The redirect
  is now built directly from `algorithm.algorithm_id` against the app's own
  `/champion/algorithms/` path, matching the route it's supposed to hit.

## [1.1.13] - 2026-08-06

### Changed
- `Champion::Core#execute_on_endpoints` now caps concurrency **per destination
  host** instead of firing every test in an algorithm simultaneously. An
  algorithm's tests are grouped by the host of their endpoint URL; different
  hosts still run fully in parallel (unchanged — most tests genuinely live on
  independent servers, and there's no reason to slow that down), but tests
  sharing the same host are now run in batches of `PER_HOST_TEST_CONCURRENCY`
  (default 3, configurable via `CHAMPION_PER_HOST_TEST_CONCURRENCY`) rather
  than all at once. Several of the most-used tests happen to share the same
  backend (most OSTrails core tests live on `tests.ostrails.eu`), so an
  algorithm with 10-20 such tests was firing 10-20 simultaneous requests at
  that one host per GUID assessed — observed directly contributing to that
  server saturating under heavy automated use. Hosts with fewer tests than
  the cap see no change in behavior or timing at all.

## [1.1.12] - 2026-08-04

### Fixed
- `Champion::Core#get_test_endpoint_for_testid` raised `NoMethodError:
  undefined method '[]' for nil:NilClass` whenever the FDP index had no
  current `dcat:endpointURL` record for a referenced test (e.g. because the
  test's origin server was temporarily unreachable and the FDP-Index-Proxy
  build for it failed). Since `Algorithm#gather_metadata` calls this once
  per test an algorithm references, one missing/unindexed test crashed the
  metadata build for the *entire* algorithm with an unhandled 500 — hiding
  it from `Algorithm.list` even though the algorithm's own definition was
  fine. The lookup now returns `nil` and logs a warning instead of raising;
  `gather_metadata` continues building the algorithm's metadata with that
  test's endpoint left unresolved rather than aborting.

## [1.1.11] - 2026-07-16

### Added
- Full user documentation in the README: key concepts, a walk-through of every homepage function (browsing/executing metric tests, running benchmark quality assessments, registering algorithms and tests) with screenshot placeholders in `docs/images/`, API curl examples, deployment instructions, and configuration reference

### Fixed
- `Gemfile.lock` re-synced to gem version 1.1.11 — CI runs bundler in frozen mode (`bundler-cache: true`), which fails whenever the locked path-gem version lags behind the gemspec
- Dockerfile: `bundle install --without development test` replaced with `bundle config set --local without 'development test' && bundle install` — the lockfile pins Bundler 4.0.3, which removed the `--without` flag, so the image build failed

## [1.1.10] - 2026-07-02

### Changed
- Dockerfile no longer installs the `development, :test` gem group (`rubocop`, `rspec`, `rspec-openapi`, `pry`, `webmock`, `vcr`, `simplecov`, `rack-test`) in the production image, and no longer installs a pinned `bundler:2.3.12` that was immediately superseded by the `Gemfile.lock`-locked `4.0.3` — both were pure wasted build time since `entrypoint.sh` only runs `run.rb`

## [1.1.9] - 2026-07-02

### Added
- Software provenance in algorithm execution output: `generate_execution_output_rdf` now records `prov:generatedAtTime` on the result set and links the `TestExecutionActivity` to a `prov:SoftwareAgent` node (`prov:wasAssociatedWith`) identifying FAIR Champion via its `w3id.org/FAIR-Champion` identifier

## [1.1.8] - 2026-07-01

### Added
- Algorithm execution output now includes `tests` and `conditions` alongside `metadata`, `test_results`, `narratives`, `resultset`, `testedguid`, and `guidances`

### Changed
- API example URLs across the algorithm and test-listing views updated from `tools.ostrails.eu` to the persistent `w3id.org/FAIR-Champion` identifier
- `Algorithm#initialize` strips trailing slashes from `baseURI`, and `generate_execution_output_rdf` now builds RDF subject/activity URIs from the instance `baseURI` instead of a hardcoded host
- OpenAPI server URL template now derives the host from `baseURI` rather than a hardcoded `tools.ostrails.eu`
- `POST /champion/assess/algorithm/*` no longer advertises `application/ld+json` in `provides`, and its `text/turtle` output branch was disabled pending a decision on turtle support
- Removed stray debug `warn` calls in the algorithm assessment route and `Algorithm#process`

## [1.1.7] - 2026-06-29

### Added
- CORS access-control headers (`Access-Control-Allow-Origin`, `Access-Control-Allow-Methods`, `Access-Control-Allow-Headers`) on all responses to support browser-based API clients
- OPTIONS preflight handler for CORS compliance

## [1.1.6] - prior release

### Added
- Test registration re-integrated into Champion
- Per-test-result execution log to explain failures
- Keyword filter for test listing endpoint
- Multipart file upload support in test-execution proxy (`submission_mode=metadata_file`)
- `harvest_only` proxy endpoint

### Changed
- Labels and colours updated in UI
- Ruby version declaration moved to `.ruby-version` file
- Removed `eval` from test execution path
- Algorithm object naming cleaned up
- Algorithm endpoint now strips incoming whitespace and fixes GUID handling

### Fixed
- JSON format of tests list response
- Bug in algorithm evaluation not correctly dispatching to individual tests
- GUID handling in algorithm assessment
- Proper content-type negotiation for API responses

## [1.1.0] - earlier

### Added
- Champion now uses SPARQL queries rather than JSON-path to extract test data
- Algorithm interoperability demonstrated with foOPS
- Algorithm display shows link to scoring spreadsheet
- Single-reference JSON-LD context handling

### Fixed
- `wasGeneratedBy` / `generated` direction corrected in provenance output
- Algorithm munging for third-party testing tools
- Trailing-slash redirect behaviour for algorithm endpoints
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.6] - 2026-06-12

### Fixed

- Strip leading/trailing whitespace from all CSV-sourced fields in `algorithm.rb`:
  `Test GUID`, `Test Reference`, metadata `Value`, and all condition fields
  (`Condition`, `Description`, `Formula`, `Success Message`, `Fail Message`, `Guidance`).
  A trailing space on a `Test GUID` caused the test to be silently absent from the
  final `TestResultSet` because the whitespace-padded URI never matched the RDF graph.

## [1.1.5] - 2026-06-12

### Changed

- Wrap each test execution thread in a `rescue` block so an unexpected exception produces an `indeterminate` `ftr:TestResult` stub rather than silently dropping that test from the ResultSet.
- Replace the two silent-skip (`next`) paths in `add_members` with `add_error_stub`, which injects an `indeterminate` `ftr:TestResult` node into the graph so JSON-LD parse failures and missing `ftr:TestResult` nodes are visible to the user in the output rather than silently absent.

## [1.1.4] - 2026-06-12

### Changed

- Remove debug `warn` calls and `RestClient.log = 'stderr'` from `run_test`; these fired on every test invocation and flooded the Docker log, especially under parallel execution.

## [1.1.3] - 2026-06-12

### Changed

- Parallelize `execute_on_endpoints` using threads so all FAIR test HTTP requests fire concurrently instead of serially; results are collected via a `Mutex`-protected array and order is not guaranteed.

## [1.1.2] - 2026-05-28

### Fixed

- Fix `parse_single_test_response` in `algorithm.rb` to query via the mandatory `ftr:outputFromTest` predicate instead of chaining through the optional `prov:wasAssociatedWith` / `prov:wasGeneratedBy` path; this caused test result lookups to silently fail for any test framework that does not emit those optional predicates.
- Remove stale `Configuration.graphdb_pass` call from VCR `filter_sensitive_data` in `spec_helper.rb`; the method had been commented out, causing all cassette-backed tests to crash in their `before_playback`/`before_record` hooks.
- Add SPARQL POST stub to the `#gather_metadata` RSpec describe block so the test no longer attempts real network connections that WebMock blocks.
- Fix `Champion::Core#get_test_endpoint_for_testid` stub in `champion__core_spec.rb` from `:get` to `:post`; `SPARQL::Client` always sends POST requests.
- Add missing `testid:` keyword argument to `run_test` call in `champion__core_spec.rb`.
- Replace plain Hash returns in `routes_content_spec.rb` `get_tests` mocks with `Champion::Test` objects; the `_onetest.erb` template calls methods (`test.identifier`, `test.title`, etc.) that do not exist on Hash.

## [1.1.1] - 2026-05-27

### Fixed

- Sanitize HTTP response bodies from test APIs to UTF-8 before JSON parsing, replacing invalid or undefined byte sequences with the Unicode replacement character (U+FFFD). Prevents copy-pasted characters (e.g. Word smart quotes, em-dashes) from causing silent parse failures downstream.
- Wrap the resultset string in `StringIO` when loading it into an RDF graph in `process` and `extract_target_from_resultset`. Passing a bare String to `RDF::Reader.new` could be misinterpreted as a file path rather than inline content, leaving `@resultsetgraph` empty and causing all tests to report "indeterminate (result data not found)".
- Apply the same UTF-8 sanitization to the Google Spreadsheet CSV response, guarding against copy-pasted non-ASCII characters in cell values (formulae, descriptions, test GUIDs, etc.).
- Apply UTF-8 sanitization to individual test JSON-LD responses before creating the `StringIO` passed to the RDF reader in `add_members`.

## [1.1.0] - prior release

### Added

- Individual test results now include a `ftr:log` field for debugging failed or indeterminate outcomes.
- Test registration re-integrated into the Champion interface.
