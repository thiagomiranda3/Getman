// Duration control shared by the wide metadata row and compact status ribbon.
// Bars use cumulative measurements, including each manually followed redirect.
import 'dart:async';

import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

class TimingWaterfall extends StatelessWidget {
  const new({required this.response, required this.child, super.key});
  final HttpResponseEntity response;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final times = response.timingUs;
    if (times.length < 2 || times.last <= 0) return child;
    return Tooltip(
      message: context.l10n.timingTitle,
      child: InkWell(
        onTap: () => unawaited(
          showResponsiveDialog<void>(
            context,
            handleEscape: true,
            builder: (context) {
              final strings = context.l10n;
              final layout = context.appLayout;
              final colors = Theme.of(context).colorScheme;
              String label(int i) {
                if (i == times.length - 1) return strings.timingBody;
                if (i == times.length - 2) return strings.timingHeaders;
                return '${strings.timingRedirect} ${i + 1}';
              }

              String ms(int us) => '${(us / 1000).toStringAsFixed(2)} ms';
              Widget segment(int i) {
                final start = i == 0 ? 0 : times[i - 1];
                final elapsed = times[i] - start;
                return Padding(
                  padding: EdgeInsets.only(bottom: layout.sectionSpacing),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(label(i))),
                          Text(ms(elapsed)),
                        ],
                      ),
                      SizedBox(height: layout.tabSpacing),
                      SizedBox(
                        height: layout.smallIconSize,
                        child: ColoredBox(
                          color: colors.surfaceContainerHighest,
                          child: Row(
                            children: [
                              if (start > 0) Spacer(flex: start),
                              if (elapsed > 0)
                                Expanded(
                                  flex: elapsed,
                                  child: ColoredBox(
                                    color: i.isEven
                                        ? colors.primary
                                        : colors.secondary,
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                              if (times[i] < times.last)
                                Spacer(flex: times.last - times[i]),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return ResponsiveDialogScaffold(
                title: DialogHeading(
                  Icons.waterfall_chart,
                  strings.timingTitle,
                ),
                content: SizedBox(
                  width: layout.dialogWidth,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < times.length; i++) segment(i),
                        Text(
                          '${strings.time} · ${ms(times.last)}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        SizedBox(height: layout.sectionSpacing),
                        Text(strings.timingHint),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => dismissCurrentDialog(context),
                    child: Text(strings.close),
                  ),
                ],
              );
            },
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: context.appLayout.tabSpacing,
          children: [
            Icon(Icons.waterfall_chart, size: context.appLayout.smallIconSize),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}
