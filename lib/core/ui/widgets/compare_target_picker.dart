// Response-diff target picker: CompareTarget/CompareTargetSource model a
// selectable prior response (saved example, history, or this tab's
// time-travel timeline); CompareTargetPicker is a pure presentational
// dialog listing them in three sections and popping the chosen target.
import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/comparison_status_badge.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

/// Where a compare target came from.
enum CompareTargetSource { example, history, timeline }

/// A selectable response to diff the current tab against. Carries the
/// reconstructed [response] so the caller does no rebuild work after a pick.
class CompareTarget extends Equatable {
  const new({
    required this.id,
    required this.source,
    required this.label,
    required this.subtitle,
    required this.response,
  });

  final String id;
  final CompareTargetSource source;
  final String label;
  final String subtitle;
  final HttpResponseEntity response;

  @override
  List<Object?> get props => [id, source, label, subtitle, response];
}

/// Groups previous responses, saved examples and matching history by source.
/// A pure presentational atom — passed its data, never reads blocs. Pops the
/// chosen [CompareTarget] (or null on cancel) via the dialog Navigator.
class CompareTargetPicker extends StatelessWidget {
  const new({
    required this.examples,
    required this.history,
    this.timeline = const [],
    super.key,
  });

  final List<CompareTarget> examples;
  final List<CompareTarget> history;

  /// Earlier responses from this tab's time-travel history.
  final List<CompareTarget> timeline;

  @override
  Widget build(BuildContext context) {
    return ResponsiveDialogScaffold(
      title: Text(context.l10n.compareWith),
      content: SizedBox(
        width: context.appLayout.dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (timeline.isNotEmpty) ...[
                _section(context, context.l10n.previousResponses, timeline),
                SizedBox(height: context.appLayout.sectionSpacing / 2),
              ],
              _section(context, context.l10n.savedExamples, examples),
              SizedBox(height: context.appLayout.sectionSpacing / 2),
              _section(context, context.l10n.recent, history),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(context.l10n.cancel),
        ),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    String heading,
    List<CompareTarget> targets,
  ) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final title = Text(
      heading,
      style: TextStyle(
        fontSize: layout.fontSizeSmall,
        fontWeight: context.appTypography.displayWeight,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (targets.isEmpty) {
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: layout.tabSpacing,
        children: [
          title,
          Text(
            context.l10n.noneLabel,
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        title,
        SizedBox(height: layout.tabSpacing),
        for (final t in targets) _row(context, t),
      ],
    );
  }

  Widget _row(BuildContext context, CompareTarget target) {
    final layout = context.appLayout;
    final theme = Theme.of(context);

    return context.appDecoration.wrapInteractive(
      child: InkWell(
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
        onTap: () => Navigator.of(context).pop(target),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(layout.controlHeight, context.touchTargetMin),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: layout.tabSpacing / 2,
              horizontal: layout.tabSpacing,
            ),
            child: Row(
              children: [
                ComparisonStatusBadge(target.response.statusCode),
                SizedBox(width: layout.tabSpacing),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        target.label,
                        style: TextStyle(
                          fontSize: layout.fontSizeNormal,
                          fontWeight: context.appTypography.titleWeight,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        target.subtitle,
                        style: TextStyle(
                          fontSize: layout.fontSizeSmall,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: layout.smallIconSize,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
