// GitHub pull-request panel reached from the branch chip. Renders one of
// three views based on GhAvailability: install prompt, `gh auth login`
// prompt, or the open-PR list with create + refresh. Rides on the user's
// own `gh auth` session — stores no credential itself.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/draft_exit_guard.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/open_url.dart';
import 'package:getman/features/collections/domain/entities/pull_request.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_event.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_state.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_event.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_state.dart';
import 'package:getman/l10n/l10n.dart';

/// GitHub pull-request panel reached from the branch chip. Renders one of three
/// views off `availability`: install prompt / auth prompt / the open-PR list
/// with create + refresh. Rides on the user's `gh auth` — stores no credential.
class PullRequestsDialog {
  const new _();

  static Future<void> show(BuildContext context, {required String root}) {
    // Capture both blocs before the dialog's own subtree: the list lives under
    // PullRequestsBloc; a create that pushed nudges the branch chip via
    // GitSyncBloc (widget-layer coordination — no bloc→bloc coupling).
    final prs = context.read<PullRequestsBloc>();
    final git = context.read<GitSyncBloc>();
    return showResponsiveDialog<void>(
      context,
      builder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider<PullRequestsBloc>.value(value: prs),
          BlocProvider<GitSyncBloc>.value(value: git),
        ],
        child: PullRequestsBody(root: root),
      ),
    );
  }
}

// Pin the form to the connection and source branch that the user saw.
// A reconnect to the same path is a new connection.
class _PrOrigin {
  new(this.root, GitSyncState state)
    : connection = state.connection,
      branch = state.branch.current;

  final String root;
  final int connection;
  final String? branch;

  bool matches(GitSyncState state) =>
      state.connection == connection &&
      (state.root == root || (state.root == null && connection == 0)) &&
      state.branch.current == branch &&
      !state.branch.rebaseInProgress;

  // Keep the queued check independent of the widget and its controllers.
  bool Function() canStart(GitSyncBloc git) =>
      () => !git.isClosed && matches(git.state) && !git.state.isBusy;
}

void _onCreated(BuildContext context, String root, PullRequestRef ref) {
  showAppSnackBar(context, context.l10n.prOpened(ref.number));
  // The push changed ahead/behind — refresh the branch chip.
  context.read<GitSyncBloc>().add(LoadBranchStatus(root));
}

/// The dialog content (public for widget testing). Stateful only to dispatch
/// the one-shot [LoadPullRequests] on open, mirroring `ReviewChangesButton`.
class PullRequestsBody extends StatefulWidget {
  const new({required this.root, super.key});
  final String root;

  @override
  State<PullRequestsBody> createState() => _PullRequestsBodyState();
}

class _PullRequestsBodyState extends State<PullRequestsBody> {
  late final _PrOrigin _origin;

  @override
  void initState() {
    super.initState();
    _origin = _PrOrigin(widget.root, context.read<GitSyncBloc>().state);
    context.read<PullRequestsBloc>().add(LoadPullRequests(widget.root));
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final current = context.select<GitSyncBloc, bool>(
      (git) => _origin.matches(git.state),
    );
    return BlocConsumer<PullRequestsBloc, PullRequestsState>(
      listenWhen: (p, c) =>
          (p.isBusy && !c.isBusy && !c.belongsTo(widget.root)) ||
          (c.status == PrStatus.error &&
              p.errorMessage != c.errorMessage &&
              c.errorMessage != null) ||
          // Consume lastCreated exactly once — it is sticky, so gate on change.
          (p.lastCreated != c.lastCreated && c.lastCreated != null),
      listener: (context, state) {
        if (ModalRoute.of(context)?.isActive != true ||
            !_origin.matches(context.read<GitSyncBloc>().state)) {
          return;
        }
        // An earlier repository may have owned the only operation slot when
        // this list opened. Load this repository once that slot is free.
        if (!state.belongsTo(widget.root)) {
          context.read<PullRequestsBloc>().add(LoadPullRequests(widget.root));
          return;
        }
        if (state.formResult || ModalRoute.isCurrentOf(context) != true) return;
        if (state.status == PrStatus.error) {
          _showError(context, state.errorMessage!);
        } else {
          _onCreated(context, widget.root, state.lastCreated!);
        }
      },
      builder: (context, state) {
        return ResponsiveDialogScaffold(
          title: Text(context.l10n.pullRequests),
          content: SizedBox(
            width: layout.dialogWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: layout.settingsDialogHeight,
              ),
              child: current
                  ? _view(context, state)
                  : Text(context.l10n.prContextChanged),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(context.l10n.close),
            ),
          ],
        );
      },
    );
  }

  Widget _view(BuildContext context, PullRequestsState state) {
    if (!state.belongsTo(widget.root)) {
      return const Center(child: CircularProgressIndicator());
    }
    switch (state.availability) {
      case GhAvailability.notInstalled:
        return const SingleChildScrollView(child: _InstallPrompt());
      case GhAvailability.notAuthenticated:
        return SingleChildScrollView(child: _AuthPrompt(root: widget.root));
      case GhAvailability.available:
        return _AvailableView(origin: _origin, state: state);
    }
  }

  void _showError(BuildContext context, String message) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('pr_error_dialog'),
          title: Text(context.l10n.gitError),
          content: SingleChildScrollView(child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(context.l10n.close),
            ),
          ],
        ),
      ),
    );
  }
}

