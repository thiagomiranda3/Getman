// COOKIES tab: parses the current response's `set-cookie` header (via
// CookieParser) into name/value rows, with a magnifier-toggled row filter
// (ResponseRowFilterBar) matching name+value case-insensitive contains — C1
// "find everywhere" for the table modes — and a COPY ALL button sharing that
// toolbar row (C3) that copies every cookie as an unfiltered
// `name: value[; attributes]` line. Gates its BlocBuilder on response
// identity, not a headers map compare, since the response is replaced
// wholesale on every send; the filter is local widget state and never
// widens that gate.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_theme_access.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/utils/cookie_parser.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_row_filter_bar.dart';
import 'package:getman/l10n/l10n.dart';

/// COOKIES tab: parses the response's `set-cookie` header into name/value
/// rows with a magnifier-toggled name+value row filter and a COPY ALL
/// toolbar button.
class ResponseCookiesView extends StatelessWidget {
  const new({required this.tabId, super.key});
  final String tabId;

  /// One `name: value` line per cookie, `; attributes` appended when present
  /// — the C3 COPY ALL payload contract (attributes stay on the same line so
  /// the payload is one row per line).
  static String _cookieLine(ParsedCookie c) => c.attributes.isEmpty
      ? '${c.name}: ${c.value}'
      : '${c.name}: ${c.value}; ${c.attributes}';

  /// Copies every cookie regardless of the active filter — the C3 COPY ALL
  /// payload contract.
  static Future<void> _copyAll(
    BuildContext context,
    List<ParsedCookie> cookies,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    final text = [for (final c in cookies) _cookieLine(c)].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (messenger.mounted) showAppSnackBarVia(messenger, strings.cookiesCopied);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: (prev, next) {
        // response is replaced wholesale on each send, so a reference check is
        // an O(1) gate — no MapEquality over headers on every state emission.
        return !identical(
          prev.tabs.byId(tabId)?.response,
          next.tabs.byId(tabId)?.response,
        );
      },
      builder: (context, state) {
        final headers = state.tabs.byId(tabId)?.response?.headers;
        if (headers == null) return const SizedBox();

        String? setCookie;
        for (final e in headers.entries) {
          if (e.key.toLowerCase() == 'set-cookie') {
            setCookie = e.value;
            break;
          }
        }
        final cookies = CookieParser.parse(setCookie);

        if (cookies.isEmpty) {
          return PaneEmptyState(
            icon: Icons.cookie_outlined,
            title: context.l10n.noCookies,
          );
        }

        return ResponseRowFilterBar(
          key: ValueKey(tabId),
          rows: cookies,
          copyKey: const ValueKey('cookies_copy_all_button'),
          onCopyAll: () => unawaited(_copyAll(context, cookies)),
          matches: (c, query) =>
              c.name.toLowerCase().contains(query) ||
              c.value.toLowerCase().contains(query),
          rowBuilder: (context, c) => context.appComponents.dataRow(
            context,
            label: c.name,
            value: c.attributes.isEmpty
                ? c.value
                : '${c.value}\n${c.attributes}',
          ),
        );
      },
    );
  }
}
