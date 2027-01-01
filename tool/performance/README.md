# Native startup and editor measurements

This is a non-shipping release entrypoint using the real `StartupGate`, `MyApp`,
DI, storage worker and widgets. It seeds a separate temporary Hive directory
inside the app sandbox. Updates are disabled in that fixture. No real Getman Hive
workspace is opened. The runner activates only the child PID it started, receives
loopback HTTP reports, checkpoints every report and kills only its own child
on failure. It generates a temporary one-day self-signed client certificate;
the mTLS case configures a client but does not make a remote connection.

## Reproduce

Use the pinned SDK. On the measured Apple Silicon machine, the temporary
xcconfig contained `MACOSX_DEPLOYMENT_TARGET = 12.0`, `ARCHS = arm64` and
`ONLY_ACTIVE_ARCH = YES`. This avoids building an unused architecture and
retains the normal app sandbox. For interactive sessions, include the Swift
condition below as well. It enables the hidden idle measurement and keeps
the standalone memory probe off screen. Both controls are compiled only
into this test build.

```xcconfig
MACOSX_DEPLOYMENT_TARGET = 12.0
ARCHS = arm64
ONLY_ACTIVE_ARCH = YES
SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) GETMAN_PERFORMANCE
```

Save the settings to `/tmp/getman-perf.xcconfig`, then build a fresh bundle.

```sh
XCODE_XCCONFIG_FILE=/tmp/getman-perf.xcconfig fvm flutter build macos --release --no-pub --target tool/performance/app.dart
cp -R build/macos/Build/Products/Release/getman.app /tmp/getman-perf-current.app
python3 tool/performance/run.py /tmp/getman-perf-current.app/Contents/MacOS/getman tool/performance/local-result.json --revision 'describe the exact source revision' --baseline /tmp/getman-perf-before.app/Contents/MacOS/getman
```

For the October baseline, build the same harness against `3ec67025` in an isolated
checkout and copy its bundle to the other path first. The harness's editor
lookup uses existing public widgets and also compiles at that revision.
Do not overwrite a copied bundle; use a fresh destination per build.
The runner records executable/AOT hashes, harness hashes, and (in the final
version) current `lib/**/*.dart` hashes. Build before running; the source hash
map describes the current checkout, not an independently supplied baseline.

Ten fresh-process samples per variant and fixture alternate before/after
order. `--counts 0 --runs 1` is useful for a shorter workload run;
`--skip-workloads` measures startup only. `--sample-editors` adds native stack
sampling for diagnosis; **do not use sampled runs as clean timing evidence**.
For latency and CPU comparisons, keep the machine awake and run without
concurrent builds, tests or benchmarks. Reserve the foreground for these
windows. The separate background memory mode can tolerate other activity.
Report it since system pressure may affect resident memory.

The release and scripting runners share the macOS integration runner’s
lock. Each sample starts only when no other Getman instance is open.
The runner checks again after cleaning up its own process group. If a
different Getman starts during a measurement the run stops and leaves
that instance alone.

## Interactive desktop sessions

Use the release executable built above. The first run activates and resizes
its own windows. The long memory run below uses a separate off-screen
process. Use a fresh output file for each run. Keep original checkpoints
local because they include paths on the test machine.

```sh
app=/tmp/getman-perf-current.app/Contents/MacOS/getman
rev=$(git rev-parse HEAD)
out=$(mktemp -d)
caffeinate -i python3 -B tool/performance/run.py "$app" "$out/launch.json" \
  --revision "$rev" --skip-workloads --counts 0 500 --runs 10 \
  --session --themes classic matrix --idle-seconds 20
python3 -B tool/performance/session_report.py "$out/launch.json" \
  --output "$out/launch-summary.json" --check-startup --check-interactive
caffeinate -i python3 -B tool/performance/run.py "$app" "$out/long.json" \
  --revision "$rev" --background-soak --themes classic --soak-seconds 7200
python3 -B tool/performance/session_report.py "$out/long.json" \
  --output "$out/long-summary.json" --check-soak
python3 -B -m unittest discover -s tool/performance -p 'test_*.py'
```

- **Startup** uses ten fresh processes per fixture on a warm filesystem.
  Each of the 500 restored tabs has a 128 KiB response. Pair process launch
  and Dart workspace readiness within each trial before computing medians.
  Record the first raster separately. Seeding and cleanup are outside timing.