class _InstallPrompt extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(context.l10n.noCli, textAlign: TextAlign.center),
        SizedBox(height: layout.tabSpacing),
        Text(context.l10n.cliHint, textAlign: TextAlign.center),
        SizedBox(height: layout.pagePadding),
        FilledButton(
          key: const ValueKey('pr_install_gh'),
          onPressed: () => unawaited(openUrl('https://cli.github.com')),
          child: Text(context.l10n.installGh),
        ),
      ],
    );
  }
}

class _AuthPrompt extends StatelessWidget {
  const new({required this.root});
  final String root;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(context.l10n.loginGh, textAlign: TextAlign.center),
        SizedBox(height: layout.tabSpacing),
        Text(context.l10n.terminalHint, textAlign: TextAlign.center),
        SizedBox(height: layout.tabSpacing),
        SelectableText(
          'gh auth login',
          style: TextStyle(fontFamily: context.appTypography.codeFontFamily),
        ),
        SizedBox(height: layout.pagePadding),
        OutlinedButton(
          onPressed: () =>
              context.read<PullRequestsBloc>().add(LoadPullRequests(root)),
          child: Text(context.l10n.refresh),
        ),
      ],
    );
  }
}

class _AvailableView extends StatelessWidget {
  const new({required this.origin, required this.state});
  final _PrOrigin origin;
  String get root => origin.root;
  final PullRequestsState state;

  // `initial` is the pre-first-load state; treat it like busy so the fresh
  // bloc's first paint shows the spinner, not a one-frame "no PRs" flash.
  bool get _busy => state.isBusy || state.status == PrStatus.initial;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final busy = _busy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: layout.controlSpacing,
          runSpacing: layout.tabSpacing,
          children: [
            OutlinedButton(
              key: const ValueKey('pr_refresh'),
              onPressed: busy
                  ? null
                  : () => context.read<PullRequestsBloc>().add(
                      LoadPullRequests(root),
                    ),
              child: Text(context.l10n.refresh),
            ),
            FilledButton(
              key: const ValueKey('pr_create'),
              onPressed: busy
                  ? null
                  : () => unawaited(_openCreateForm(context)),
              child: Text(context.l10n.createPrMenu),
            ),
          ],
        ),
        SizedBox(height: layout.tabSpacing),
        Flexible(child: _list(context)),
      ],
    );
  }

  Widget _list(BuildContext context) {
    if (_busy) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.prs.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: context.appLayout.inputPadding),
        child: Text(context.l10n.noPr),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: state.prs.length,
      itemBuilder: (context, i) => _PrRow(pr: state.prs[i]),
    );
  }

  Future<void> _openCreateForm(BuildContext context) async {
    final git = context.read<GitSyncBloc>();
    final live = context.read<PullRequestsBloc>().state;
    if (ModalRoute.isCurrentOf(context) != true ||
        !origin.matches(git.state) ||
        live.isBusy ||
        !live.belongsTo(root) ||
        live.availability != GhAvailability.available) {
      return;
    }
    // Prefer the repo's real default branch (gh repo view); fall back to a
    // main/master/first-branch heuristic only when it couldn't be resolved.
    final base = live.defaultBase ?? _heuristicBase(context);
    final created = await _CreatePrForm.show(
      context,
      origin: origin,
      initialBase: base,
    );
    if (created != null &&
        context.mounted &&
        ModalRoute.isCurrentOf(context) == true &&
        origin.matches(git.state)) {
      _onCreated(context, root, created);
    }
  }

  String _heuristicBase(BuildContext context) {
    final branches = context.read<GitSyncBloc>().state.branch.branches;
    if (branches.contains('main')) return 'main';
    if (branches.contains('master')) return 'master';
    return branches.isNotEmpty ? branches.first : '';
  }
}

