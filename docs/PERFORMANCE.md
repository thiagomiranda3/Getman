# Performance: profiling Getman

Getman uses worker isolates for several CPU-heavy operations and narrowly gates
BLoC rebuilds. This is not a guarantee of zero stalls: `async` and debouncing
alone do not move CPU work off the UI isolate. This document records the
remaining risks and a repeatable profiling procedure.

## Deleting on a long line — 2027-01-01

A local controller probe held Backspace or Delete for 32 deletions
on a 2 MiB ASCII line. Before grouping, Undo could reach 33 distinct
line texts including the current one, totaling 69,205,488 code units.
After grouping, two remained, totaling 4,194,272 units. Separate
keypresses still left 33 distinct texts. This counts reachable text,
not process memory. A single deletion on this deliberately extreme
line still took about 12–13 ms in the debug VM and 94 ms in Chrome.
Grouping bounds the number of revisions per hold. It does not remove
the work of editing the current line.

## Checking unresolved names after URL edits — 2027-01-01

`UnresolvedVariableCollector.collectLarge` can reuse the active editor’s
token extraction while the body stays identical. Each edit still checks
the current URL, headers and variables. To repeat the comparison, keep
a single raw body and alternate two calls per round, reversing the order
each round. Pass a fresh document set to one and reuse a single set for
the other. Change only the URL and check the names returned each time.

These VM debug measurements count microseconds from the collector call
through the result. Each value is the median of 15 pairs after three
warm-up pairs. The ASCII bodies repeat `{"id":1,"ok":1},` or
`{"x":"{{name}}"},` to the last whole record. The arrival of a new
body still incurs its first scan. These times exclude the debounce,
widget rebuilds and rendering.

| Body units | Expected names | Fresh scan (µs) | Reused scan (µs) |
|---:|---|---:|---:|
| 262,144 | None | 734 | 25 |
| 4,194,304 | None | 9,329 | 41 |
| 262,140 | name | 850 | 35 |
| 4,194,291 | name | 10,696 | 42 |

In Chrome, checking for an opening pair of braces took 225 µs for
64 Ki units of alternating `{_` and 925 µs at 256 Ki units. These
are synthetic medians, with four searches per sample. Limit the
synchronous browser check to 128 Ki units. Larger documents go
straight to the existing worker.

## Single-line JavaScript editing — 2027-01-01

The script editor uses synchronous highlighting. Clipping a long line
in layout still leaves the earlier tokenization cost. For lines over
2,048 UTF-16 units, keep the plain span for that line. Shorter lines,
including a line shortened by Undo, still use the JavaScript highlighter.
This has no effect on parsing, execution or the JSON editor.

The table shows milliseconds for one replacement and a widget pump,
the median of seven edits after warm-up. Each synthetic ASCII line
declares an array. Dense entries repeat a small object with two fields.
Descriptive entries have a variable ID and a longer message. These are
debug widget measurements on a shared host. They include the editor
and exclude rasterization. Use them to compare paths, never as release
frame times.

| Input | Size | VM before | VM after | Chrome before | Chrome after |
|---|---:|---:|---:|---:|---:|
| Dense | 3 KiB | 21.72 | 2.18 | 47.0 | 4.2 |
| Dense | 4 KiB | 28.11 | 2.35 | 65.4 | 4.1 |
| Dense | 8 KiB | 66.47 | 2.83 | 170.6 | 5.1 |
| Dense | 32 KiB | 646.24 | 3.52 | 1,656.7 | 6.8 |
| Descriptive | 3 KiB | 6.00 | 2.02 | 12.9 | 4.6 |
| Descriptive | 4 KiB | 7.74 | 2.04 | 16.1 | 4.1 |
| Descriptive | 8 KiB | 15.19 | 2.56 | 30.5 | 5.2 |

Pasting the dense 32 KiB line into the empty editor took 718.62 ms
before and 2.51 ms after in the VM, 1,644.4 ms before and 6.5 ms
after in Chrome. Dense lines near the cutoff still have a cost. For
example, a 2 KiB line with highlighting had a 30.5 ms median in Chrome.

Run the optional probe below. Add `--platform chrome` for the browser.
Leave out the define for the deterministic correctness checks only.

```sh
GETMAN_TEST_STDIO=1 fvm flutter test --no-pub --concurrency=1 --reporter expanded \
  --dart-define=GETMAN_MEASURE_SCRIPT_KIB=64 \
  test/features/scripting/presentation/script_highlight_test.dart
```

## First size lookup — 2027-01-01

The response reader already knows how many bytes reached the decoder.
Use that count for live text with no declared length. Older snapshots
still need a UTF-8 estimate. Count code units and surrogate pairs directly
to avoid allocating a second multi-megabyte buffer.

Median microseconds for a fresh response after one warm-up and nine
samples per path, using 2 MiB of input and no Content-Length.

| Runtime | Input | Previous UTF-8 encode | Live byte count | Snapshot estimate |
|---|---|---:|---:|---:|
| VM | ASCII | 4,177 | below resolution | 923 |
| VM | Latin-1 | 12,180 | below resolution | 1,860 |
| VM | UTF-8 | 4,240 | below resolution | 1,378 |
| Chrome | ASCII | 76,800 | below resolution | 10,000 |
| Chrome | Latin-1 | 167,000 | below resolution | 9,000 |
| Chrome | UTF-8 | 78,000 | below resolution | 5,300 |

