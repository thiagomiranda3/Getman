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
import 'package:getman/l10n/network_failure_copy.dart';

class ResponseSummary extends StatefulWidget {
  const new({required this.tab, this.compact = false, super.key});

  final HttpRequestTabEntity tab;
  final bool compact;

  @override
  State<ResponseSummary> createState() => _ResponseSummaryState();
}

class _ResponseSummaryState extends State<ResponseSummary> {
  // Preserve pending journal reads and keyboard focus when the layout
  // changes from a wrapping group to a single row or back.
  final GlobalKey _toolsKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    if (tab.response == null) {
      if (tab.showUnsentNotice) return const InterruptedInputFeedback();
      return ResponseFeedback.pending(tab.scriptExecutionPhase);
    }
    final notice = responseNotice(context, tab);
    final waiting = tab.isSending && !tab.runningPostScript;
    final layout = context.appLayout;
    return LayoutBuilder(
      builder: (context, bounds) {
        final pills =
            widget.compact || bounds.maxWidth < layout.responseFullMetricWidth;
        Widget values(bool usePills) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            Visibility(
              visible: !waiting,
              maintainState: true,
              maintainSize: true,
              maintainAnimation: true,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: layout.controlHeight),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  widthFactor: 1,
                  child: _Measurements(tab: tab, compact: usePills),
                ),
              ),
            ),
            if (waiting)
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
        );
        final tools = Wrap(
          key: _toolsKey,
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
                compact:
                    pills ||
                    bounds.maxWidth < layout.responseTimelineLabelWidth,
              ),
          ],
        );
        if (pills || !bounds.hasBoundedWidth) {
          return Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: layout.tabSpacing,
            runSpacing: layout.tabSpacing,
            children: [values(pills), tools],
          );
        }
        // Give the tools their own space before choosing whether the
        // measurements have room for labels. A longer duration or size must
        // never be the deciding factor for moving the tools to another row.
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: layout.tabSpacing,
          children: [
            Flexible(
              child: LayoutBuilder(
                builder: (_, room) =>
                    values(room.maxWidth < layout.responseFullMetricWidth),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: bounds.maxWidth - layout.responseMetricsReserve,
              ),
              child: tools,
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
    final strings = context.l10n;
    if (tab.displayedFailure case final type?) {
      final failure = ResponseFeedback.failure(type);
      return tab.showUnsentNotice
          ? InterruptedInputFeedback(
              previous: (
                slot: failure,
                value: strings.networkFailure(type).title,
              ),
            )
          : failure;
    }
    final layout = context.appLayout;
    final slots = context.appComponents;
    final secondary = Theme.of(context).colorScheme.secondary;
    final widths = layout.responseMetricWidths(pills: compact);
    Widget metric(String label, String value, double width, String sample) =>
        ConstrainedBox(
          constraints: BoxConstraints(minWidth: width),
          child: compact
              ? _Pill(label: value, color: secondary, sample: sample)
              : slots.metric(context, label: label, value: value),
        );
    final environment = sentEnvironmentLabel(strings, tab.responseOrigin);
    final size = formatResponseSize(response);
    final sizeMetric = metric(strings.size, size, widths.size, '888.8 KB');
    final status = ConstrainedBox(
      constraints: BoxConstraints(minWidth: widths.status),
      child: compact
          ? _Pill(
              sample: '888',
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
                '88888 ms',
              ),
            ),
          ),
          if (tab.showUnsentNotice)
            InterruptedInputFeedback(previous: (slot: sizeMetric, value: size))
          else
            sizeMetric,
        ],
      ),
    );
  }
}

class _Pill extends StatefulWidget {
  const new({required this.label, required this.color, required this.sample});
  final String label;
  final String sample;
  final Color color;

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  double? _reserve;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reserve = null;
  }

  @override
  void didUpdateWidget(_Pill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sample != widget.sample) _reserve = null;
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    // Use the active font and text scaling, including a wide fallback.
    // Reserve enough space for ordinary values before the first re-send.
    final style = TextStyle(
      color: context.appPalette.onColor(widget.color),
      fontWeight: context.appTypography.displayWeight,
      fontSize: layout.fontSizeNormal,
    );
    final reserve = _reserve ??= TextPainter.computeWidth(
      text: TextSpan(
        text: widget.sample,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.responsePillPadding,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: widget.color,
        border: Border.all(
          color: Theme.of(context).dividerColor,
          width: layout.borderThin,
        ),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: reserve),
        child: Text(widget.label, textAlign: TextAlign.center, style: style),
      ),
    );
  }
}