- **Interaction** rotates through 20 tabs, edits the URL 30 times, waits for
  30 distinct loopback responses, cancels three delayed sends and resizes
  the window 16 times. It searches a 32,768-row JSON document with 32,768
  hits, inserts ten characters while Find stays open, then searches and
  refreshes an 8,192-hit response. The runner verifies complete editor text,
  current BLoC state, match counts, marker changes and the cancel result.
- **Timing** starts at a programmatic controller, input or action event.
  Readiness ends at a UI frame in which the expected control or content is
  present. These numbers omit physical input and display latency. Search
  probes set the query directly, excluding the normal 180 ms typing delay.
  Flutter build, raster and total frame timings cover the whole exercise.
- **Idle** waits three seconds, samples the visible app and then hides only
  the benchmark using AppKit. Darwin `ps` measures the child PID's cumulative
  CPU time and resident memory. CPU is a percentage of one core. A 20-second
  window has roughly 0.05 percentage point resolution. Frame counts include
  every Flutter frame, even if a theme skips a particular repaint.
- **Soak** rotates tabs, edits and sends with a three-second pause between
  iterations. A checkpoint roughly every 30 seconds tracks RSS. Compare the
  median for minutes 10–20 with the last ten minutes to reduce sensitivity
  to garbage-collection timing. Sampled RSS can include caches and allocator
  reserves. A passing run alone cannot rule out leaks.
- **Background memory mode** runs the same editor checks with explicit
  Flutter warm-up frames when the OS does not deliver display callbacks.
  The window never needs activation. The runner checks the mounted tree,
  requests and response markers, then measures RSS. The summary excludes
  action latency and idle CPU. It cannot pass `--check-interactive`.
  To measure a long visible session instead, use `--skip-workloads --counts 0
  --runs 0 --session --themes classic --soak-seconds 7200` and leave the
  window visible until the final hidden idle sample.

The report rejects incomplete runs and duplicate launch samples. It omits
machine-local paths and retains hashes, hardware, action counts, nearest-rank
p95 and maximums. `--check-startup` applies the per-fixture medians in
`STARTUP`. `--check-interactive` checks sample counts, medians in `MEDIAN_MS`,
actual window lifecycle, at least ten seconds per idle state and at most
one hidden frame and 1% of one core while hidden. `--check-soak` requires
two hours, at least 180 checkpoints with gaps no longer than 90 seconds,
1,800 completed rounds with matching sends and switches, and median RSS
growth at most 64 MiB. These are regression checks
for the documented release fixture on Apple Silicon.

## Native document core

Build the baseline from `d6068a70` with its own performance entrypoint.
Pass `--documents` to the current runner alongside `--baseline` and set
`GETMAN_PROFILE_STARTUP=1` in its environment. Leave the fixture counts at
their defaults. Only the current executable runs the document workload.
It alternates the in-process Dart reference and Rust implementation across
nine rounds, checks results after timing, and includes worker startup and
data transfer. Line preparation compares initial editor data structures.
Painting, typing and memory after scrolling through every page are separate
questions. The final editor workload includes explicit sleeps and is useful
for inspecting individual frames and timer gaps only.

See [the recorded samples](native-macos.json). All durations are in µs.
Startup arrays follow sample order within each variant. The runner array lists
pairs of window setup and generated plugin registration durations, one pair per
instrumented start. The executable hashes identify the measured binaries.
Memory is expressed in bytes.

For browser verification run `node tool/performance/worker_test.mjs`. For a
real browser, compile `tool/performance/browser_probe.dart` with
`fvm dart compile js -O2 tool/performance/browser_probe.dart -o /tmp/probe/test.js`
in a fresh output directory. Copy `web/processing` beside test.js and serve
the directory over HTTP with an index page containing
`<body><script defer src="test.js"></script></body>`. Expect
`Getman WebAssembly passed`. This exercises the Dart-to-Worker bridge, including
UTF-16 offsets, typed result arrays, JSON, line indices, ranking and UTF-8.

## Repeated editing

