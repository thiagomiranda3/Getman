# Git-native collaboration (review, branches, PRs, conflicts)

> Deep-dive for the git-sync feature (in-app git review/commit, branch & sync, GitHub pull requests, and semantic conflict resolution). Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md. The underlying collections mirror is in docs/architecture/collections.md.

## What it does

Getman differentiates from Postman by making **git-native collaboration** a first-class, in-app experience — no cloud account, no proprietary workspace. Getman drives the system `git` CLI (and, for GitHub, the `gh` CLI) over the on-disk **workspace mirror** of your collections. It ships as four capabilities, built in dependency order on a shared `GitService` foundation:

- **A — Review & commit:** see a semantic, request-level diff of working changes, stage individual requests/folders, and commit in-app.
- **B — Branch & sync:** list/switch branches (a switch reloads the collections), pull (`--rebase --autostash`), push, stash, add a remote, fetch.
- **C — PR / GitHub integration:** open a pull request from the app and list open PRs (via `gh`).
- **D — Semantic conflict resolution:** resolve merge conflicts in `*.req.json` / `*.folder.json` field-by-field over a paused rebase.

Desktop-only (web-gated). Getman stores no credentials — `git` uses the OS git; `gh` rides on the user's existing `gh auth`.

## The workspace format

The feature builds on the diff-friendly on-disk mirror written by `WorkspaceSyncService` (see docs/architecture/collections.md): a `.getman/workspace.json` manifest + one `.folder.json` per folder + one `*.req.json` per request, with a stable field order and orphan reconciliation. Response-cache fields and saved examples are curated out on purpose. Hive stays the in-session source of truth; disk is reloaded → Hive after a git op changes files.

### Shared metadata and credential review

`WorkspaceCollectionSerializer` writes sorted direct `sharedTags` to folders
and requests only when nonempty. Inherited tags and `CollectionLibrary`
labels stay off disk in the Git workspace. Review shows the old and new sets.
Three-way merge decides each tag independently against the base, so removing
one tag on one branch and adding another on the other branch preserves both
edits. Folder defaults carry both script stages. Approvals remain local.

`CredentialReview.scan` blocks the full mirror and Postman export for literal
structured credentials. It also checks enabled and parked query rows and text
form fields by key. Review displays one-based positions within each list.
`UrlQueryUtils.mapValues` preserves unrelated bytes and replaces only matching
values with local folder references. Values in the secret store use the same
decoded representation as the HTTP sender. Neither the review nor replacement
reads file attachments or parses unstructured bodies.

## Components & where things live

**Core CLI gateways (`lib/core/git/`)** — the only process boundaries:

- `git_service.dart` — abstract `GitService` (status/stage/commit/branch/push/pull/stash + the paused-rebase conflict flow). Also declares `GitStatusEntry`, `GitException` (+ `isMissingIdentity`), `AheadBehind`, `StashEntry`, `PullOutcome`. Conditional export → `git_service_io.dart` (the sole `dart:io`/`git`-process importer) or `git_service_stub.dart` (web no-op).
- `gh_service.dart` — abstract `GhService` (`gh` CLI: PR list/create, auth status, default branch). Conditional export → `gh_service_io.dart` / `gh_service_stub.dart`. Declares `PullRequestInfo`, `GhException`.
- `gh_output_parser.dart` — pure parsing helpers: `rollupChecks` (reduces `statusCheckRollup` to none/pending/passing/failing; pending beats failing beats passing), `parsePrList` (tolerates wrong-typed fields), `parsePrUrl`.

**Domain gateways (abstract, `lib/features/collections/domain/`)** — what the blocs depend on: `branch_service.dart`, `conflict_service.dart`, `pull_request_service.dart`, `review_service.dart`.

**Data services (`lib/features/collections/data/services/`)** — compose the CLI gateways + the mirror:

- `git_branch_service.dart` (`BranchService`) — switch/create/push/pull/stash/addRemote/fetch. Pure of `dart:io`.
- `workspace_review_service.dart` (`ReviewService`) — builds the Review change set by diffing `git status` against the serializer (one `SemanticDiff` per file).
- `git_conflict_service.dart` (`ConflictService`) — classifies conflicted paths and 3-way merges request/folder JSON via `ThreeWayMerge`.
- `gh_pull_request_service.dart` (`PullRequestService`) — availability, list, create (composes `GhService` + `BranchService` so the pre-create push reuses the flush-guarded push).
- `workspace_sync_service.dart` — the Hive → disk mirror itself.