All six live medians read zero at the clocks' resolution. The Latin-1
sample is 2 MiB on input and 4 MiB when re-encoded as UTF-8. The
snapshot path simulates a restored string in memory. These debug tests
measure only the first size lookup with other tests running on the host.
They exclude transfers, decoding, disk and rendering. Use them to
compare paths, never as release frame times or CI thresholds.

```sh
GETMAN_TEST_STDIO=1 fvm flutter test --no-pub --reporter=expanded --dart-define=GETMAN_MEASURE_SIZE=true test/features/tabs/response_size_test.dart --plain-name='first read measurement'
```

Repeat with `--platform chrome` for the browser.

## Matrix idle scheduling — 2027-01-01

Matrix rain advances 20 times a second. On a stationary desktop the
original clock still woke Flutter on every display refresh. Measure
scheduled Flutter frames separately from changes to the painted image.
Two diagnostic runs of the first timer recorded 778 and 772 frames for
400 and 401 rain paints. The clock could wake after 33 ms, deliver an
unchanged index and wake again one refresh later.

[Measurements in trial order](../tool/performance/matrix-idle-macos.json)
cover two blocks of six foreground macOS release sessions on the same
M3 Max at 2× scale. Each session exercised the editors, then spent 20
seconds visible and another 20 hidden. The build that ran first
alternated between pairs within each block. The intermediate binary links the two blocks.

| Block | Clock | Visible frames in each trial | CPU, % of one core | Median CPU |
|---|---|---|---|---|
| 1 | Original | 1,159 / 1,159 / 1,159 | 11.047 / 10.496 / 10.847 | 10.847 |
| 1 | First timer | 399 / 774 / 778 | 4.498 / 7.797 / 8.197 | 7.797 |
| 2 | First timer | 399 / 399 / 776 | 5.398 / 4.698 / 7.946 | 5.398 |
| 2 | Final timer | 418 / 399 / 418 | 5.348 / 4.748 / 6.697 | 5.348 |

All 12 runs passed the interactive checks. Hidden windows recorded zero
frames and at most 0.05% of one core. One additional first-timer run
lost focus during its visible sample. It failed validation and was
repeated. The final clock reduced the spread of frame counts. The CPU
medians within block 2 were close and the ranges overlap. These samples
do not estimate battery life or performance on other systems.