Build both revisions with the same `tool/performance/app.dart` driver.
For a comparison against `279ef0ac`, copy the newer driver into the baseline
checkout before building, keeping its original `MyApp(initialSettings: settings)`
call in place of `MyApp.forStartup(initialSettings: settings)`. Supply
`--typing 4 --baseline <previous-executable> --counts 0 --runs 0 --skip-workloads` to `run.py`. Each trial uses an empty
temporary session and a fresh process. The order reverses on every round.

The fixture opens compact and indented versions of a 40,000-item request.
Each version receives nine leading spaces through the actual editor controller
80 ms apart after each frame. Each edit sample times the synchronous call
through listener notification. Timings exclude physical keyboard input.
The driver waits for delayed diagnostics and asserts the exact final tab body.
Use the frame build durations and UI timer gaps for work outside that call.

## Fixtures and definitions

- Startup: empty persisted tabs, or 500 persisted tabs with 128 KiB response
  text each (62.5 MiB). App boot may seed its normal initial tab for the empty
  fixture. Filesystem caches are warm; process launches are fresh. This does
  not measure OS cold-cache launches, Finder clicks or every production theme.
- In runs with `launch_to_dart_us`, the host records wall time just before
  process creation and Dart samples the same clock on entry. Add it per run
  to the two Dart durations for approximate process-to-frame metrics. The
  benchmark now sends first-frame telemetry concurrently with the readiness
  check. Earlier JSON files awaited the HTTP round trip.
- `first_frame_us`: Dart `main` entry to `waitUntilFirstFrameRasterized`.
  `first_frame.host_elapsed_us`: host process launch to receipt of that
  telemetry; includes native startup and loopback reporting overhead. It is
  an approximation above process-to-raster time, not exact native tracing.
- `workspace_frame_us`: Dart entry to tabs/collections readiness plus
  `endOfFrame`. This is a UI frame boundary, **not a raster completion**.
- `max_gap_us`: largest interval between 1 ms timer callbacks on the UI
  isolate; includes scheduling delay, not exclusively CPU work.
- `frames`: raw Flutter build/raster/total timings. Startup reports drain frame
  callbacks for 1.2 seconds; measurements also wait 1.1 seconds before work.
  `elapsed_us` includes the awaited frame boundary, so is not pure CPU time.
- Work: raw JSON containing 40,000 objects with `{{value}}` substitution;
  GraphQL variables containing 80,000 objects; JSON nesting depth 1,000;
  RSA-2048 PEM/key local-file client configuration. Five sequential rounds of
  each. Worker results preserve raw data; serializer correctness is also
  covered by automated tests.
- Editor: the same raw JSON in one line, then pretty-printed across lines,
  opening the actual BODY section. One sample per shape per workload process.
  Observe 600 ms after tab insertion plus frame-callback drain; final harness
  also checks that the real editor is mounted with the complete body. Earlier
  harness versions used the fixed observation interval without this check.
  Final harness additionally opens find on the single line and searches for
  `39999` near its end, asserting that a window no longer than 4,100 characters
  contains the match. The query case includes the 180 ms debounce and waits
  600 ms for the scan and frame; it does not claim pure search CPU latency.
- `--uploads` adds a separate five-round process per build for the empty
  fixture. Dio sends 20 MiB of UTF-8 to a counting adapter. This includes
  encoding and stream consumption, excludes the network, and checks length.
- RSS: process-wide current/peak resident memory, including engine/workers.
  A peak is not a memory leak diagnosis or a per-isolate allocation count.

## Workspace comparison — 2026-12-19

For `workspace-macos.json`, copy the current `app.dart` and `editing.dart`
into an isolated checkout of `9f70e3f3`. Build both bundles as above,
using the same SDK and settings. Run the paired command with the extra
flags `--skip-workloads --uploads` and run both standalone editing drivers.
The compact report keeps launch order, sample number, per-frame build and
raster arrays, memory in bytes and individual workload samples. `base` and
`new` identify the builds by executable and AOT hashes. Host paths, fixture
locations, wall clock timestamps and loopback telemetry are omitted.
`workspace-pilot-macos.json` uses the same format for the prior comparison,
before sorted child lists carried their ordering marker across isolates.

## Submitting workspace searches

