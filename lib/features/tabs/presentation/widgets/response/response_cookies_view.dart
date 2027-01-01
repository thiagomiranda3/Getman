// COOKIES tab: parses the current response's `set-cookie` header (via
// CookieParser) into name/value rows, with a magnifier-toggled row filter
// (ResponseRowFilterBar) matching name+value case-insensitive contains — C1
// "find everywhere" for the table modes — and a COPY ALL button sharing that
// toolbar row (C3) that copies every cookie as an unfiltered
// `name: value[; attributes]` line. Selects the displayed response by
// identity, not a headers map compare, since the response is replaced
// wholesale on every send; the filter is local widget state and never
// widens that gate.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_theme_access.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/pane_empty_state.dart';
import 'package:getman/core/utils/cookie_parser.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_reading_position.dart';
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

  @override
  Widget build(BuildContext context) {
    return BlocSelector<TabsBloc, TabsState, ResponseActionTarget>(
      selector: (state) => responseActionTarget(state, tabId),
      builder: (context, target) {
        final headers = target.value?.headers;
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
          key: ValueKey((tabId, target.opening)),
          target: target,
          position: ResponseReadingPosition.of(target)?.cookies,
          rows: cookies,
          copyKey: const ValueKey('cookies_copy_all_button'),
          copiedLabel: context.l10n.cookiesCopied,
          copyLine: _cookieLine,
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