class _PrRow extends StatelessWidget {
  const new({required this.pr});
  final PullRequestEntity pr;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return ListTile(
      key: ValueKey('pr_row_${pr.number}'),
      dense: true,
      leading: _ChecksGlyph(checks: pr.checks),
      title: Text(pr.title, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          Text('#${pr.number}'),
          if (pr.isDraft) ...[
            SizedBox(width: layout.tabSpacing),
            Text(
              context.l10n.draft,
              style: TextStyle(
                fontWeight: context.appTypography.titleWeight,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
      trailing: Icon(Icons.open_in_new, size: layout.smallIconSize),
      onTap: () => unawaited(_open(context)),
    );
  }

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final ok = await openUrl(pr.url);
    if (!ok) showAppSnackBarVia(messenger, strings.prFailed);
  }
}

class _ChecksGlyph extends StatelessWidget {
  const new({required this.checks});
  final PrChecks checks;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final size = context.appLayout.iconSize;
    switch (checks) {
      case PrChecks.passing:
        return Icon(
          Icons.check_circle,
          size: size,
          color: palette.statusAccentSuccess,
        );
      case PrChecks.failing:
        return Icon(Icons.cancel, size: size, color: palette.statusAccentError);
      case PrChecks.pending:
        return Icon(
          Icons.schedule,
          size: size,
          color: palette.statusAccentWarning,
        );
      case PrChecks.none:
        return Icon(
          Icons.remove,
          size: size,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );
    }
  }
}

/// The creation route owns the draft until its own attempt succeeds.
class _CreatePrForm extends StatefulWidget {
  const new({required this.origin, required this.initialBase});
  final _PrOrigin origin;
  final String initialBase;

  static Future<PullRequestRef?> show(
    BuildContext context, {
    required _PrOrigin origin,
    required String initialBase,
  }) {
    final bloc = context.read<PullRequestsBloc>();
    final git = context.read<GitSyncBloc>();
    return showResponsiveDialog<PullRequestRef>(
      context,
      builder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider<PullRequestsBloc>.value(value: bloc),
          BlocProvider<GitSyncBloc>.value(value: git),
        ],
        child: _CreatePrForm(origin: origin, initialBase: initialBase),
      ),
    );
  }

  @override
  State<_CreatePrForm> createState() => _CreatePrFormState();
}

class _CreatePrFormState extends State<_CreatePrForm> {
  late final TextEditingController _base = TextEditingController(
    text: widget.initialBase,
  );
  final TextEditingController _title = TextEditingController();
  final TextEditingController _body = TextEditingController();
  // Preserve the fields (and selection) across changes of pop scope or width.
  final GlobalKey _fields = GlobalKey();
  final _scroll = ScrollController();
  bool _draft = false;
  bool _sending = false;
  String? _failure;
  PullRequestRef? _created;

  bool get _locked => _sending || _created != null;
  bool get _canSubmit =>
      !_locked && _base.text.trim().isNotEmpty && _title.text.trim().isNotEmpty;

  bool _hasChanges() =>
      _created == null &&
      (_base.text != widget.initialBase ||
          _title.text.isNotEmpty ||
          _body.text.isNotEmpty ||
          _draft);