**Blocs (`lib/features/collections/presentation/bloc/`):** `git_sync_bloc.dart`, `review_bloc.dart`, `pull_requests_bloc.dart`, `conflict_bloc.dart`. All are droppable-while-busy so a second op can't race git over a tree the first is mid-change.

**UI (`lib/features/collections/presentation/widgets/`):** `branch_chip.dart` (the entry point in the collections list — branch/sync status + menu), `review_changes_button.dart` + `review_changes_dialog.dart`, `pull_requests_dialog.dart`, `conflict_resolution_dialog.dart`, `workspace_settings_tile.dart` (Settings → Workspace: pick/clear the workspace folder + git identity), and the widget-layer coordinators `workspace_sync_listener.dart` (mirrors CollectionsBloc changes to disk) + `branch_sync_listener.dart` (reloads the tree after a branch switch/pull).

**Pure merge logic (`lib/features/collections/domain/logic/`):** `semantic_diff.dart`, `three_way_merge.dart`.

**DI:** `injection_container.dart` registers `GitService`/`GhService` (io/stub factories) and the four services as lazy singletons over them, plus the four blocs as factories.

## Key mechanisms

### Workspace access at startup

A failed macOS bookmark leaves the saved path available in Settings.
Use `SettingsState.activeWorkspacePath` to bind Git, preview changes,
retry mirrors or read a workspace. The stored name alone could point
at an unrelated directory. Rebind after an explicit folder choice,
including when the selected path text is the same.

### Workspace review and automatic fetch

