// HTTP-only action. In-flight updates switch this button without rebuilding
// the URL field, method selector, save or export controls.
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/l10n/l10n.dart';

class HttpSendButton extends StatelessWidget {
  const new({required this.tabId, required this.isNarrow, super.key});
  final String tabId;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final sending = context.select<TabsBloc, bool>(
      (b) => b.state.tabs.byId(tabId)?.isSending ?? false,
    );
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final sendHint = shortcutHint(
      AppShortcutAction.send,
      useMeta: useMetaShortcuts,
    );
    final buttonText = theme.elevatedButtonTheme.style?.textStyle?.resolve({});
    final style = TextStyle(
      fontFamily:
          buttonText?.fontFamily ?? theme.textTheme.labelLarge?.fontFamily,
      letterSpacing:
          buttonText?.letterSpacing ??
          theme.textTheme.labelLarge?.letterSpacing,
      fontSize: layout.fontSizeTitle,
      fontWeight: context.appTypography.displayWeight,
    );
    final strings = context.l10n;
    final cancel = isNarrow ? strings.stop : strings.cancel;
    final gap = isNarrow ? layout.tabSpacing / 2 : layout.tabSpacing;
    final inset = isNarrow ? layout.tabSpacing : layout.controlSpacing;
    // Reserve the longer translated label without mounting an invisible
    // control. A second click during a request must hit the same target.
    double widthOf(String label) => TextPainter.computeWidth(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    ).ceilToDouble();
    final labelWidth = math.max(widthOf(strings.send), widthOf(cancel));
    return Tooltip(
      message: sending
          ? context.l10n.cancelRequest
          : context.l10n.sendTooltip(sendHint),
      child: context.appDecoration.wrapInteractive(
        child: ElevatedButton(
          onPressed: sending
              ? () => context.read<TabsBloc>().add(CancelRequest(tabId))
              : () => dispatchPreflight(context, tabId),
          style: ElevatedButton.styleFrom(
            backgroundColor: sending ? theme.colorScheme.error : null,
            foregroundColor: sending ? theme.colorScheme.onError : null,
            padding: EdgeInsets.symmetric(
              horizontal: inset,
              vertical: layout.inputPaddingVertical,
            ),
            visualDensity: VisualDensity.standard,
            minimumSize: Size(
              labelWidth + layout.smallIconSize + gap + 2 * inset,
              math.max(context.touchTargetMin, layout.controlHeight),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          // The visible action must match onPressed on the first frame.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            key: sending ? const ValueKey('cancel') : const ValueKey('send'),
            children: [
              if (sending)
                SizedBox.square(
                  dimension: layout.smallIconSize,
                  child: PendingMotion(
                    animate: true,
                    builder: (active) => active
                        ? CircularProgressIndicator(
                            strokeWidth: layout.sendSpinnerStroke,
                            color: theme.colorScheme.onError,
                            backgroundColor: Colors.transparent,
                          )
                        : Icon(Icons.stop_rounded, size: layout.smallIconSize),
                  ),
                )
              else
                Icon(Icons.send_rounded, size: layout.smallIconSize),
              SizedBox(width: gap),
              Text(sending ? cancel : strings.send, style: style),
            ],
          ),
        ),
      ),
    );
  }
}
