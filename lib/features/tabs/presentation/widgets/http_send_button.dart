// HTTP-only action. In-flight updates switch this button without rebuilding
// the URL field, method selector, save or export controls.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/l10n/l10n.dart';

class HttpSendButton extends StatelessWidget {
  const HttpSendButton({
    required this.tabId,
    required this.isNarrow,
    super.key,
  });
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
    final style = TextStyle(
      fontSize: layout.fontSizeTitle,
      fontWeight: context.appTypography.displayWeight,
    );
    return Tooltip(
      message: sending
          ? context.l10n.cancelRequest
          : context.l10n.sendTooltip(sendHint),
      child: context.appDecoration.wrapInteractive(
        child: ElevatedButton(
          onPressed: sending
              ? () => context.read<TabsBloc>().add(
                  CancelRequest(tabId),
                )
              : () => dispatchPreflight(
                  context,
                  tabId,
                ),
          style: ElevatedButton.styleFrom(
            backgroundColor: sending ? theme.colorScheme.error : null,
            foregroundColor: sending ? theme.colorScheme.onError : null,
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow
                  ? layout.controlSpacing
                  : layout.buttonPaddingHorizontal,
              vertical: layout.inputPaddingVertical,
            ),
            visualDensity: VisualDensity.standard,
            minimumSize: Size(0, layout.controlHeight),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(
                opacity: animation,
                child: child,
              ),
            ),
            child: sending
                ? Row(
                    key: const ValueKey('cancel'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: layout.smallIconSize,
                        child: CircularProgressIndicator(
                          strokeWidth: layout.sendSpinnerStroke,
                          color: theme.colorScheme.onError,
                          backgroundColor: Colors.transparent,
                        ),
                      ),
                      SizedBox(
                        width: isNarrow
                            ? layout.tabSpacing / 2
                            : layout.tabSpacing,
                      ),
                      Text(
                        isNarrow ? context.l10n.stop : context.l10n.cancel,
                        style: style,
                      ),
                    ],
                  )
                : Text(
                    context.l10n.send,
                    key: const ValueKey('send'),
                    style: style,
                  ),
          ),
        ),
      ),
    );
  }
}
