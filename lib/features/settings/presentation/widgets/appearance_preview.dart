// Read-only example built from the active theme. No real requests, stored
// responses or editor controllers are involved when settings change.
import 'dart:convert';

import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

class AppearancePreview extends StatelessWidget {
  const new({
    required this.themeName,
    required this.dark,
    required this.compact,
    super.key,
  });

  final String themeName;
  final bool dark;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final palette = context.appPalette;
    final colors = Theme.of(context).colorScheme;
    final code = TextStyle(
      fontFamily: context.appTypography.codeFontFamily,
      fontSize: layout.fontSizeCode,
      color: colors.onSurface,
    );
    final values = {'theme': themeName, 'dark': dark, 'compact': compact};
    final padding = EdgeInsets.all(layout.controlSpacing);
    final art = context.appDecoration.responseArt;
    return Padding(
      padding: EdgeInsets.all(layout.inputPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.preview,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontWeight: context.appTypography.titleWeight,
              fontSize: layout.fontSizeSmall,
            ),
          ),
          SizedBox(height: layout.tabSpacing),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: context.appDecoration.panelBox(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: padding,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: layout.controlSpacing,
                    runSpacing: layout.tabSpacing,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: layout.controlSpacing,
                        children: [
                          context.appComponents.methodBadge(
                            context,
                            method: HttpMethods.all.first,
                          ),
                          Flexible(
                            child: Text(
                              '/api/theme',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: code,
                            ),
                          ),
                        ],
                      ),
                      context.appComponents.statusBadge(
                        context,
                        statusCode: 200,
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: layout.borderThin,
                  thickness: layout.borderThin,
                ),
                ColoredBox(
                  color: palette.codeBackground,
                  child: Padding(
                    padding: padding,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: layout.tabSpacing,
                      runSpacing: layout.tabSpacing,
                      children: [
                        Text.rich(
                          TextSpan(
                            style: code,
                            children: [
                              const TextSpan(text: '{\n'),
                              for (final entry in values.entries) ...[
                                TextSpan(text: '  "${entry.key}": '),
                                TextSpan(
                                  text: jsonEncode(entry.value),
                                  style: TextStyle(
                                    color: palette.variableResolved,
                                  ),
                                ),
                                TextSpan(
                                  text: entry.key == values.keys.last
                                      ? '\n'
                                      : ',\n',
                                ),
                              ],
                              const TextSpan(text: '}'),
                            ],
                          ),
                        ),
                        if (art != null)
                          ExcludeSemantics(
                            child: art(
                              context,
                              Size.square(layout.controlHeight * 3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
