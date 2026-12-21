// Settings → Cookies → Manage. Filter by domain, path or name, never by
// value. A single value can be revealed until the next filter or mutation.
// The jar is shared across tabs, even while this dialog is open.

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/network_cookie.dart';
import 'package:getman/core/theme/app_theme.dart';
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
      builder: (_) => RepositoryProvider.value(
        value: store,
        child: const CookieManagerDialog(),
      ),
    );
  }

  @override
  State<CookieManagerDialog> createState() => _CookieManagerDialogState();
}

class _CookieManagerDialogState extends State<CookieManagerDialog> {
  final _filter = TextEditingController();
  late List<NetworkCookie> _cookies;
  NetworkCookie? _revealed;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _filter.addListener(_filterChanged);
  }

  @override
  void dispose() {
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

  void _refresh() {
    _revealed = null;
    _cookies = context.read<CookieStore>().all().toList()
      ..sort((a, b) {
        final domain = a.domain.compareTo(b.domain);
        if (domain != 0) return domain;
        final name = a.name.compareTo(b.name);
        return name != 0 ? name : a.path.compareTo(b.path);
      });
  }

  bool _matches(NetworkCookie cookie) =>
      cookie.domain.toLowerCase().contains(_query) ||
      cookie.path.toLowerCase().contains(_query) ||
      cookie.name.toLowerCase().contains(_query);

  Future<void> _delete(NetworkCookie cookie) async {
    final messenger = ScaffoldMessenger.of(context);
    final store = context.read<CookieStore>();
    await store.remove(cookie);
    if (!mounted) return;
    showAppSnackBarVia(messenger, context.l10n.cookieDeleted(cookie.name));
    setState(_refresh);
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
    final store = context.read<CookieStore>();
    unawaited(
      ConfirmDialog.show(
        context,
        title: context.l10n.clearCookies,
        message: context.l10n.clearCookieWarning,
        confirmLabel: context.l10n.clear,
        onConfirm: () async {
          final messenger = ScaffoldMessenger.of(context);
          await store.clear();
          if (!mounted) return;
          showAppSnackBarVia(messenger, context.l10n.cookiesCleared);
          setState(_refresh);
        },
      ),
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
      content: SizedBox(
        width: layout.dialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: layout.settingsDialogHeight),
          child: _cookies.isEmpty
              ? _buildEmpty(context, context.l10n.noStoredCookies)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SidebarSearchField(
                      fieldKey: const ValueKey('cookie_filter'),
                      controller: _filter,
                      hint: context.l10n.filter,
                    ),
                    SizedBox(height: layout.tabSpacing),
                    Flexible(
                      child: matches.isEmpty
                          ? SingleChildScrollView(
                              child: _buildEmpty(
                                context,
                                context.l10n.noResults,
                              ),
                            )
                          : _buildList(context, matches),
                    ),
                  ],
                ),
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
