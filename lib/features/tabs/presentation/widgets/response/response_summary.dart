// Shared status ribbon. Re-sends replace the measurements in their existing
// space and leave the old body readable. The toolbar stays mounted so late
// baseline checks and outgoing requests cannot move the reader's viewport.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_feedback.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_history_timeline.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_origin.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_tools.dart';
import 'package:getman/features/tabs/presentation/widgets/response/timing_waterfall.dart';
import 'package:getman/l10n/l10n.dart';

class ResponseSummary extends StatelessWidget {
  const new({required this.tab, this.compact = false, super.key});

  final HttpRequestTabEntity tab;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (tab.response == null) {
      return ResponseFeedback.pending(tab.scriptExecutionPhase);
    }
    final notice = responseNotice(context, tab);
    final layout = context.appLayout;
    return LayoutBuilder(
      builder: (context, bounds) {
        final pills =
            compact || bounds.maxWidth < layout.responseFullMetricWidth;
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: layout.tabSpacing,
          runSpacing: layout.tabSpacing,
          children: [
            Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                Visibility(
                  visible: !tab.isSending,
                  maintainState: true,
                  maintainSize: true,
                  maintainAnimation: true,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: layout.controlHeight,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      heightFactor: 1,
                      widthFactor: 1,
                      child: _Measurements(tab: tab, compact: pills),
                    ),
                  ),
                ),
                if (tab.isSending)
                  Positioned.fill(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ResponseFeedback.pending(
                        tab.scriptExecutionPhase,
                        previous: true,
                      ),
                    ),
                  ),
              ],
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: layout.tabSpacing,
              runSpacing: layout.tabSpacing,
              children: [
                ResponseTools(tab: tab),
                if (tab.responseHistory.isNotEmpty ||
                    tab.responseOrigin != null ||
                    notice != null)
                  ResponseHistoryTimeline(
                    notice: notice,
                    tabId: tab.tabId,
                    history: tab.responseHistory,
                    viewedHistoryEntryId: tab.viewedHistoryEntryId,
                    enabled: !tab.isSending,
                    compact: pills,
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Measurements extends StatelessWidget {
  const new({required this.tab, required this.compact});
  final HttpRequestTabEntity tab;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final response = tab.response!;
    if (tab.displayedFailure case final type?) {
      return ResponseFeedback.failure(type);
    }
    final layout = context.appLayout;
    final strings = context.l10n;
    final slots = context.appComponents;
    final secondary = Theme.of(context).colorScheme.secondary;
    final widths = layout.responseMetricWidths(pills: compact);
    Widget metric(String label, String value, double width) => ConstrainedBox(
      constraints: BoxConstraints(minWidth: width),
      child: compact
          ? _Pill(label: value, color: secondary)
          : slots.metric(context, label: label, value: value),
    );
    final environment = sentEnvironmentLabel(strings, tab.responseOrigin);
    final status = ConstrainedBox(
      constraints: BoxConstraints(minWidth: widths.status),
      child: compact
          ? _Pill(
              label: response.statusCode.toString(),
              color: context.appPalette.statusAccent(response.statusCode),
            )
          : slots.statusBadge(context, statusCode: response.statusCode),
    );
    return DefaultTextStyle.merge(
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: layout.tabSpacing,
        runSpacing: layout.tabSpacing,
        children: [
          if (environment == null)
            status
          else
            Tooltip(message: environment, child: status),
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: widths.time + layout.tabSpacing + layout.smallIconSize,
            ),
            child: TimingWaterfall(
              response: response,
              child: metric(
                strings.time,
                '${response.durationMs} ms',
                widths.time,
              ),
            ),
          ),
          metric(
            strings.size,
            formatBytes(responseSizeBytes(response)),
            widths.size,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const new({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(
          color: Theme.of(context).dividerColor,
          width: layout.borderThin,
        ),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: context.appPalette.onColor(color),
          fontWeight: context.appTypography.displayWeight,
          fontSize: layout.fontSizeNormal,
        ),
      ),
    );
  }
}
