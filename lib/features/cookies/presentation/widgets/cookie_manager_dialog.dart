// Settings → Cookies → Manage. Filter by domain, path or name, never by
// value. A single value can be revealed until the next filter or mutation.
// The jar is shared across tabs, even while this dialog is open.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/ui/widgets/sidebar_search_field.dart';
import 'package:getman/l10n/l10n.dart';

/// Lists every stored cookie grouped by domain and lets the user inspect and
/// delete individual cookies (or clear the whole jar). Reads the live
/// [CookieStore] snapshot; re-reads on each mutation.
class CookieManagerDialog extends StatefulWidget {
  const new({super.key});

  static Future<void> show(BuildContext context) {
    final store = context.read<CookieStore>();
    return showResponsiveDialog<void>(
      context,
      handleEscape: true,
      builder: (_) => RepositoryProvider.value(
        value: store,
        child: const CookieManagerDialog(),
      ),
    );
  }

  /// Both the manager and the Network shortcut confirm a specific snapshot.
  /// A response may replace even an identically named cookie while it is open.
  static void confirmClear(
    BuildContext context, {
    List<NetworkCookie>? snapshot,
    VoidCallback? refresh,
  }) {
    final store = context.read<CookieStore>();
    final targets = Set<NetworkCookie>.identity()
      ..addAll(snapshot ?? store.all());
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    unawaited(
      ConfirmDialog.show(
        context,
        title: strings.clearCookies,
        message: strings.clearCookieWarning,
        confirmLabel: strings.clear,
        onConfirm: () async {
          final current = store.all();
          if (targets.length != current.length ||
              !targets.containsAll(current)) {
            refresh?.call();
            showAppSnackBarVia(messenger, strings.cookiesChanged);
            return;
          }
          try {
            final write = store.clear();
            refresh?.call();
            await write;
            if (store.all().isEmpty) {
              showAppSnackBarVia(
                messenger,
                strings.cookiesCleared,
                routine: true,
              );
            }
          } on PersistenceFailure {
            // With no known keys there is no safe automatic retry. CLEAR
            // still permits a newly confirmed attempt from Network.
            if (store is! CookieRemovalRecovery ||
                (targets.isEmpty &&
                    store.removalStatus.value == CookieRemovalStatus.saved)) {
              showAppSnackBarVia(messenger, strings.storageError);
            }
          } finally {
            refresh?.call();
          }
        },
      ),
    );
  }

  @override
  State<CookieManagerDialog> createState() => _CookieManagerDialogState();
}

