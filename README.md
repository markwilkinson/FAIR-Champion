# FAIR Champion

[![CI Tests](https://github.com/markwilkinson/FAIR-Champion/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/markwilkinson/FAIR-Champion/actions/workflows/ci.yml)

An evolution of the FAIR Evaluator, designed in alignment with the [OSTrails project](https://ostrails.eu/).

FAIR Champion helps you **assess the FAIRness of digital objects** (datasets, metadata records, repositories...). It lets you:

* **Browse and execute FAIR Metric Tests** registered in the FDP Index, against any digital object you identify by its GUID (URL, DOI, or other resolvable identifier)
* **Run Benchmark Quality Assessments** — community-defined *algorithms* that execute a suite of tests and score/interpret the results against a Benchmark
* **Register your own Metric Tests and Assessment Algorithms** so that others can discover and run them

A public instance is available at **<https://w3id.org/FAIR-Champion>**, so you do not need to install anything to use it.

FAIR Champion is described in the preprint [*A Framework for Transparent, Community-driven FAIRness Assessment and Assistance*](https://arxiv.org/abs/2612.01957) (arXiv:2612.01957). See [Citing FAIR Champion](#citing-fair-champion).

---

## Table of Contents

1. [Key Concepts](#key-concepts)
2. [Getting Started](#getting-started)
3. [Walk-through](#walk-through)
   * [The Homepage](#the-homepage)
   * [Browsing and Executing Metric Tests](#browsing-and-executing-metric-tests)
   * [Running a Benchmark Quality Assessment](#running-a-benchmark-quality-assessment)
   * [Registering a new Assessment Algorithm](#registering-a-new-assessment-algorithm)
   * [Registering a new Metric Test](#registering-a-new-metric-test)
4. [Using the API](#using-the-api)
5. [Running your own instance](#running-your-own-instance)
6. [Configuration](#configuration)
7. [Citing FAIR Champion](#citing-fair-champion)
8. [Acknowledgements](#acknowledgements)

---

## Key Concepts

| Concept | Meaning |
| --- | --- |
| **Digital Object** | The thing being assessed — identified by a GUID (e.g. a DOI, a URL to a dataset or FAIR Data Point) |
| **Metric** | A formal definition of *what* is being measured (e.g. "identifier persistence"), following the [FTR](https://w3id.org/ftr) model |
| **Metric Test** | An executable implementation of a Metric, published as a web API and registered in the FDP Index |
| **Benchmark** | A community-defined set of Metrics that together represent "good practice" for that community |
| **Assessment Algorithm** | A scoring function — defined in a Google Spreadsheet — that says *which* tests to run, how to *weight* their pass/fail/indeterminate results, and how to *interpret* the total score |
| **Result Set** | The JSON-LD output of a test run or assessment; can be saved and re-scored later by other algorithms |

## Getting Started

The easiest way to use FAIR Champion is the public instance:

> **<https://w3id.org/FAIR-Champion>**

Everything described in the walk-through below can be done there with no installation. If you want to host your own instance, see [Running your own instance](#running-your-own-instance).

---

## Walk-through

### The Homepage

Open the Champion homepage. It offers five entry points:

* **List all Metric Tests in the FDP Index** — browse tests, and execute any of them directly from the browser
* **Execute a Benchmark Quality Assessment on a Digital Object** — run a full scoring algorithm
* **List Champion Benchmark Quality Assessment Algorithms** — browse registered algorithms (execution available)
* **Register a new Benchmark Quality Assessment Algorithm**
* **Register a new Metric Test**

![The FAIR Champion homepage](docs/images/homepage.png)

### Browsing and Executing Metric Tests

Click **"List all Metric Tests in the FDP Index"** (or go to `/champion/tests`). Champion queries the FDP Index and shows every registered test with its title and description.

> **Tip:** you can filter the list by keyword with `/champion/tests/?keyword=identifier` — the filter matches against test titles and descriptions.

![The list of Metric Tests](docs/images/test-list.png)

Each test entry offers:

* **The test title** (click to expand an execution form)
* **A description** of what the test measures
* **API Definition** — a link to the test's OpenAPI specification
* **Additional Details** — an expandable panel showing the test's registry ID, its execution endpoint, the digital-object types and scholarly domains it applies to, and the Metric it implements

![An expanded test showing the Additional Details panel](docs/images/test-details.png)

To **execute a test**, click its title. Champion reads the test's OpenAPI definition and builds the appropriate submission form:

* Most tests ask for a **Resource Identifier** — the GUID of the digital object you want to assess
* Some tests (e.g. RO-Crate validators) instead accept a **metadata file upload** (JSON)

Enter your GUID and click submit.  

**NOTE:  In the case of DOIs, you can either enter the DOI in its raw form (e.g. 10.15151/ESRF-DC-572252655) or as a URL (https://doi.org/10.15151/ESRF-DC-572252655).  If you enter it as a raw DOI, you will include the datacite/crossref metadata in addition to landing page metadata as part of the test.  If you enter it as a URL, you will skip datacite/crossref metadata extraction and retrieve data exclusively from the landing page.**

![The test execution form with a GUID filled in](docs/images/test-execute-form.png)

The result page shows the outcome of the test — **pass / fail / indeterminate** — together with the full execution log explaining *why* the test reached that conclusion, and the raw JSON-LD result available for download.

![A test result page showing status and execution log](docs/images/test-result.png)

### Running a Benchmark Quality Assessment

From the homepage, click **"Execute a Benchmark Quality Assessment on a Digital Object"** (or go to `/champion/assess/algorithms/new`).

The page shows a **selection list of all registered algorithms** (title and description). Selecting one fills its spreadsheet URI into the text box — or you can paste the URI of any algorithm spreadsheet directly.

![The algorithm selection form](docs/images/assessment-select-algorithm.png)

Then provide **one of**:

* **GUID** — the identifier of the digital object to assess. Champion will execute every test in the algorithm's suite (in parallel) against that object, then score the results; **or**
* **An existing Test Result Set** (JSON-LD file upload) — Champion skips test execution and applies the algorithm's scoring/interpretation directly to the uploaded results. This lets you re-score results produced earlier, or by other FTR-compliant tools (e.g. F-UJI, FOOPS).

Click **"Run Benchmark Quality Assessment"**.

![The assessment input form with a GUID entered](docs/images/assessment-input.png)

The output page contains:

* **The algorithm's metadata** — what benchmark it implements, who maintains it
* **Individual test results** — each test's pass/fail/indeterminate status with its log
* **Narratives and Guidance** — the algorithm's interpretation of your score: which conditions were met, success/failure messages, and practical guidance on how to improve
* **The complete Result Set** in JSON-LD, available for download and later re-use

![The assessment results page with narratives and guidance](docs/images/assessment-results.png)

### Registering a new Assessment Algorithm

An algorithm is defined entirely in a **Google Spreadsheet** — no code required. Start by copying the [example spreadsheet](https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w/edit?gid=0#gid=0), which contains three blocks separated by blank rows:

1. **Metadata block** (`DCAT Property` / `Value` columns) — the title, description, version, contact point, license of your algorithm, and the Benchmark it implements (`isImplementationOf`)
2. **Tests block** — one row per Metric Test in the suite: the `Test GUID` (from the test registry — shown in each test's "Additional Details" panel), plus `Pass Weight`, `Fail Weight` and `Indeterminate Weight` used in scoring
3. **Conditions block** — scoring rules: each row has a `Formula` (arithmetic over the weighted test results), `Success Message`, `Fail Message`, and `Guidance` text that will appear in the assessment output

![The example algorithm spreadsheet showing the three blocks](docs/images/algorithm-spreadsheet.png)

Make sure the spreadsheet is **publicly readable** ("Anyone with the link can view"), then go to **"Register a new Benchmark Quality Assessment Algorithm"** (`/champion/algorithms/new`), paste the spreadsheet URL, and click **Register**.


Champion extracts the metadata, registers the algorithm in the FDP Index and waits for the Index's verdict (usually a few seconds). If the Index accepts it, you go straight to the algorithm's display page; if it accepts it with warnings, or rejects it, Champion shows you what the Index reported (the warnings, or the reason for the rejection). Once accepted, your algorithm appears in the algorithm list and in the assessment selection form, and can be executed by anyone.


### Registering a new Metric Test

If you have built your own Metric Test (a web service that follows the OSTrails test API pattern and describes itself in DCAT), you can register it from **"Register a new Metric Test"** (`/champion/tests/new`).

Provide the **URL of your test's DCAT record** — the URL must return Turtle (TTL) directly, *without* requiring content negotiation. Click **Register Test**.

Champion submits the record to the FDP Index, waits for the Index's verdict, and shows it to you: accepted, accepted with warnings (listed), or rejected (with the Index's reason). Once accepted, your test appears in the test list alongside all the others, ready to be executed and referenced from algorithm spreadsheets.

---

## Using the API

Everything in the walk-through can also be done programmatically. The OpenAPI specification is available at `/champion/api` (`championAPI.yaml`). All endpoints send CORS headers, so browser-based clients are welcome. Selected examples, against the public instance by its persistent identifier (`-L` follows its redirect; it is a `307`, so `POST`s are preserved):

**List all registered tests (JSON):**

```bash
curl -L -H "Accept: application/json" https://w3id.org/FAIR-Champion/tests/
# optional keyword filter:
curl -L -H "Accept: application/json" "https://w3id.org/FAIR-Champion/tests/?keyword=license"
```

**Execute a single test against a digital object** (via the test-execution proxy):

```bash
curl -L -X POST -H "Accept: application/json" \
     -d "endpoint=https://w3id.org/FAIR_Tests/assess/test/fc_metadata_persistence" \
     -d "resource_identifier=https://w3id.org/duchenne-fdp" \
     https://w3id.org/FAIR-Champion/test-execution-proxy
```

**Run a Benchmark Quality Assessment** on a digital object:

```bash
curl -L -X POST -H "Accept: application/json" -H "Content-type: application/json" \
     -d '{"guid": "https://my.favorite.digital/object"}' \
     https://w3id.org/FAIR-Champion/assess/algorithm/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
```

(the algorithm ID is the `/d/...` or `/u/...` portion of its Google Sheets URL)

**Re-score an existing Result Set** (JSON-LD) with an algorithm:

```bash
curl -L -X POST -H "Accept: application/json" -H "Content-type: application/json" \
     -d @resultset.jsonld \
     https://w3id.org/FAIR-Champion/assess/algorithm/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
```

**Register a new Metric Test:**

```bash
curl -L -X POST -H "Content-type: application/json" \
     -d '{"test_turtle": "https://my.domain.org/path/to/test/DCAT.ttl"}' \
     https://w3id.org/FAIR-Champion/tests/new
```

Responses honour the `Accept` header: `text/html` for browser use, `application/json` / `application/ld+json` for machine use (algorithm metadata is additionally available as `text/turtle`).

Two status codes are worth handling in clients:

* **`503 Service Unavailable`** (with a `Retry-After` header): the FDP Index that Champion depends on failed or could not be reached. This is a downstream failure, not a fault in Champion; retry later. JSON clients receive `error`, `message`, `service`, `service_endpoint` and `detail` (the Index's own error text). Any route that queries the Index can return it: the test and algorithm lists, algorithm metadata, the assessment form, and assessment runs.
* **`207 Multi-Status`** from an algorithm assessment: the assessment ran, but one or more of its tests returned `error`, so the report is incomplete and the score rests on the remaining results.

Test endpoints may be given as persistent identifiers (e.g. `https://w3id.org/FAIR_Tests/...`): Champion follows `307`/`308` redirects, including for `POST`.

## Running your own instance

The service is distributed as a Docker image (`markw/fair-champion`). The simplest deployment uses the provided [docker-compose.yml](docker-compose.yml). First set `FDP_INDEX_SPARQL` and `FDP_INDEX_PROXY` in it to the FDP Index your deployment uses (see [Configuration](#configuration)), then:

```bash
docker compose up -d
```

This starts Champion (published on port 8383 by default, internal port 4567) together with a `swagger-converter` companion container.

To run from source instead (Ruby ≥ 3.2):

```bash
bundle install
export FDP_INDEX_SPARQL=https://your-fdp-index.example.org/sparql
export FDP_INDEX_PROXY=https://your-fdp-index-proxy.example.org/proxy
ruby run.rb
```

(or put the two settings in a `.env` file). Without them, Champion stops at startup and lists what is missing.

The app then serves at `http://localhost:4567/champion/`.

## Configuration

All configuration is via environment variables (a `.env` file is honoured in development). Both variables are **required** and have no defaults: Champion refuses to start, and lists what is missing, unless both are set.

| Variable | Purpose | Example |
| --- | --- | --- |
| `FDP_INDEX_SPARQL` | SPARQL endpoint of the FDP Index that tests and algorithms are read from | `https://your-fdp-index.example.org/sparql` |
| `FDP_INDEX_PROXY` | URL that test and algorithm registrations are POSTed to: the FDP Index's own registration endpoint (e.g. a Lean FDP Index's root URL), or an FDP-Index-Proxy | `https://your-fdp-index.example.org/` |

One optional, but recommended, variable:

| Variable | Purpose | Example |
| --- | --- | --- |
| `CHAMPION_BASE_URL` | This instance's public base URL, i.e. the address of `<host>/champion`. Algorithm identifiers are minted under it, and the example commands on Champion's pages use it. When unset, the address each request arrives on is used, and a warning is logged at startup. | `https://w3id.org/FAIR-Champion` (the public instance) |

Algorithm identifiers include this base, so choose it once and keep it: changing it later gives the same algorithm a new identifier.

### Load on test servers

Each assessment runs at most `CHAMPION_PER_HOST_TEST_CONCURRENCY` (default 3) tests at once against any one test server, but several simultaneous assessments add up. Champion counts its calls in flight to each test server across all requests:

| Variable | Purpose | Default |
| --- | --- | --- |
| `CHAMPION_TEST_LIMIT_MODE` | `log`: never wait or fail, only log the load. `enforce`: cap the calls in flight per test server. | `log` |
| `CHAMPION_MAX_CONCURRENT_TESTS_PER_HOST` | The threshold: logged above it (`log`), never exceeded (`enforce`). | `4` |
| `CHAMPION_TEST_SLOT_WAIT_SECONDS` | `enforce` only: how long a call waits for a free slot before that test is reported as an error (single-test requests get `503` with `Retry-After`). | `60` |

In `log` mode Champion writes a line each time a test server reaches a new peak, or a call starts above the threshold, e.g. `[test-host-load] host=tests.ostrails.eu in_flight=6 threshold=4 peak=6 new_peak mode=log`. To see the load over time: `docker logs <champion container> 2>&1 | grep test-host-load`.

Before 1.2.0 these were called `FDPINDEX_SPARQL` and `FDPINDEXPROXY` and fell back to the OSTrails servers when unset. Champion now stops at startup if it finds either old name, telling you the new one.

## Citing FAIR Champion

If you use FAIR Champion, please cite the preprint:

> Garijo, D., González-Guardia, E., Alarcón-Moreno, P., Curiel Manzanas, S., Sansone, S.-A., Lister, A. L., Thurston, M., Granell, R., Gailani, P., Shepherdson, J., Tabima Romero, A., Miksa, T., Partridge, J., Gaignard, A., Huber, R., Pispiringas, L., Duyme, R., Papadopoulou, E., Moilanen, K., Steinhoff, W., Priddy, M., & Wilkinson, M. D. (2026). *A Framework for Transparent, Community-driven FAIRness Assessment and Assistance*. arXiv:2612.01957. <https://arxiv.org/abs/2612.01957>

```bibtex
@misc{garijo2026fairframework,
  title         = {A Framework for Transparent, Community-driven FAIRness Assessment and Assistance},
  author        = {Garijo, Daniel and Gonz{\'a}lez-Guardia, Esteban and Alarc{\'o}n-Moreno, Pablo and
                   Curiel Manzanas, Sara and Sansone, Susanna-Assunta and Lister, Allyson L. and
                   Thurston, Milo and Granell, Ramon and Gailani, Prakhyat and Shepherdson, John and
                   Tabima Romero, Andres and Miksa, Tomasz and Partridge, Jason and Gaignard, Alban and
                   Huber, Robert and Pispiringas, Leonidas and Duyme, Renaud and Papadopoulou, Elli and
                   Moilanen, Katja and Steinhoff, Wilko and Priddy, Mike and Wilkinson, Mark D.},
  year          = {2026},
  eprint        = {2612.01957},
  archivePrefix = {arXiv},
  primaryClass  = {cs.DL},
  doi           = {10.48550/arXiv.2612.01957},
  url           = {https://arxiv.org/abs/2612.01957}
}
```

## Acknowledgements

Developed in the context of the **OSTrails** project and the **FAIR Champion** initiative.

This project has received funding from the European Union’s Horizon Europe framework programme under grant agreement No. 101130187. Views and opinions expressed are however those of the author(s) only and do not necessarily reflect those of the European Union or the European Research Executive Agency. Neither the European Union nor the European Research Executive Agency can be held responsible for them.

---

**Made with ❤️ for the FAIR community**
