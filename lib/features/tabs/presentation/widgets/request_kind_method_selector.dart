// Leading HTTP-method / request-kind (HTTP/WS/SSE/MCP) dropdown cluster of
// the URL bar; the method dropdown only shows for HTTP requests and always
// re-reads the live tab before dispatching UpdateTab.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/method_badge.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';

/// The leading kind (HTTP / WS / SSE) + HTTP-method selector cluster of the URL
/// bar. The method dropdown only shows for HTTP requests. Dispatches UpdateTab
/// directly so the URL bar stays a thin composition.
class RequestKindMethodSelector extends StatelessWidget {
  const new({required this.tab, required this.isNarrow, super.key});
  final HttpRequestTabEntity tab;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final smallGap = isNarrow ? layout.tabSpacing / 2 : layout.tabSpacing;
    // Imported requests can carry methods beyond HttpMethods.all (the Postman
    // mapper keeps arbitrary methods verbatim; the curl parser passes
    // HEAD/OPTIONS/PURGE/PROPFIND/... through its clamp). DropdownButton
    // ASSERTS when its value isn't among the items, so append the current
    // method for this build only — never mutate HttpMethods.all (canonical
    // order). The extra entry vanishes once the user picks a listed method.
    final methods = HttpMethods.all.contains(tab.config.method)
        ? HttpMethods.all
        : [...HttpMethods.all, tab.config.method];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isNarrow ? layout.controlSpacing / 2 : layout.tabSpacing,
      ),
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonHideUnderline(
            child: DropdownButton<RequestKind>(
              key: const ValueKey('request_kind_selector'),
              dropdownColor: theme.colorScheme.surface,
              value: tab.config.kind,
              style: theme.textTheme.labelMedium!.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: context.appTypography.displayWeight,
                fontSize: layout.fontSizeSmall,
              ),
              items: const [
                DropdownMenuItem(value: RequestKind.http, child: Text('HTTP')),
                DropdownMenuItem(
                  value: RequestKind.webSocket,
                  child: Text('WS'),
                ),
                DropdownMenuItem(value: RequestKind.sse, child: Text('SSE')),
                DropdownMenuItem(value: RequestKind.mcp, child: Text('MCP')),
              ],
              onChanged: (k) {
                if (k == null) return;
                // `tab` comes from the URL bar's builder, whose buildWhen
                // excludes url/body edits — re-read the live tab so this
                // dispatch can't revert them.
                final bloc = context.read<TabsBloc>();
                final current = bloc.state.tabs.byId(tab.tabId);
                if (current == null || current.config.kind == k) return;
                bloc.add(
                  UpdateTab(
                    current.copyWith(config: current.config.copyWith(kind: k)),
                  ),
                );
              },
            ),
          ),
          if (tab.config.kind == RequestKind.http) ...[
            SizedBox(width: smallGap),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const ValueKey('method_selector'),
                dropdownColor: theme.colorScheme.surface,
                value: tab.config.method,
                style: theme.textTheme.labelMedium!.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: context.appTypography.displayWeight,
                  fontSize: layout.fontSizeNormal,
                ),
                selectedItemBuilder: (context) {
                  // Must mirror `items` 1:1 — DropdownButton pairs the two
                  // lists by index.
                  return methods
                      .map(
                        (m) => SizedBox(
                          width: layout.methodSelectorWidth(narrow: isNarrow),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: MethodBadge(method: m),
                            ),
                          ),
                        ),
                      )
                      .toList();
                },
                items: methods
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        // FittedBox(scaleDown): badges like DELETE + Brutalist
                        // padding exceed the SizedBox, causing a RenderFlex
                        // overflow. ScaleDown fits without clipping the badge.
                        child: context.appDecoration.menu(
                          SizedBox(
                            width: layout.methodSelectorWidth(narrow: isNarrow),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: MethodBadge(method: m),
                            ),
                          ),
                          item: true,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  // Same live-read guard as the kind dropdown above.
                  final bloc = context.read<TabsBloc>();
                  final current = bloc.state.tabs.byId(tab.tabId);
                  if (current == null || current.config.method == val) return;
                  bloc.add(
                    UpdateTab(
                      current.copyWith(
                        config: current.config.copyWith(method: val),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