class _CookieManagerDialogState extends State<CookieManagerDialog> {
  final _filter = TextEditingController();
  late final CookieStore _store;
  CookieRemovalRecovery? _recovery;
  List<NetworkCookie>? _snapshot;
  NetworkCookie? _revealed;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _store = context.read<CookieStore>();
    if (_store case final CookieRemovalRecovery recovery) {
      _recovery = recovery;
      recovery.removalStatus.addListener(_reload);
    }
    _filter.addListener(_filterChanged);
  }

  @override
  void dispose() {
    _recovery?.removalStatus.removeListener(_reload);
    _filter.dispose();
    super.dispose();
  }

  void _filterChanged() {
    final next = _filter.text.trim().toLowerCase();
    if (_query == next) return;
    setState(() {
      _revealed = null;
      _query = next;
    });
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _revealed = null;
      _snapshot = null;
    });
  }

  // Session and storage updates can land in one frame. Sort just once for
  // the snapshot actually shown and reuse it while the user filters.
  List<NetworkCookie> get _cookies =>
      _snapshot ??= _store.all().toList()
        ..sort((a, b) {
          final domain = a.domain.compareTo(b.domain);
          if (domain != 0) return domain;
          final name = a.name.compareTo(b.name);
          return name != 0 ? name : a.path.compareTo(b.path);
        });

  bool _matches(NetworkCookie cookie) =>
      cookie.domain.toLowerCase().contains(_query) ||
      cookie.path.toLowerCase().contains(_query) ||
      cookie.name.toLowerCase().contains(_query);

  Future<void> _delete(NetworkCookie cookie) async {
    if (!_store.all().any((current) => identical(current, cookie))) {
      _reload();
      showAppSnackBar(context, context.l10n.cookiesChanged);
      return;
    }
    try {
      final write = _store.remove(cookie);
      _reload();
      await write;
    } on PersistenceFailure {
      if (_recovery == null && mounted) {
        showAppSnackBar(context, context.l10n.storageError);
      }
    } finally {
      _reload();
    }
  }

  void _confirmDelete(NetworkCookie cookie) {
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.deleteCookieQuestion,
        message: context.l10n.cookieWarning(
          '${cookie.domain}${cookie.path}',
          cookie.name,
        ),
        onConfirm: () => _delete(cookie),
      ),
    );
  }

  void _confirmClear() {
    CookieManagerDialog.confirmClear(
      context,
      snapshot: _cookies,
      refresh: _reload,
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final canClear = _query.isEmpty && _cookies.isNotEmpty;
    final matches = _query.isEmpty
        ? _cookies
        : _cookies.where(_matches).toList();

    return ResponsiveDialogScaffold(
      title: DialogHeading(Icons.cookie_outlined, context.l10n.cookies),
      contentHandlesScroll: true,
      content: SizedBox(
        width: layout.dialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: layout.settingsDialogHeight),
          child: _cookies.isEmpty
              ? SingleChildScrollView(
                  child: CookieRemovalNotice(
                    emptyState: _buildEmpty(
                      context,
                      context.l10n.noStoredCookies,
                    ),
                  ),
                )
              : _buildContents(context, matches),
        ),
      ),
      actions: [
        TextButton(
          onPressed: canClear ? _confirmClear : null,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: Text(
            context.l10n.clearAll,
            style: TextStyle(fontWeight: context.appTypography.titleWeight),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(context.l10n.done),
        ),
      ],
    );
  }

  Widget _buildContents(BuildContext context, List<NetworkCookie> matches) =>
      LayoutBuilder(
        builder: (context, box) {
          // A translated retry notice and the filter may be taller than the
          // pane. Keep them reachable and reserve room for the lazy list.
          final limit = (box.maxHeight - context.touchTargetMin * 2).clamp(
            box.maxHeight / 2,
            box.maxHeight,
          );
          // Geometry-based traversal can pick a clipped row's delete
          // button before Retry when the list has scrolled under the header.
          return FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: limit),
                  child: _buildHeader(context),
                ),
                Flexible(
                  child: matches.isEmpty
                      ? SingleChildScrollView(
                          child: _buildEmpty(context, context.l10n.noResults),
                        )
                      : _buildList(context, matches),
                ),
              ],
            ),
          );
        },
      );

  Widget _buildHeader(BuildContext context) => SingleChildScrollView(
    primary: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CookieRemovalNotice(),
        SidebarSearchField(
          fieldKey: const ValueKey('cookie_filter'),
          controller: _filter,
          hint: context.l10n.filter,
        ),
        SizedBox(height: context.appLayout.tabSpacing),
      ],
    ),
  );

  Widget _buildEmpty(BuildContext context, String message) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: layout.controlSpacing),
      child: Text(
        message,
        style: TextStyle(
          fontSize: layout.fontSizeNormal,
          fontWeight: context.appTypography.displayWeight,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<NetworkCookie> cookies) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    // Build one cookie at a time, even when all belong to the same host.
    return ListView.builder(
      key: ValueKey(_query),
      shrinkWrap: true,
      itemCount: cookies.length,
      itemBuilder: (context, index) {
        final cookie = cookies[index];
        final first = index == 0 || cookies[index - 1].domain != cookie.domain;
        return Column(
          key: ValueKey(cookie.key),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (first)
              Padding(
                padding: EdgeInsets.only(
                  top: layout.tabSpacing,
                  bottom: layout.tabSpacing / 2,
                ),
                child: Text(
                  cookie.domain.toUpperCase(),
                  style: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    fontWeight: context.appTypography.displayWeight,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            _cookieTile(context, cookie),
          ],
        );
      },
    );
  }

  Widget _cookieTile(BuildContext context, NetworkCookie cookie) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final visible = _revealed == cookie;
    final titleStyle = TextStyle(
      fontWeight: context.appTypography.titleWeight,
      fontSize: layout.fontSizeNormal,
      color: theme.colorScheme.onSurface,
    );
    final flags = <String>[
      'path=${cookie.path}',
      if (cookie.secure) 'Secure',
      if (cookie.httpOnly) 'HttpOnly',
      if (cookie.expiresEpochMs == null) context.l10n.session,
    ].join(' · ');

    // A transparency Material gives the tile its own ink surface. The dialog
    // renders these rows inside a themed surface (the glass frosted card / a
    // colored panel), and Flutter 3.44 asserts when a ListTile's nearest
    // background ancestor is that colored box rather than a Material.
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        horizontalTitleGap: layout.tabSpacing,
        title: visible
            ? SelectableText(
                '${cookie.name} = ${cookie.value}',
                style: titleStyle,
              )
            : Text('${cookie.name} = ••••••', style: titleStyle),
        subtitle: Text(
          flags,
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: ValueKey('reveal_cookie_${cookie.key}'),
              icon: Icon(
                visible
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: layout.iconSize,
              ),
              tooltip: visible
                  ? context.l10n.hideValue
                  : context.l10n.revealValue,
              onPressed: () =>
                  setState(() => _revealed = visible ? null : cookie),
            ),
            IconButton(
              key: ValueKey('delete_cookie_${cookie.key}'),
              icon: Icon(
                Icons.delete_outline,
                size: layout.iconSize,
                color: theme.colorScheme.error,
              ),
              tooltip: context.l10n.deleteCookie,
              onPressed: () => _confirmDelete(cookie),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet, session-scoped warning shared by both cookie deletion paths.
class CookieRemovalNotice extends StatelessWidget {
  const new({this.emptyState, super.key});
  final Widget? emptyState;

  @override
  Widget build(BuildContext context) {
    final store = context.read<CookieStore?>();
    final fallback = emptyState ?? const SizedBox.shrink();
    if (store is! CookieRemovalRecovery) return fallback;
    return ValueListenableBuilder(
      valueListenable: store.removalStatus,
      builder: (context, status, _) {
        if (status == CookieRemovalStatus.saved) return fallback;
        if (status == CookieRemovalStatus.saving) {
          return emptyState == null
              ? const SizedBox.shrink()
              : Text(context.l10n.sessionCookiesEmpty);
        }
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: context.appLayout.tabSpacing,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(context.l10n.cookieRemovalFailed),
            ),
            TextButton(
              onPressed: status == CookieRemovalStatus.failed
                  ? store.retryRemovals
                  : null,
              child: Text(context.l10n.persistenceRetry),
            ),
          ],
        );
      },
    );
  }
}