Use synthetic data only. For the desktop submission measurement,
prepare 200 tabs with current and previous response text. In four tabs,
attach two 1 MiB buffers each and a 12-hop inspection with 12 headers
per hop. The displayed response also heads its timeline. Time input
construction and `SendPort.send` to a warm isolate, stopping the watch
before waiting for its reply. Assert 200 matches for
`in:tab status:201 "invoice archived" x-recent`. Alternate the original
and projected input, discard 24 pairs and measure 71 pairs twice.

On the development Mac, the original submission medians with 8 MiB
were 1,143 and 910 µs. The projected medians were 113 and 107 µs.
With no buffers or inspection the medians were 94 and 95 µs before,
95 and 96 µs after. These are local measurements of submission alone.

For filter order, use an AOT build with 32 status-200 tabs containing
256 KiB of uppercase text each. Over 21 alternating samples after eight
warm-up pairs, `missed status:4xx` took a median 21,380 µs before and
12 µs after. A single phrase at the end of one response with a passing
`status:2xx` filter still required a full scan, about 21.5 ms in both.
Use matching and excluded rows as regression tests. Timing depends on
the machine and the contents.

## Browser search responsiveness

Compile the synthetic probe with
`fvm dart compile js -O2 tool/performance/workspace_search_web.dart -o /tmp/getman-search.js`.
Load the result in an empty local HTML page with
`<body><script src="getman-search.js"></script></body>` in the same directory.
Keep the page in the foreground. The title becomes `done` or `error` and
the page shows the samples or failure. The probe needs no network access.

Each run alternates a synchronous scan and the web dialog's search job,
checks the order of the 16 expected matches, discards two pairs and reports
seven. The 64 tabs each have three 256 Ki UTF-16 code unit strings with
mixed-case Unicode and emoji, plus a short JSON wrapper. The last field
of the third response on every fourth tab contains the phrase.

On the development Mac in headless Chrome the median time to the first
timer tick fell from 249.1 to 4.1 ms. The median longest gap fell from
249.1 to 11.6 ms. Total search time went from 248.9 to 255.7 ms. A timer
tick measures when the event loop can run other tasks. Physical input,
rendering and the initial search debounce are outside this measurement.
A single expensive record can still occupy the browser until it finishes.

## Retained evidence

All samples are retained; there is no outlier filtering. Do not infer p95
from five workload rounds or a single editor sample.

| File | Meaning |
|---|---|
| `baseline-macos.json` | 10 empty startups and five pure-work rounds at `3ec67025`; **incomplete** because opening the huge single-line editor exceeded 120 seconds. The initial runner did not annotate this failure in JSON. No completed editor measurement exists in this file. |
| `baseline-populated-macos.json` | 10 populated baseline startups, complete. |
| `after-v1-macos.json` | Text-body worker + bounded highlighting; 10 alternating startup pairs per fixture, five work rounds and one editor sample per shape. |
| `diagnostic-v1-macos.json` | Native stack sampling run. Diagnostic only. |
| `after-v2-macos.json` | Additionally prepares controller lines off the UI isolate. |
| `after-v3-macos.json` | Additionally limits rendered single-line length. |
| `before-windowed-find-macos.json` | 10 alternating startup pairs per fixture, workloads, readiness validation and the find-open diagnostic that exposed the 505 ms stall. |
| `final-attempt-foreground-failure*.json` | Two incomplete attempts where AppKit activation was rejected. Excluded from successful-startup comparisons, retained as failures. Retrying the activation request after raster telemetry allowed subsequent runs to finish; a launch-readiness race is the suspected cause. |
| `final-macos.json` | Includes the windowed-find guard and all other runtime changes; successful startup pairs, workloads, full editor readiness and tail-match validation. |

The intermediate labels identify incremental working-tree states, not Git
commits. Their binary/harness hashes distinguish those states, but binaries and
native stack samples in temporary directories are not durable artifacts.
See [the performance report](../../docs/PERFORMANCE.md) for findings and limits.

## Synchronous editing costs

Run `fvm dart compile exe tool/performance/editing.dart -o /tmp/getman-editing`
and execute the resulting binary. The 21 samples cover renaming a leaf and
sorting 200 folders of 250 leaves, replacing 4,096 variable tokens, and
ranking a common query against 50,000 indexed labels. These isolate the
algorithms from widget work and isolate startup. Use the same driver for
both revisions. See [the report](../../docs/PERFORMANCE.md).