  @override
  void dispose() {
    _base.dispose();
    _title.dispose();
    _body.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final strings = context.l10n;
    final (sameRepo, busy) = context.select<PullRequestsBloc, (bool, bool)>(
      (bloc) => (bloc.state.belongsTo(widget.origin.root), bloc.state.isBusy),
    );
    final current =
        context.select<GitSyncBloc, bool>(
          (git) => widget.origin.matches(git.state),
        ) &&
        sameRepo;
    final created = _created;
    // A covering route must neither be popped nor let the same PR be sent
    // twice. Finish once this form is current again, on the original branch.
    if (created != null && current && ModalRoute.isCurrentOf(context) == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.origin.matches(context.read<GitSyncBloc>().state) &&
            context.read<PullRequestsBloc>().state.belongsTo(
              widget.origin.root,
            )) {
          dismissCurrentDialog(context, created);
        }
      });
    }
    final dialog = ResponsiveDialogScaffold(
      title: Text(strings.createPr),
      contentHandlesScroll: true,
      content: SizedBox(
        width: layout.dialogWidth,
        child: SingleChildScrollView(
          key: _fields,
          controller: _scroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!current) ...[
                Text(
                  created == null
                      ? strings.prContextChanged
                      : strings.prOpened(created.number),
                ),
                SizedBox(height: layout.tabSpacing),
              ],
              if (_failure case final error?) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: context.appPalette.statusAccentError,
                    ),
                  ),
                ),
                SizedBox(height: layout.tabSpacing),
              ],
              TextField(
                key: const ValueKey('pr_form_base'),
                controller: _base,
                readOnly: _locked,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: strings.baseBranch,
                  hintText: 'main',
                ),
              ),
              SizedBox(height: layout.tabSpacing),
              TextField(
                key: const ValueKey('pr_form_title'),
                controller: _title,
                readOnly: _locked,
                decoration: InputDecoration(labelText: strings.prTitle),
                onChanged: (_) => setState(() {}),
              ),
              SizedBox(height: layout.tabSpacing),
              TextField(
                key: const ValueKey('pr_form_body'),
                controller: _body,
                readOnly: _locked,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(labelText: strings.prBody),
              ),
              SizedBox(height: layout.tabSpacing),
              SwitchListTile(
                key: const ValueKey('pr_form_draft'),
                contentPadding: EdgeInsets.zero,
                title: Text(strings.asDraft),
                value: _draft,
                onChanged: _locked
                    ? null
                    : (v) {
                        if (!_locked) setState(() => _draft = v);
                      },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending
              ? null
              : () {
                  if (!_sending) dismissCurrentDialog(context);
                },
          child: Text(created == null ? strings.cancel : strings.close),
        ),
        FilledButton(
          key: const ValueKey('pr_form_submit'),
          onPressed: current && !busy && _canSubmit ? _submit : null,
          child: Text(_sending ? strings.prCreating : strings.create),
        ),
      ],
    );
    if (_sending) return PopScope(canPop: false, child: dialog);
    return DraftExitGuard(hasChanges: _hasChanges, child: dialog);
  }

  void _submit() {
    if (!mounted || !_canSubmit || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final fields = (_base.text, _title.text, _body.text, _draft);
    setState(() {
      _sending = true;
      _failure = null;
    });
    // Do not dispatch from a stale button. Wait until the fields are locked
    // and check for an edit or navigation in the last input frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final changed = fields != (_base.text, _title.text, _body.text, _draft);
      if (ModalRoute.isCurrentOf(context) != true || changed) {
        setState(() {
          _sending = false;
          if (changed) _failure = context.l10n.prDraftChanged;
        });
        return;
      }
      unawaited(_create());
    });
  }

  Future<void> _create() async {
    final bloc = context.read<PullRequestsBloc>();
    final git = context.read<GitSyncBloc>();
    final canStart = widget.origin.canStart(git);
    final result = Completer<PrCreationResult?>();
    if (bloc.isClosed || !canStart()) {
      result.complete(null);
    } else {
      bloc.add(
        CreatePullRequest(
          widget.origin.root,
          base: _base.text.trim(),
          title: _title.text.trim(),
          body: _body.text,
          draft: _draft,
          canStart: canStart,
          completion: result,
        ),
      );
    }
    final response = await result.future;
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (response?.created case final ref?) {
        _created = ref;
      } else if (response?.errorMessage case final error?) {
        _failure = error;
      } else if (widget.origin.matches(git.state) &&
          bloc.state.belongsTo(widget.origin.root)) {
        _failure = context.l10n.gitBusy;
      }
    });
    if (_failure != null && _scroll.hasClients) _scroll.jumpTo(0);
  }
}