`BranchService.preview` checks local repository metadata alongside the
[folder inspection](collections.md#first-connection-and-switching-folders).
It skips ahead/behind counts, stashes, fetching and mirror flushes. Read
remote names with `git remote`. Keep URLs out of the prompt and tooltip.
`workspace_target.dart` escapes line breaks and directional controls.
A changed Git preview requires another review before the first write.

`BranchSyncListener` tracks the selected root beyond the lifetime of the
chip. The BLoC increments a connection number on a workspace switch.
Late results cannot update another connection, including a reconnection to
the same path. The original process may finish. Operations on the same
root wait for it. A background operation can accept one manual action,
and a conflict resolution must always deliver its reload.

`BranchChip` registers its own polling owner while on stage, focused and
resumed. `GitSyncBloc` coalesces local status reads after mirror writes and
owns one five-minute cooldown per connection, even across chip remounts.
A completed fetch attempt (including an explicit failure) restarts the
wait. No ticks accumulate while inactive. A repo needs a remote and no
paused rebase for automatic fetch. A failed automatic operation logs only
a generic message.

On resume, refresh local status before fetching. A manual action
queued behind an automatic check must verify its target against a read
started after the click. A stale read may reject an action. It cannot
approve one. Compare branch and relevant remote names, branch targets or
stash index, object ID and message. URLs and credentials stay out of that check.
A changed target or a failed check retires the queued action. Menus and
prompts are keyed by connection, branch, remote names and rebase state,
so a new ahead count alone does not dismiss a menu. External Git actions
can still race the final check.

Only `fetchInBackground` requests non-interactive Git, Git Credential
Manager and OpenSSH authentication. These controls are scoped to the child
process. A third-party helper or custom SSH transport may ignore them.
Manual operations keep the existing authentication flow and surface errors.
Never release the per-root queue merely because a timer elapsed while the
process might still be writing.

### Commit identity (never touches the user's git config)

Commit-creating ops (`commit`, `pull`'s autostash replay, `rebaseContinue`) take optional `authorName`/`authorEmail` from Settings (`HiveField(28/29)`), applied inline as `-c user.name=… -c user.email=…` — **never written to the global git config**. The stored name is suffixed " via Getman" at commit time only (GitHub still credits the user by email). When no identity is set and git can't resolve one, the raw failure is detected via `GitException.isMissingIdentity` and the blocs surface a friendly "Set your commit identity in Settings → Workspace, then try again" — not git's `git config --global …` advice, which contradicts the no-config-file approach.

### Mirror-race discipline

Before branch operations that depend on the working tree,
`GitBranchService._flushOrThrow` drains pending writes and refuses to use a
stale mirror. Switching, pulling, stashing, applying a stash and writing
conflict resolutions use `WorkspaceSyncService.withGitTreeChange`. It
rejects a rewrite during a folder read, holds the gate through the last
collection notification and releases it on errors. Creating a branch at
HEAD, pushing, adding a remote, dropping a stash and fetching do not
rewrite the working tree.

A mirror notification during a Git rewrite belongs to an edit in this
connection. Pause the workspace, keep the local collection and preserve
the files on disk. Check for queued edits at both handoffs, from the flush
to Git and from Git to `BranchSyncListener`. The automatic reload returns
early on a pause. `withAutomaticReload` owns a single boot or post-Git
scan per connection, through the notification from the accepted import.
`readForReload` marks the read itself. An edit during that read persists a
pause immediately, including if the user quits before the scan completes.
The import ignores its own notification. A disconnect invalidates the old
scan without suppressing work on a fresh connection to the same path.

A completed read does not mean the replacement is safe. The caller passes
the reviewed forest to `replaceReviewedCollections`. Before harvesting
local-only data, `CollectionsBloc` compares that exact list with its current
one and rejects a change queued ahead of the import. Its receipt records
the actual list emitted before saving. Check for another edit after the
listeners run, while the gate still covers the import. If either check
fails, pause the original connection. The folder chooser waits for this
check before connecting a different root.

### Stash selection

The stash selector is positional. An external push can move a different
entry under an open confirmation. Carry the selected index and full Git
object ID from the original row through the action queue. Re-read the
list at the CLI boundary and require a unique match at that position,
including when two descriptions are equal. A mismatch requests another
review without applying or dropping a stash. The dialog also belongs to the
branch it opened on. POP carries that branch through dispatch and checks
the working branch and rebase state again after the mirror finishes. DROP
only affects the stash reference. These checks and the final Git operation
are separate commands. Another process can still race them.

### Pull outcomes

`pull` is `git pull --rebase --autostash` (the tree is routinely dirty because in-app edits mirror to disk). A true rebase conflict is left **paused** (`PullOutcome.conflicted`) for the resolver. A conflicted *autostash re-apply* restores the clean rebased tree and keeps the edits safely in `stash@{0}` (`PullOutcome.cleanEditsStashed`). Any other failure (auth/network) aborts the rebase before throwing. `GitSyncBloc._onPull` bumps `reloadToken` on a clean pull and `conflictToken` (never reload) on a conflicted one. The `conflictToken` bump is **edge-delivered** (BranchChip must be mounted to see it — the HISTORY tab / a closed drawer unmounts it, and its remount seed consumes the bump); the durable path back is `BranchStatus.rebaseInProgress` (populated on every `GitBranchService.status()` from `GitService.isRebaseInProgress`), which makes BranchChip render a REBASE PAUSED chip offering RESOLVE CONFLICTS… / ABORT REBASE even while HEAD is detached mid-rebase (`current == null`), so the resolver stays reachable after any remount or app restart.

### Semantic conflict resolution

`GitConflictService` classifies each conflicted path over the paused rebase: `.req.json` and `.folder.json` files are parsed at merge stages 1/2/3 (base/incoming/yours) and field-level 3-way merged via `ThreeWayMerge`. Delete/modify (one side's stage absent), add/add (no base), and unparseable stages (→ structural) are distinguished. The user's picks are applied on top of the merged skeleton, serialized, written to the working tree, and staged; then `rebase --continue` (identity threaded) advances to the next batch or finishes. `rebase --continue` exits 0 even when the finished rebase's **autostash re-apply conflicted** — `continueRebase` checks `conflictedPaths` after a finished rebase, restores the clean tree (`resetHard`; the edits stay in `stash@{0}`) and returns `RebaseStep.doneEditsStashed`, which the dialog surfaces with the same "kept in the git stash" message as `PullOutcome.cleanEditsStashed` — mirroring `pull()`'s handling of the identical git behavior.

### Reload after a tree-changing op

`BranchSyncListener` watches `GitSyncBloc` and, on a reload/conflict token bump, re-reads the forest from disk and dispatches `ReplaceCollections` — with mirroring suspended (to avoid a reload → mirror → reload loop) — carrying along any open tabs whose linked request is untouched so they show the new version. A FAILED reload (e.g. one malformed `.req.json` in the pulled tree) is never silent: `WorkspaceSyncService.read` sticky-blocks mirroring for that root (`isReloadBlocked`) until a later read succeeds — Hive no longer matches disk, and a resumed mirror would overwrite the pulled files with the stale forest (deleting teammates' new requests) — and the listener surfaces a snackbar pointing at RELOAD FROM DISK.

## Flows

1. **Review & commit:** BranchChip / review button → `ReviewChangesDialog` (`ReviewBloc` → `ReviewService.review`, which flushes the mirror then diffs `git status` semantically) → stage/unstage (a select-all is one git call) → commit (identity threaded). git's index is the source of truth, so each mutation re-runs the review. `commit` **re-stages** entries edited after staging (`MM`/`MD`) first — the dialog previews the WORKTREE content, so committing the older index blob would record something other than what was reviewed. Dirtiness for branch switching (`GitBranchService.isDirty`) counts only workspace paths (`workspace_paths.dart` — the exact file set Review can commit), so `.DS_Store` and other junk can't wedge a switch behind an "uncommitted changes" prompt an empty Review can never clear. `isRebaseInProgress` handles linked `git worktree` checkouts, where `--git-path` answers with an ABSOLUTE path.
2. **Branch & sync:** BranchChip → `GitSyncBloc` over `BranchService` — status / switchTo / create / pull / push / stash / popStash / dropStash / addRemote / fetch.
3. **Pull request:** `PullRequestsDialog` (`PullRequestsBloc` → `PullRequestService`) — availability (gh installed + authenticated), list open PRs (with a rolled-up check verdict), and create (pushes the branch first via the flush-guarded push, then `gh pr create`). `defaultBase` is cached per workspace root.
4. **Conflict resolution:** `ConflictResolutionDialog` (`ConflictBloc` → `ConflictService`) — `LoadConflicts` (classify + pre-merge) → `ResolveAndContinue` (apply picks, stage, `rebase --continue`) one batch at a time → `AbortRebase`. The rebase is never auto-aborted on error — it's left paused so no work is lost.

### Pull request drafts

The creation route owns its controllers and selection. It checks the original
workspace and branch before submitting and accepts a result only for its
own attempt. While creation is in flight the form guards against dismissal
and repeated submission. An error leaves the draft open. A successful
creation releases the form before refreshing the list, so a later list
failure does not invite a duplicate submission. An implicit exit with
unsent changes requires confirmation.

### Script source review and conflicts

Semantic request diffs and three-way merges treat each `scripts.*` field as an
independent scalar: API version, each phase's source, and each enable flag.
Changes to different phases auto-merge; divergent edits to the same source
require a field choice. The resolver persists the selected source verbatim,
never concatenating JavaScript. Workspace reload imports source only and cannot
supply local trust or execution results.

## Paused workspace recovery

`flushPending()` drains both the current write and any newly armed debounce
before a Git operation. Its result stays false while either copy may be
stale, including a persisted pause after restart. A folder read alone
cannot release this pause. `WorkspaceSettingsTile` requires confirmation,
checks for edits during the read and local save, and calls `acceptReload`
only after success. `BranchSyncListener` also checks the path and original
tree before applying a Git reload. A concurrent edit leaves the old branch's
edited collection in the app and the new branch's files on disk.

Local persistence and Git have distinct completion conditions. The app can
exit with a confirmed local pause because boot import will skip that
workspace. Git operations still require an up-to-date mirror. An unavailable
folder has a bounded wait on exit. The user may stay to retry or explicitly
quit after reviewing the warning.

## Credential review

CredentialReview checks structured auth and sensitive headers before a
workspace mirror or interactive Postman export. A blocked mirror fails the
flush guard and leaves the previous disk tree intact. ReviewChangesButton
offers an explicit bulk conversion to randomized secret variable references.
Root requests require a manual edit or a parent. A persisted pause keeps
both versions available on restart. Legacy profiles without the pause marker
still disconnect when a divergent local tree contains literals. Existing Git
history is outside the guard.