Use the [desktop session runner](../tool/performance/README.md#interactive-desktop-sessions)
with `--counts 0 --runs 0 --session --themes matrix --idle-seconds 20`
and `session_report.py --check-interactive`. Compare release builds with
the same harness. See `matrix_motion_test.dart` for the separate clock
tests at seven refresh rates and three start offsets.

## Repeated requests, dense searches and desktop startup — 2026-12-31

An arm64 release build ran on macOS 27.2.1, Apple M3 Max, 14 CPU cores,
36 GiB, scale 2.0. The [desktop exercise](../tool/performance/README.md#interactive-desktop-sessions)
uses a new local profile, mounted editors and a loopback server. The
[earlier build](../tool/performance/session-before-macos.json) used
`fce4ac52` with the probe. The [candidate](../tool/performance/session-current-macos.json)
includes the first workspace and editor changes for 1.20.0. The summaries
identify the binaries and probe by hash. These measurements span several
changes and cannot isolate their individual contributions.

| Action to UI frame, ms | Classic before | Classic after | Matrix before | Matrix after |
|---|---:|---:|---:|---:|
| Open 32,768-row request | 22.41 | 27.86 | 27.50 | 27.19 |
| Find 32,768 occurrences | 4,362.66 | 21.84 | 4,379.68 | 22.84 |
| Insert with Find open, median of 10 | 112.15 | 3.77 | 112.85 | 4.17 |
| Find 8,192 occurrences in the response | 285.20 | 15.96 | 285.65 | 14.99 |
| Send again and refresh those matches | 332.43 | 31.91 | 348.58 | 31.99 |

Each open, search and refresh has a single observation per theme and build.
Find receives its query directly, excluding the 180 ms typing delay. The
timer stops at the UI frame. It excludes physical input and display latency.
The [intermediate build](../tool/performance/session-delayed-macos.json)
opened the document in 41.53 and 42.65 ms. Waiting a frame for external
replacements added latency. [A second build](../tool/performance/session-interim-macos.json)
limited that delay to local edits but could still postpone a simultaneous
restore. The candidate consumes its own notifications in order for each
input independently. Its single Classic opening took 5.45 ms longer than
the earlier build. The harness checks all ten insertions in both the
controller and the tab, plus the final match count.

On the candidate the tab became usable in a median 16.51 / 16.54 ms
(Classic / Matrix, 20 switches). A loopback result took 14.89 / 14.86 ms
from the BLoC update to a frame showing its unique marker (30 sends).
Cancel took 15.05 / 13.51 ms (three trials) and window changes took
33.17 / 33.06 ms (16 trials). Flutter's total frame time at p95 was
8.55 / 9.18 ms across the exercise. Frame timings alone miss blocking work
between frames, so the action timings are the primary editing measures.

| Fresh process, warm filesystem | First raster, ms | Workspace, ms | Workspace p95, ms | RSS, MiB | Peak RSS, MiB |
|---|---:|---:|---:|---:|---:|
| Empty | 277.88 | 317.90 | 445.51 | 167.16 | 168.88 |
| 500 tabs with 128 KiB each | 276.47 | 346.28 | 380.88 | 296.68 | 357.41 |

Medians unless specified, ten launches per fixture. The nearest-rank p95
here is the largest of ten. Background build work overlapped part of the
earlier launches, so use these absolute candidate values for local budgeting.
The [budget checks](../tool/performance/session_report.py) allow 600 / 780 ms
to the workspace and 230 / 400 MiB resident for the two fixtures respectively.

During 20 seconds of visible idle time, Classic produced zero frames at
0.15% of one CPU core and Matrix produced 1,159 frames at 10.65%. Once
hidden, both recorded zero frames, with CPU at 0.00% and 0.05% respectively.
This is a single interval per state and theme.

### Repeat check after integration

A [separate release build](../tool/performance/session-confirmation-macos.json)
included the input guards and the updated search and suggestion controls.
It passed `--check-interactive` in Classic and Matrix. In that order, a
32,768-match search took 22.68 and 22.80 ms. Median insertion with the
search open took 4.41 and 3.57 ms. A response search took 11.86 and
15.26 ms. Refreshing it on the next send took 32.12 and 32.22 ms. Each
theme ran once, with ten edits in the open document. This check used the
original Matrix clock. Idle CPU was 0.10% of one core for Classic and
11.84% for Matrix. Both recorded zero frames while hidden.

### Two-hour memory check

The [background session](../tool/performance/session-soak-macos.json) used
the same Mac, Classic, a disposable profile and an earlier editor build
(`97969c0f`). Across 7,201.92 seconds it completed 2,376 rounds of changing
tabs, editing the URL and sending a loopback request with 20 tabs open.
All 239 memory samples arrived within 30.55 seconds of the preceding one.
Median resident memory fell from 178.45 MiB during minutes 10–20 to
175.09 MiB during the last ten minutes. The highest sample was 209 MiB.
The run passed the +64 MiB growth limit in `--check-soak`.

The driver requested frames explicitly. AppKit did not report a foreground
state. Only memory and completed operations count here. The separate visible
sessions above measure latency and idle CPU. Other development work ran on
this Mac during the two-hour check. A stable sample cannot rule out leaks in
other workflows or over longer periods.

### JSON suggestion scheduling in Chrome

A headless Chrome development probe used a 900,012-unit JSON body with
100,000 rows and a caret near the end. The earlier context scan took a
median 31.5 ms of continuous browser work, excluding caret lookup. One
instrumented pass of the new editor split the lookup and context scan
across 11 frames, with 1.8–3.5 ms of work in each. This trades a longer
wait for the suggestion for more opportunities to paint and process input.
A new edit can interrupt a pending scan. These are development timings for
the reader only. They exclude dictionary learning, layout and user input
latency. The 3 ms target is checked between blocks and can be exceeded.

### Learning JSON names during editing

Two temporary Chrome DDC probes used synthetic JSON. The first measured the
widget pump that fires the 200 ms debounce, with a real editor and Cubit and
an in-memory repository double. Four insertions per body gave the following
ranges in milliseconds. The continuation column is the p95 of later pumps
for the revised reader.

| Document | Before | After | Continuation p95 |
|---|---:|---:|---:|
| 936,011 UTF-16 units, 26,000 objects | 74.6–77.1 | 5.4–6.8 | 5.8 |
| 800,011 units, 100,000 objects | 93.0–97.7 | 5.6–6.1 | 6.3 |
| 638,901 units, 50,000 distinct names | 93.3–95.6 | 5.6–6.0 | 5.9 |

The browser gets time between slices. Finishing takes longer in the
distinct-name case, up to 558 ms across several pumps. A later edit can
cancel that work before the dictionary changes.

The second probe passed counts to a disposable Hive repository. The table
shows the median of the largest timer gap in each run and the median time
through storage, in milliseconds, over three runs after warmup. The large
inputs had 50,000 candidates. The last two cases used shuffled names.

| Input | Gap before | Gap after | Total before | Total after |
|---|---:|---:|---:|---:|
| One name in a full dictionary | 10.3 | 2.1 | 68.8 | 2.3 |
| First paste, alphabetical | 87.3 | 14.5 | 138.3 | 102.5 |
| All candidates discarded | 86.0 | 7.2 | 143.7 | 30.4 |
| Full replacement, reverse order | 97.7 | 19.8 | 248.4 | 228.6 |
| First paste, shuffled | 199.6 | 12.4 | 330.1 | 194.4 |
| Mixed frequencies | 202.9 | 18.4 | 371.7 | 402.1 |

Changing one name wrote one record, down from 2,000. When no name survived,
the new implementation skipped writing entirely. Sorting in smaller batches
can extend the total time, especially with mixed frequencies. The checks
compared rank and counts after reopening. These probes isolate different
stages. Neither measures production frame rate or key-to-paint latency.

## Reusing the current response

In the response widget tests, temporary counters recorded each request
to prepare a document. Each run used the same synthetic text, with the
file picker and clipboard intercepted in memory. These counts measure
work requested by the viewer. They do not measure latency, CPU or native
memory. No counter or document cache is shared between users or tabs.

| Exercise | Previous count | With the current document cached |
|---|---:|---:|
| Pretty formatting | 4 | 1 |
| Text line indexes | 5 | 2 |
| Tree decodes | 2 | 1 |
| Chunk indexes for preview, expanded body and two queries | 5 | 2 |
| Large format starts after three replies and one preference change in a frame | 4 | 1 |

The first three rows follow one 126,018-code-unit JSON object with 14,000
short strings through Pretty, Tree, Pretty, Raw, Pretty, Tree, Pretty.
Each mode finished before the next. The indexes belong to the original
and formatted text. A different response gets a fresh cache. The large
body case used 1,200,010 code units. After expanding and scrolling 3,200
logical pixels, opening Find, editing two one-match queries and pressing
Escape, the scroll position returned to 3,200 (previously 0). The final
case used three distinct 524,309-unit bodies. The last response won.

The permanent tests in [response_body_view_modes_test.dart](../test/features/tabs/presentation/widgets/response/response_body_view_modes_test.dart)
check document identity, reading position, Undo isolation and which body
is copied or saved across view changes and repeated sends. The editor
can retain its immediately preceding value until the next notification.

## Repeated collection and command searches

Use `collections_list_test.dart` and `command_palette_test.dart` for the
behavior checks. These local widget comparisons used synthetic rows,
one warm-up and five cycles. Times below are debug observations with
virtual debounce time. They exclude rasterization and are unsuitable
as release latency targets.

- Generate 40 folders with ten groups of 25 requests each. Reverse sibling
  order, rotate five methods, add an example every eighth row and a tag
  every thirteenth. With all URLs on `api.example.test`, refining
  `a` → `ap` → `api` retained the same results. Tree layout previously
  recalculated 10,440 row measurements per step. With the same projection
  it recalculated zero. For the ten refinement steps, the upper median
  from editing the controller through a 225 ms virtual pump went from
  37.4 to 7.7 ms. The initial broad search still scans the whole collection.
- An equivalent 100-request run (two folders and two groups each) went
  from 35.6 to 6.5 ms. A separate differential check matched 3,520
  queries against the previous filter, including private tags, Unicode,
  widening a query and replacing nodes.
- Open the palette with 10,000 saved requests in groups of 25 and 2,000
  history rows. Type `order`, pump 41 ms, then press Enter and numpad
  Enter while ranking. Counting invocations at the worker boundary gave
  three rankings before and one after in every run. Only the latest
  submission can open a result. No latency improvement is inferred from
  the number of jobs.

## Large request editing and local restoration — 2026-12-19

[Raw samples](../tool/performance/typing-macos.json) compare `279ef0ac` with
the updated build on the same Mac in arm64 release mode, alternating order
and using fresh processes. Each editor session opens compact and indented
versions of a 40,000-item request containing repeated `{{value}}` references.
See [reproduction steps](../tool/performance/README.md#repeated-editing).

| Metric (ms) | Before | After |
|---|---:|---:|
| Compact JSON, longest opening build | 29.56 | 11.11 |
| Compact JSON, synchronous insert | 0.56 | 0.54 |
| Compact JSON, largest timer gap during edits | 13.46 | 8.87 |
| Indented JSON, longest opening build | 28.23 | 6.63 |
| Indented JSON, synchronous insert | 36.99 | 1.29 |
| Indented JSON, largest timer gap during edits | 38.35 | 3.15 |

The indented document has 200,004 lines. Values are medians across four
sessions per build. Synchronous insert timings pool all 36 calls per format
and build, from controller entry through synchronous listeners. Each call
inserts one space near the beginning. The driver checks the final body in
the tab state. Physical keyboard, IME and display latency were not measured.
Frame builds and the UI timer include work outside the insert call. The
timer also covers debounced diagnostics after the last edit.

Repeated variable checks now use a Rust worker to discard duplicate token
spellings before applying the existing resolver. The controller listeners
reuse a single joined string per edit. Adjacent untouched pages come from
one source slice. Publishing a complete request still requires a string
proportional to its size.

| Metric (ms) | Empty before | Empty after | 500 before | 500 after |
|---|---:|---:|---:|---:|
| Process to first raster | 334.21 | 298.34 | 318.89 | 319.43 |
| Process to workspace | 392.90 | 353.08 | 409.79 | 423.32 |
| Dart entry to workspace | 83.16 | 76.30 | 121.18 | 114.72 |
| Longest frame build | 9.92 | 14.11 | 7.95 | 8.13 |
| Largest UI timer gap | 22.49 | 34.00 | 53.72 | 53.53 |

The launch figures use eight fresh processes per cell, warm filesystem
caches and the same synthetic profiles as the previous run. Local sessions
start loading collections and tabs before the shell mounts. Connected
workspaces retain their original ordering to preserve the disk import.
Starting these reads earlier reduced the median Dart-to-workspace interval
by about 6–7 ms in this sample. The empty profile built more UI together
in its first shell frame and had a higher peak timer gap. Total time for
500 tabs increased by about 14 ms. A prior eight-pair trial had varied in
the other direction (447 to 440 ms). Pre-Dart variability dominates the
difference. There is no reliable acceleration of large-session launch here.
The storage worker still reads the full persisted tab models.

## Native document core and parallel startup — 2026-12-19

The [recorded release samples](../tool/performance/native-macos.json) compare
the current build with `d6068a70` on Apple Silicon. See the
[reproduction steps](../tool/performance/README.md#native-document-core).
Ten launches per cell alternated builds with warm filesystem caches. Each
sample starts a new process. The workspace boundary is a completed Flutter
frame with tabs and collections loaded. The first raster can show the themed
progress screen. Values are medians in milliseconds.

| Metric | Empty before | Empty after | 500 before | 500 after |
|---|---:|---:|---:|---:|
| Process launch to Dart | 333.28 | 302.72 | 333.33 | 297.72 |
| Process launch to first raster | 357.11 | 327.62 | 361.48 | 324.37 |
| Process launch to workspace | 440.12 | 395.81 | 463.23 | 457.98 |
| Dart entry to workspace | 106.83 | 105.85 | 135.04 | 135.40 |
| Longest frame build per launch | 9.85 | 9.56 | 8.50 | 8.10 |
| Largest UI timer gap per launch | 54.52 | 57.95 | 56.69 | 60.36 |

The change in launch time is dominated by variation before Dart entry.
The post-entry times barely moved and the largest timer gaps increased by
3–4 ms. This run provides no evidence of a consistent cold-start speedup.
In the Mac runner, window setup including controller construction took
44.74 ms and generated plugin registration took 0.105 ms (medians). Plugin
registration therefore stays in its current order. The startup gate waits
for session open errors before mounting the workspace.

For the six document jobs below the same release process alternated Dart and
Rust nine times. The measurements include data transfer and isolate startup.
The line index defers creation of line objects until the editor reads them.
Its timing ends at the initial data structure and excludes layout and painting.

| Task | Dart | Rust |
|---|---:|---:|
| Format JSON with 40,000 objects | 66.24 | 20.23 |
| Prepare the formatted document for editing | 251.72 | 14.45 |
| Compare two sets of 900 different lines | 2.94 | 1.07 |
| Index 4 Ki character chunks | 0.11 | 8.88 |
| Find a substring in compact JSON | 5.00 | 7.82 |
| Rank 50,000 command labels | 3.84 | 4.89 |

The full editor workload recorded a 30.42 ms longest build when opening
200,004 lines and 33.43 ms with a single long line. These are individual
observations, both over a 60 Hz frame budget. Applying controller state and
text layout still need attention. Opening Find and locating the first match
on that long line had longest builds of 2.47 and 2.09 ms respectively.

Desktop calls native functions from isolates. For chunk boundaries, substring
search and command ranking, the Dart isolates were faster across these inputs,
so desktop keeps them. The [Flutter isolate guide](https://docs.flutter.dev/perf/isolates)
explains why `compute` on the web still uses the main event loop. A dedicated
[Web Worker](https://developer.mozilla.org/en-US/docs/Web/API/Web_Workers_API/Using_web_workers)
runs these jobs with WebAssembly, filters large response trees, and handles
large text encoding and decoding. The Worker returns transferable typed buffers
where applicable. Input strings and some results still cross a message port.
Blocked scripts, rejected jobs and timeouts can select the Dart fallback.

The benchmark covers one Mac. The optional desktop `--keep-running` mode
minimizes the window to reuse the same process and consumes memory while
minimized. No resident restore timing is included. Tab and panel stores still
load whole saved models. A future on-demand store must preserve inactive
bodies across saves, undo, duplication, backup and MCP access. Moving the
journal and script trust store to first use avoids a data migration.

## Workspace and editor measurements — 2026-12-19

Compared with `9f70e3f3` in macOS arm64 release builds using Flutter 3.50.3.
[Reproduction steps](../tool/performance/README.md) and
[measurements](../tool/performance/workspace-macos.json) cover 40 fresh
processes, alternating build order, ten launches per column. Each large
fixture holds 500 tabs with 128 KiB of response text each. OS caches were warm.

Values are medians in ms unless labeled otherwise. Process durations sum
the launch and Dart intervals **per sample**. The workspace boundary is the
end of a frame after tabs and collections load. The first raster can show
the themed progress indicator. Neither measures a user's first keystroke.
Frame percentiles use nearest rank on pooled frames for each column.

| Metric | Empty before | Empty after | 500 before | 500 after |
|---|---:|---:|---:|---:|
| Process launch to Dart entry | 299.34 | 288.00 | 305.00 | 283.50 |
| Process launch to first raster | 323.20 | 313.52 | 330.80 | 309.56 |
| Dart entry to first raster | 24.44 | 24.04 | 26.93 | 26.52 |
| Process launch to workspace frame | 402.11 | 365.96 | 552.20 | 426.30 |
| Slowest launch to workspace frame | 441.80 | 435.26 | 665.90 | 515.06 |
| Dart entry to workspace frame | 103.84 | 98.68 | 239.03 | 127.61 |
| Longest build per launch | 9.29 | 9.40 | 96.03 | 8.23 |
| Slowest build across all launches | 15.99 | 15.73 | 109.84 | 8.66 |
| Build p95 across frames | 6.35 | 6.64 | 16.73 | 7.43 |
| Raster p95 across frames | 9.02 | 8.97 | 7.26 | 5.66 |
| Largest UI timer gap per launch | 52.14 | 48.82 | 97.57 | 56.80 |
| Largest UI timer gap across launches | 56.60 | 59.19 | 111.55 | 62.06 |
| Resident memory (MiB) | 174.48 | 172.97 | 362.73 | 305.64 |
| Peak resident memory (MiB) | 175.23 | 174.62 | 401.88 | 356.98 |

The biggest avoidable build came from starting every tab chip at zero width.
The horizontal list kept asking for more children to fill the viewport.
Restoring full-width chips lets Flutter build just the visible range and
cache extent. Removing the editor crossfade also makes the first workspace
frame visible without waiting for its opacity animation.

| Workload (median ms) | Before | After |
|---|---:|---:|
| 20 MiB UTF-8 upload, largest UI timer gap | 77.312 | 2.366 |
| 20 MiB UTF-8 upload, elapsed through frame | 79.802 | 47.394 |
| Rename and sort a leaf among 50,000 requests | 8.462 | 0.395 |
| Replace 4,096 occurrences of a variable | 238.420 | 1.142 |
| Rank 50,000 indexed labels for a common prefix | 8.777 | 2.903 |

Uploads use a counting adapter, five rounds per build, with no real network.
Offloading UTF-8 encoding prioritizes responsiveness over total latency.
A [prior run](../tool/performance/workspace-pilot-macos.json) before the
collection sort marker change showed a similar drop in UI gaps (61.1 to
3.4 ms) but a longer overall upload (64.5 to 79.0 ms). The elapsed times
include the next frame and varied between runs. Do not infer a network
throughput gain. In that run the empty workspace was nearly unchanged
(371 to 368 ms), while the 500-tab workspace went from 517 to 399 ms.

The last three rows are standalone AOT algorithms with 21 samples each.
They exclude rendering, spawning workers, transferring input and persistence.

### Limits and next measurements

- The empty workspace still spends most of the launch before Dart entry.
  Trace native loader, plugin registration and engine initialization separately
  before attributing a change in this interval to Dart code.
- The synthetic sandbox skips production path lookup, automatic updates and
  real workspace bookmarks. Measure cold filesystems, slow volumes and real
  network uploads separately. Timer gaps include OS scheduling, AppKit
  activation and frame waits. A gap alone cannot identify a busy function.
- [Flutter isolates](https://docs.flutter.dev/perf/isolates) provide parallel
  execution on native targets. Web `compute` shares the UI event loop.
  [Sending mutable data](https://api.dart.dev/dart-isolate/SendPort/send.html)
  can cost time proportional to the object graph. Keep port messages small
  and profile large imports, search catalogs and variable indexes separately.

## Timeline instrumentation

Key pipeline spans are wrapped with `dart:developer` Timeline events (see
`lib/core/utils/perf_trace.dart` — `traceSync` / `traceAsync`). These are
no-ops in release builds, so they're free to leave on the hot path.

Current spans:

| Event | Where | What it covers |
|---|---|---|
| `startup.settings` | `main` | minimum persisted appearance before first frame |
| `startup.services` | `main` | feature stores, migrations, DI and workspace bookmark alongside the first frame |
| `send.request` | `SendRequestUseCase` | URL/auth/body assembly + the network round-trip |
| `send.recordHistory` | `SendRequestUseCase` | best-effort history write |
| `tabs.putTab` | `TabsBloc._flushDirtyTabs` | debounced incremental tab persistence |

## How to profile

```
fvm flutter run -d macos --profile
```

Open DevTools → **Performance**. Record while exercising each scenario, then
check the **UI** track for frames over budget (~16 ms) and the **Timeline
Events** for the spans above:

1. **Large response + JavaScript scripts** — send a request returning a multi-MB
   JSON body with post-response lookups/assertions. QuickJS runs off the UI
   isolate; the UI thread should not spike. See [scripting verification](architecture/scripting-verification.md)
   for measured runtime costs and remaining app-wide benchmarks.
2. **High-rate stream** — connect an SSE/WebSocket source that emits rapidly.
   Frames coalesce (~1 emission per 16 ms window); the live panel should scroll
   without dropping frames.
3. **Cold start** — relaunch with real data (large `tabs.hive` / `history.hive`).
   Only settings gate the loading window. The native storage worker opens
   feature boxes alongside the first frame. Cookies hydrate before request
   controls are exposed. QuickJS loads lazily on the
   first nonempty script.
4. **Rapid edits** — create/rename/move collections, edit environments, trigger
   `Set-Cookie` responses. Environments/cookies persist per-key (no whole-list
   rewrite); collections persist immediately; workspace mirror writes are debounced.
5. **Splitter drag + search typing** — dragging the split divider relayouts the
   panes without rebuilding the editors. The command palette filters small
   catalogs immediately and ranks large searches after a 40 ms pause in a
   worker. Only labels and ranked positions cross the isolate boundary.

If a scenario shows a UI-isolate stall, capture the offending Timeline span and
open an issue with the trace.

## Audit — 2026-10-31

### Implemented

- **First frame:** settings only before `runApp`; feature stores, migrations,
  cookie hydration and workspace access follow the themed first frame. A failure
  remains visible. MediaKit loading moved from `main` to first playback.
- **Workspace:** whole native read/write operations run in an isolate, including
  JSON serialization, recursive scans and reconciliation. Flush/suspension and
  atomic-file semantics remain in force.
- **Git:** filesystem existence and identity checks are asynchronous (network
  mounts can stall even a seemingly tiny stat call).
- **Responses:** UTF-8/Latin-1 decoding above 64 KiB runs in a worker, with a
  cancellation check before publishing the result.
- **Import/export:** large Postman/OpenAPI parsing and text decoding use workers;
  Postman/API-doc export serialization uses workers. Export reuses encoded bytes.
- **Native persistence:** a persistent isolate owns all ten feature boxes.
  Repository RPC moves box decoding, legacy migrations, model conversion,
  history dedup/sorting and write serialization off the UI isolate. Settings
  stay UI-side. Existing file formats, caps, watcher semantics and boot cookie
  hydration are preserved; close drains accepted writes, and the exit guard
  awaits a storage flush after debounced saves. Media buffers and transient
  script state are stripped before sending tabs across the port. Details and
  the `IsolatedHive`/`HiveObject` constraint are in
  [storage ownership](architecture/persistence-hive.md#storage-ownership).

### Remaining risks and measurement priorities

| Priority | Evidence in current code | Next change / measurement |
|---|---|---|
| P1 | Native feature persistence now has a worker, but settings and live cookie matching remain UI-side. RPC copies mutable graphs, and one FIFO owner can queue behind a large collection write. | Profile huge collections/headers and write bursts; consider bounded batches or incremental snapshots if transfer costs or queue depth exceed budget. Keep feature boxes exclusive to their owner. |
| P1 | Controller application, multiline layout, body completion and unresolved-variable scans can still execute UI-side. | The measured huge-line find stall now uses bounded search windows. Further profile typing/paste/Beautify and theme changes, not just initial open. Moving parsers alone does not move Flutter layout; simply truncating controllers would corrupt requests. |
| P1 | Collection sorting/filtering, command-palette matching, script protocol encoding/validation and MCP JSON have not been covered by the release corpus below. | Profile large collection counts and protocol payloads before choosing batching, indexes or more workers. Large raw/GraphQL preparation now has a worker, but small input expanding through very large environment values remains a risk. |
| P2 | `dio_adapter_config_io.dart` uses synchronous `SecurityContext.useCertificateChain/usePrivateKey` at configuration and WS connect. Local synthetic certificate setup measured a small delay; slow filesystems and larger chains remain untested. | Defer a transport-owner redesign on the evidence available. Async file loading plus a transport isolate may be appropriate if those cases exceed budget. SecurityContext/socket objects cannot simply be sent with `compute`; preserve errors and config/cancellation ordering. |
| P2 | JSON prettification can expand deeply nested input; isolates share the process memory budget. Depth 1,000 kept the UI responsive in this corpus, but there is no total output/memory bound. Response caps are per response, not across all tabs/history. | Test output growth and total-memory pressure, then add explicit user-facing fallbacks before claiming robustness to arbitrary input. |
| P2 | `compute` is synchronous on Flutter web; engine startup, native plugin registration, fonts, GPU/raster work and OS scheduling are outside these Dart workers. | Measure the remaining browser fallbacks, import/export and storage separately from the document Worker. Profile cold starts on each target. |

The 64 KiB cutoff is an engineering starting point, not a measured guarantee on
all hardware. Worker startup/message copying have costs, so trivial operations
should stay local. Widgets, controllers and painting must remain on the UI
isolate. More worker isolates are not automatically faster.

### Measurement acceptance

Record separate values for process launch → first rasterized frame and launch
→ usable workspace. `startup.settings`/`startup.services` are partial Dart spans,
not a substitute for process-to-frame measurement. Compare the base commit and
this revision with the same SDK, profile/release mode, machine and isolated data
fixtures (empty; many tabs/history; large collections). Repeat cold and warm
launches and report median/p95, UI and raster frame times, max event-loop delay,
and peak RSS. At 60 Hz use 16.7 ms as the frame budget; at 120 Hz use 8.3 ms.
Exercise imports, large responses, canceled sends, scrolling, editing, stream
bursts and Git operations while input/animations remain active.

Automated correctness tests verify theme/order, storage readiness, worker
round-trips and lifecycle. They **do not establish startup latency or zero jank**.
The release measurements below cover fresh processes with warm filesystem
caches. They do not establish OS cold-cache startup or a universal no-freeze
guarantee. This round makes no claim of improved startup latency.

### Storage scheduling measurement — 2026-10-31

Run the opt-in synthetic comparison separately from the test suite:

```sh
fvm flutter test --no-pub tool/storage_worker_benchmark.dart --reporter expanded
```

It creates temporary real Hive files with 500 tabs and 128 KiB of response text
per tab (62.5 MiB of body data), then reads the same bytes three times locally
and three times through the persistent worker, alternating order. A 1 ms timer
on the caller measures the largest gap between callbacks. Each sample includes
open/read/close; worker samples also open the other empty feature boxes. This
is Flutter 3.44.4 debug/JIT on the local macOS workstation, with warm filesystem
caches and **no widget rendering**. It measures scheduling, not process startup.

| Measurement | Local Hive | Persistent worker |
|---|---:|---:|
| Largest event-loop gap, samples (ms) | 201.715 / 195.639 / 192.321 | 2.765 / 2.587 / 2.753 |
| Median of largest gaps (ms) | 195.639 | 2.753 |
| Median total sample duration (ms) | 214.801 | 220.063 |

The worker kept the caller responsive while similar total work completed.
These three samples are evidence for this fixture, not a p95 estimate or a
maximum latency guarantee. Arbitrary object graphs, CPU contention and widget
build/layout still require the profile/release scenarios above. Correctness
tests separately cover existing-file migration/reopen, queued-write shutdown,
watcher cancellation/resubscription, cookie boot hydration, script trust,
failed commands/startup, duplicate-owner rejection and exit flush ordering.

References: [Flutter isolates](https://docs.flutter.dev/perf/isolates),
[Hive CE isolation](https://pub.dev/packages/hive_ce).

### Release measurements and targeted fixes — 2026-10-31

Measured on an Apple M3 Max with 36 GiB RAM, macOS 27.0.1, pinned Flutter
3.44.4, arm64 release/AOT. The real shell uses synthetic, isolated Hive data;
no user workspace is opened. Methodology, inputs, raw frame timings, hashes,
failed attempts and reproduction commands are in
[tool/performance](../tool/performance/README.md). Tests/builds and native
sampling were not running during the final timing collection.

The first baseline at `3ec67025` exposed the dominant issue: opening the
2,668,901-character minified body **did not complete within 120 seconds**.
Native sampling pointed to synchronous `re_highlight` work during widget
layout. A second diagnostic, after bounding that work, identified synchronous
re_editor line construction. These diagnostics guided the changes; sampling
runs are not used as clean latency measurements.

Implemented in this round:

- Raw substitution and GraphQL JSON preparation use a worker for inputs at
  least 64 Ki characters. Small requests retain the local path.
- Large request/GraphQL editor documents and Beautify results prepare lines
  asynchronously, with stale-result/disposal guards and undo preserved.
  Selection-only notifications do not repeatedly join the entire document.
- Lines over 8,192 characters skip optional syntax/variable coloring. Normal
  editor layout renders at most 16,384 characters per line plus an ellipsis;
  the full request remains in the controller for copy/save/send.
- Because re_editor removes that limit in find mode, oversized-line documents
  use the existing windowed search instead. It scans the full text in a worker,
  displays a 4 KiB region around each match and restores editing on close.
  No request content is truncated to implement these rendering budgets.

**UI-isolate scheduling gaps, milliseconds** (lower is better):

| Operation | Reference | Final | Samples / interpretation |
|---|---:|---:|---|
| Prepare raw body, 40,000 objects | 13.118 | 5.216 | Median of 5 rounds; ranges 12.858–18.592 vs 5.189–6.194 |
| Prepare GraphQL variables, 80,000 objects | 80.163 | 3.447 | Median of 5 rounds; ranges 77.026–86.904 vs 3.268–4.163 |
| Open minified editor, after highlighting was bounded | 563.270 | 24.095 | One sample each; reference is `after-v1`, not the original timed-out baseline |
| Open 200,004-line pretty editor | 362.060 | 50.068 | One sample each; reference is `after-v1` |
| Open find on the minified body | 504.585 | 6.041 | One sample each; reference is `before-windowed-find` |
| Find `39999` near the end of the minified body | — | 3.068 | One final sample; actual bounded snippet checked for the tail match |

Final worst reported build durations were 22.725 ms for minified editor open,
49.642 ms for multiline open, 4.774 ms for find open and 1.872 ms for the tail
query. The editor measurements are observations, **not p95 or maximum latency
guarantees**. Opening those extreme documents still exceeds a 16.7 ms frame
budget; controller application/widget layout remains a concrete next target.
Total operation duration includes waiting for a frame (and fixed observation
intervals for editors), so scheduling gains must not be read as equivalent
throughput gains. Final workload-process peak RSS was 266.5 MiB; there is no
completed original workload peak to make a fair memory comparison.

Two suspected bottlenecks did not justify a rewrite in this corpus: depth-1,000
JSON prettification had median gaps of 1.201 ms before / 1.288 ms after, and
local mTLS client configuration had 1.222 / 1.349 ms (first baseline setup
5.160 ms). Larger outputs, slow certificate filesystems and total-memory
pressure remain outside that evidence.

**Startup medians, milliseconds**, 10 alternating fresh-process pairs per
fixture in `final-macos.json`:

| Fixture / metric | `3ec67025` | Final |
|---|---:|---:|
| Empty: Dart entry → first rasterized frame | 28.870 | 28.926 |
| Empty: Dart entry → workspace UI frame | 67.725 | 72.818 |
| 500 tabs: Dart entry → first rasterized frame | 27.941 | 28.633 |
| 500 tabs: Dart entry → workspace UI frame | 400.981 | 400.310 |
| Empty: process launch → first-frame telemetry receipt | 301.263 | 258.704 |
| 500 tabs: process launch → first-frame telemetry receipt | 295.404 | 256.872 |

The 500-tab fixture stores 128 KiB of response text per tab (62.5 MiB). The
workspace metric ends at `endOfFrame` after tabs/collections readiness, not
raster completion. Host telemetry includes native launch and reporting
overhead, and activation happens after the first-frame report. It is **not a
Finder-click-to-visible-window measurement**. Host ranges overlap widely:
empty 206.328–329.081 ms before / 211.855–382.411 ms after. The final empty Dart
first-frame samples also include a 103.859 ms outlier; it was retained.

There is **no consistent Dart startup improvement in this round**. The lower
host median does not establish a causal native-startup improvement: this
round did not change native boot and was not a cold-cache OS experiment.
Settings/theme still precede the first frame; the workspace follows it. The
measured gains are chiefly responsiveness under large-body work. Arbitrary
inputs, web, all themes, high-rate streams, collection operations, clipboard
pastes, plugin calls and memory pressure require their own profiles before
claiming app-wide freedom from stalls.
