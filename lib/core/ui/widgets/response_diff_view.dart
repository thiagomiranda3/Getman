// Read-only unified response diff view: status/header summary above a
// per-line-colored body diff, driven by a precomputed ResponseDiffModel.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/comparison_status_badge.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/line_diff.dart';
import 'package:getman/core/utils/response_diff_builder.dart';
import 'package:getman/l10n/l10n.dart';

/// Read-only unified diff of the current response (left) vs a chosen target
/// (right). Renders a status/header summary above a per-line-colored body diff.
class ResponseDiffView extends StatelessWidget {
  const new({
    required this.model,
    required this.leftLabel,
    required this.rightLabel,
    this.requestVersions = false,
    super.key,
  });

  final ResponseDiffModel model;
  final String leftLabel;
  final String rightLabel;
  final bool requestVersions;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final headers = model.headerDeltas;
    return ResponsiveDialogScaffold(
      title: Text(
        requestVersions
            ? context.l10n.versionDiff
            : context.l10n.compareResponseTitle,
      ),
      content: SizedBox(
        width: layout.dialogWidth * 1.6,
        // One viewport keeps the body reachable even if headers alone
        // exceed the available height. Both lists build visible rows lazily.
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: layout.settingsDialogHeight),
          child: CustomScrollView(
            shrinkWrap: true,
            slivers: [
              SliverToBoxAdapter(
                child: requestVersions
                    ? Text('$leftLabel → $rightLabel')
                    : _summary(context),
              ),
              if (!requestVersions && headers.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.only(top: layout.tabSpacing / 2),
                  sliver: SliverList.builder(
                    itemCount: headers.length,
                    itemBuilder: (context, index) =>
                        _headerRow(context, headers[index]),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.only(top: layout.sectionSpacing / 2),
                sliver: _body(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }

  Widget _summary(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);

    final headerCount = model.headerDeltas.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _source(context, leftLabel, model.leftStatus),
        SizedBox(height: layout.tabSpacing),
        _source(context, rightLabel, model.rightStatus),
        SizedBox(height: layout.tabSpacing),
        Text(
          headerCount == 0
              ? context.l10n.sameHeaders
              : context.l10n.changedHeaders(headerCount),
          style: TextStyle(
            fontSize: layout.fontSizeSmall,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _source(BuildContext context, String label, int code) {
    final layout = context.appLayout;
    return Row(
      children: [
        ComparisonStatusBadge(code),
        SizedBox(width: layout.tabSpacing),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.titleWeight,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  Widget _headerRow(BuildContext context, HeaderDelta d) {
    final palette = context.appPalette;
    final layout = context.appLayout;
    final color = d.isAdded
        ? palette.diffAddedForeground
        : d.isRemoved
        ? palette.diffRemovedForeground
        : Theme.of(context).colorScheme.onSurface;
    final glyph = d.isAdded
        ? '+'
        : d.isRemoved
        ? '-'
        : '~';
    final value = d.isChanged
        ? '${d.left} → ${d.right}'
        : d.right ?? d.left ?? '';
    return Text(
      '$glyph ${d.key}: $value',
      style: TextStyle(
        fontFamily: context.appTypography.codeFontFamily,
        fontSize: layout.fontSizeSmall,
        color: color,
      ),
    );
  }

  Widget _body(BuildContext context) {
    final layout = context.appLayout;
    final palette = context.appPalette;

    if (model.tooLarge) {
      return _note(context, context.l10n.diffLimit);
    }
    if (model.bodiesIdentical) {
      return _note(
        context,
        model.headerDeltas.isEmpty && model.leftStatus == model.rightStatus
            ? context.l10n.sameResponses
            : context.l10n.sameBodies,
      );
    }

    return DecoratedSliver(
      decoration: BoxDecoration(color: palette.codeBackground),
      sliver: SliverPadding(
        padding: EdgeInsets.all(layout.pagePadding / 2),
        sliver: SliverList.builder(
          itemCount: model.bodyLines.length,
          itemBuilder: (context, index) =>
              _line(context, model.bodyLines[index]),
        ),
      ),
    );
  }

  Widget _line(BuildContext context, DiffLine line) {
    final layout = context.appLayout;
    final palette = context.appPalette;
    final theme = Theme.of(context);

    late final Color fg;
    late final Color bg;
    late final String glyph;
    Key? glyphKey;
    switch (line.kind) {
      case DiffLineKind.added:
        fg = palette.diffAddedForeground;
        bg = palette.diffAddedBackground;
        glyph = '+';
        glyphKey = const ValueKey('diff_gutter_added');
      case DiffLineKind.removed:
        fg = palette.diffRemovedForeground;
        bg = palette.diffRemovedBackground;
        glyph = '-';
        glyphKey = const ValueKey('diff_gutter_removed');
      case DiffLineKind.equal:
        fg = theme.colorScheme.onSurface;
        bg = Colors.transparent;
        glyph = ' ';
    }

    final codeStyle = TextStyle(
      fontFamily: context.appTypography.codeFontFamily,
      fontSize: layout.fontSizeCode,
      color: fg,
    );

    return ColoredBox(
      color: bg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(glyph, key: glyphKey, style: codeStyle),
          SizedBox(width: layout.tabSpacing),
          Expanded(child: Text(line.text, style: codeStyle)),
        ],
      ),
    );
  }

  Widget _note(BuildContext context, String text) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.all(context.appLayout.pagePadding),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: context.appLayout.fontSizeNormal,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
