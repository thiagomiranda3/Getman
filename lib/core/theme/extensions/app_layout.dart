// The AppLayout theme extension: sizes, paddings, border widths, and row
// extents that widgets pull via context.appLayout instead of hardcoded
// literals. Ships two presets, `normal` and `compact`, selected by
// SettingsEntity.isCompactMode.
import 'dart:math' as math;

import 'package:getman/core/ui/material.dart';

typedef FindBarMetrics = ({
  bool stacked,
  double height,
  bool showIcon,
  double counterWidth,
});

class AppLayout extends ThemeExtension<AppLayout> {
  const new({
    required this.isCompact,
    required this.pagePadding,
    required this.sectionSpacing,
    required this.verticalDividerWidth,
    required this.iconSize,
    required this.smallIconSize,
    required this.badgePaddingHorizontal,
    required this.badgePaddingVertical,
    required this.fontSizeTitle,
    required this.fontSizeSmall,
    required this.fontSizeNormal,
    required this.fontSizeCode,
    required this.fontSizeSubtitle,
    required this.buttonPaddingHorizontal,
    required this.buttonPaddingVertical,
    required this.inputPadding,
    required this.inputPaddingVertical,
    required this.cardOffset,
    required this.headerPaddingVertical,
    required this.headerFontSize,
    required this.tabBarHeight,
    required this.tabCloseIconSize,
    required this.tabPaddingHorizontal,
    required this.tabFontSize,
    required this.tabTitleMaxLength,
    required this.tabSpacing,
    required this.addIconSize,
    required this.dirtyStarSize,
    required this.depthPaddingMultiplier,
    required this.treeRowExtent,
    required this.sideMenuWidth,
    required this.borderThin,
    required this.borderThick,
    required this.borderHeavy,
    required this.dialogWidth,
    required this.settingsDialogWidth,
    required this.settingsDialogHeight,
    required this.splitterGrabSize,
    required this.splitterLineSize,
    required this.foldGutterWidth,
    required this.quickListMaxHeight,
    required this.mcpEditorPaneHeight,
    required this.kvDisabledRowOpacity,
    required this.kvToggleSlotWidth,
  });
  final double pagePadding;
  final double sectionSpacing;
  final double verticalDividerWidth;
  final double iconSize;
  final double smallIconSize;
  final double badgePaddingHorizontal;
  final double badgePaddingVertical;
  final double fontSizeTitle;
  final double fontSizeSmall;
  final double fontSizeNormal;
  final double fontSizeCode;
  final double fontSizeSubtitle;
  final double buttonPaddingHorizontal;
  final double buttonPaddingVertical;
  final double inputPadding;
  final double inputPaddingVertical;
  final double cardOffset;
  final double headerPaddingVertical;
  final double headerFontSize;
  final double tabBarHeight;
  final double tabCloseIconSize;
  final double tabPaddingHorizontal;
  final double tabFontSize;
  final int tabTitleMaxLength;
  final double tabSpacing;
  final double addIconSize;
  final double dirtyStarSize;
  final bool isCompact;
  final double depthPaddingMultiplier;
  final double treeRowExtent;
  final double sideMenuWidth;
  final double borderThin;
  final double borderThick;
  final double borderHeavy;
  final double dialogWidth;

  /// Width of the Settings dialog content in the centered (modal) layout.
  final double settingsDialogWidth;

  /// Soft target height of the Settings dialog content in the modal layout;
  /// capped at 70% of the screen height by the dialog itself.
  final double settingsDialogHeight;

  // re_editor pads the document by this height before laying out the
  // overlay. Its Find widget and the floating format control need the same
  // answer, computed from the pane itself rather than the whole window.
  static const double findRowMinHeight = 54;

  FindBarMetrics findBarMetrics(BoxConstraints pane, TextScaler scaler) {
    final textHeight = scaler.scale(fontSizeNormal);
    final rowHeight = math.max(
      findRowMinHeight,
      textHeight * 2 + inputPaddingVertical * 2 + borderThick,
    );
    // Leave room for a query, the current/total count and three actions.
    // Short split panes keep one row to leave text visible beneath it.
    const actions = kMinInteractiveDimension * 3;
    final room = pane.maxWidth - actions - tabSpacing * 3;
    final narrow = room < textHeight * 18 + inputPadding * 2;
    final stacked = narrow && pane.maxHeight >= rowHeight * 3;
    return (
      stacked: stacked,
      height: rowHeight * (stacked ? 2 : 1),
      showIcon: !narrow || stacked,
      counterWidth: math.max(0, room * 0.4),
    );
  }

  double get kvActionSize => iconSize;
  double get kvButtonExtent => isCompact ? 32 : 40;
  double get kvHandleSize => isCompact ? 18 : 20;
  EdgeInsets kvRowInsets({required bool phone}) => phone
      ? const EdgeInsets.all(8)
      : const EdgeInsets.symmetric(horizontal: 4, vertical: 2);
  double get fanfoldGutterWidth => 18;
  EdgeInsets get fanfoldMarkerPadding =>
      const EdgeInsets.symmetric(horizontal: 6, vertical: 4);
  EdgeInsets get fanfoldTextPadding => const EdgeInsets.symmetric(vertical: 4);
  double get settingsNumberWidth => 96;
  double get settingsChoiceWidth => isCompact ? 168 : 192;
  double get settingsDividerThickness => 1;

  /// Keep the status, duration and size columns steady for common responses.
  double get responseFullMetricWidth => isCompact ? 400 : 460;
  // Leave room for the compact measurements and four toolbar buttons
  // before adding the localized history label.
  double get responseTimelineLabelWidth => isCompact ? 552 : 640;
  double get responsePillPadding => tabSpacing / 2;
  double get responseMetricsReserve {
    final widths = responseMetricWidths(pills: true);
    return widths.status +
        widths.time +
        widths.size +
        smallIconSize +
        4 * tabSpacing;
  }

  ({double status, double time, double size}) responseMetricWidths({
    required bool pills,
  }) {
    if (pills) {
      return isCompact
          ? (status: 44.0, time: 72.0, size: 72.0)
          : (status: 52.0, time: 80.0, size: 80.0);
    }
    return isCompact
        ? (status: 112.0, time: 124.0, size: 136.0)
        : (status: 120.0, time: 132.0, size: 148.0);
  }

  /// Below this width the response table keeps COPY ALL as an icon.
  double get responseFilterMinWidth => 400;

  /// Reserve the copy action even while hidden. For two-column rows allow
  /// the value at least as much space as the name after text scaling.
  double get responseRowActionExtent => isCompact ? 32 : 36;
  double responseRowLabelWidth(double available, double scale) =>
      (available / 3).clamp(
        (isCompact ? 156 : 180) * scale,
        (isCompact ? 216 : 240) * scale,
      );
  double get responseRowRuleWidth => 1;
  EdgeInsetsDirectional get responseRowInsets => EdgeInsetsDirectional.only(
    start: inputPadding,
    top: inputPaddingVertical,
    bottom: inputPaddingVertical,
  );

  /// The longest PT/ES log direction is seven characters. Leave room for
  /// the payload at high magnification or in a narrow split.
  double get logLabelTracking => 1.5;
  double logLabelWidth(TextScaler scaler, {required double letterSpacing}) {
    // Include the inherited spacing and round the whole column up. Keep
    // the payload visible even if a large label must use a second line.
    final advance = scaler.scale(fontSizeSmall) + letterSpacing;
    return math.min(120, (advance * 7).ceilToDouble());
  }

  /// AurisPanel wraps its scrollable terminal with a heading in 15 pt
  /// display type, 11 px per inset and a single divider.
  double terminalHeaderHeight(TextScaler scaler) => 23 + scaler.scale(15) * 1.5;

  double get terminalDefaultHeight => 200;

  double panelLabelWidth({required bool narrow}) => narrow ? 64 : 120;
  double get tabMenuMinHeight => 136;
  double get openTabsMenuWidth => 320;
  double get panelMenuWidth => 260;
  double get panelMenuGap => 4;
  double get sheetHandleWidth => 40;
  double get sheetHandleHeight => 4;
  double get panelChipActionExtent => 44;
  double get panelChipLabelWidth => 160;
  EdgeInsets get tabDragPadding =>
      const EdgeInsets.symmetric(horizontal: 12, vertical: 6);
  double get tabDragElevation => 4;

  double get tabMinWidth => isCompact ? 80 : 120;
  double get tabMaxWidth => isCompact ? 150 : 250;
  double get tabActionSize => 24;
  double get toggleLabelGap => 8;
  double get treeLabelGap => 8;

  /// Deep rows still need room for a method, name, tags and actions. Keep
  /// one level of indentation even at the minimum supported sidebar width.
  double treeIndent({required double width, required int depth}) {
    final limit = (width - sidebarMinWidth + depthPaddingMultiplier).clamp(
      0.0,
      width,
    );
    return (depth * depthPaddingMultiplier).clamp(0.0, limit);
  }

  double get dirtyStarGap => 6;
  double get tabTooltipWidth => 360;
  double get tabTooltipGap => 4;
  double get tabScrollThickness => 4;
  double get newFolderLabelWidth => isCompact ? 112 : 136;
  double get brandInset => isCompact ? 3 : 5;
  double get sidebarMinWidth => 200;
  double get sidebarMaxWidth => 600;
  double get sendSpinnerStroke => 2;
  double get sendSpinnerGap => 8;

  /// Minimum inner width for the full request toolbar.
  double get urlOverflowWidth => 560;
  double methodSelectorWidth({required bool narrow}) =>
      narrow ? 56 : (isCompact ? 64 : 76);

  /// Room between related controls, including floating field labels.
  double get controlSpacing => isCompact ? 8 : 12;

  /// Keep compact section tabs short on desktop without constraining larger
  /// type or reducing touch targets. Glass segments have an inset track.
  double sectionTabHeight({
    required double scaledFontSize,
    required double minTarget,
    bool segmented = false,
  }) {
    final base = segmented
        ? (isCompact ? 29.0 : 34.0)
        : (isCompact ? 38.0 : kTextTabBarHeight);
    final label = scaledFontSize * 1.5 + 2 * badgePaddingVertical;
    return math.max(base, math.max(minTarget, label));
  }

  /// Baseline height for menu entries and primary toolbar actions.
  double get controlHeight => iconSize + 2 * inputPaddingVertical;

  /// Pointer target across a draggable divider.
  double get splitterThickness => isCompact ? 12 : 16;
  final double splitterGrabSize;
  final double splitterLineSize;

  /// Width of the code editor's fold (collapse/expand) marker gutter, rendered
  /// beside the line-number column in `JsonCodeEditor`.
  final double foldGutterWidth;

  /// Max height of the scrollable row list in compact overlays such as the
  /// quick environment switcher — caps the list so the modal stays bounded.
  final double quickListMaxHeight;

  /// Height of each JSON code editor pane (input schema + arguments) in the
  /// MCP tool detail panel.
  final double mcpEditorPaneHeight;

  /// Bound each preview independently so long results can still be copied.
  double get toolboxPreviewHeight => settingsDialogHeight / 3;

  /// Opacity applied to a disabled (unchecked) key/value editor row —
  /// parked params and disabled headers render dimmed at this alpha.
  final double kvDisabledRowOpacity;

  /// Width of the leading enable/disable checkbox slot in the key/value
  /// editor. Fixed so rows with and without a checkbox stay column-aligned.
  final double kvToggleSlotWidth;

  @override
  AppLayout copyWith({
    bool? isCompact,
    double? pagePadding,
    double? sectionSpacing,
    double? verticalDividerWidth,
    double? iconSize,
    double? smallIconSize,
    double? badgePaddingHorizontal,
    double? badgePaddingVertical,
    double? fontSizeTitle,
    double? fontSizeSmall,
    double? fontSizeNormal,
    double? fontSizeCode,
    double? fontSizeSubtitle,
    double? buttonPaddingHorizontal,
    double? buttonPaddingVertical,
    double? inputPadding,
    double? inputPaddingVertical,
    double? cardOffset,
    double? headerPaddingVertical,
    double? headerFontSize,
    double? tabBarHeight,
    double? tabCloseIconSize,
    double? tabPaddingHorizontal,
    double? tabFontSize,
    int? tabTitleMaxLength,
    double? tabSpacing,
    double? addIconSize,
    double? dirtyStarSize,
    double? depthPaddingMultiplier,
    double? treeRowExtent,
    double? sideMenuWidth,
    double? borderThin,
    double? borderThick,
    double? borderHeavy,
    double? dialogWidth,
    double? settingsDialogWidth,
    double? settingsDialogHeight,
    double? splitterGrabSize,
    double? splitterLineSize,
    double? foldGutterWidth,
    double? quickListMaxHeight,
    double? mcpEditorPaneHeight,
    double? kvDisabledRowOpacity,
    double? kvToggleSlotWidth,
  }) {
    return AppLayout(
      isCompact: isCompact ?? this.isCompact,
      pagePadding: pagePadding ?? this.pagePadding,
      sectionSpacing: sectionSpacing ?? this.sectionSpacing,
      verticalDividerWidth: verticalDividerWidth ?? this.verticalDividerWidth,
      iconSize: iconSize ?? this.iconSize,
      smallIconSize: smallIconSize ?? this.smallIconSize,
      badgePaddingHorizontal:
          badgePaddingHorizontal ?? this.badgePaddingHorizontal,
      badgePaddingVertical: badgePaddingVertical ?? this.badgePaddingVertical,
      fontSizeTitle: fontSizeTitle ?? this.fontSizeTitle,
      fontSizeSmall: fontSizeSmall ?? this.fontSizeSmall,
      fontSizeNormal: fontSizeNormal ?? this.fontSizeNormal,
      fontSizeCode: fontSizeCode ?? this.fontSizeCode,
      fontSizeSubtitle: fontSizeSubtitle ?? this.fontSizeSubtitle,
      buttonPaddingHorizontal:
          buttonPaddingHorizontal ?? this.buttonPaddingHorizontal,
      buttonPaddingVertical:
          buttonPaddingVertical ?? this.buttonPaddingVertical,
      inputPadding: inputPadding ?? this.inputPadding,
      inputPaddingVertical: inputPaddingVertical ?? this.inputPaddingVertical,
      cardOffset: cardOffset ?? this.cardOffset,
      headerPaddingVertical:
          headerPaddingVertical ?? this.headerPaddingVertical,
      headerFontSize: headerFontSize ?? this.headerFontSize,
      tabBarHeight: tabBarHeight ?? this.tabBarHeight,
      tabCloseIconSize: tabCloseIconSize ?? this.tabCloseIconSize,
      tabPaddingHorizontal: tabPaddingHorizontal ?? this.tabPaddingHorizontal,
      tabFontSize: tabFontSize ?? this.tabFontSize,
      tabTitleMaxLength: tabTitleMaxLength ?? this.tabTitleMaxLength,
      tabSpacing: tabSpacing ?? this.tabSpacing,
      addIconSize: addIconSize ?? this.addIconSize,
      dirtyStarSize: dirtyStarSize ?? this.dirtyStarSize,
      depthPaddingMultiplier:
          depthPaddingMultiplier ?? this.depthPaddingMultiplier,
      treeRowExtent: treeRowExtent ?? this.treeRowExtent,
      sideMenuWidth: sideMenuWidth ?? this.sideMenuWidth,
      borderThin: borderThin ?? this.borderThin,
      borderThick: borderThick ?? this.borderThick,
      borderHeavy: borderHeavy ?? this.borderHeavy,
      dialogWidth: dialogWidth ?? this.dialogWidth,
      settingsDialogWidth: settingsDialogWidth ?? this.settingsDialogWidth,
      settingsDialogHeight: settingsDialogHeight ?? this.settingsDialogHeight,
      splitterGrabSize: splitterGrabSize ?? this.splitterGrabSize,
      splitterLineSize: splitterLineSize ?? this.splitterLineSize,
      foldGutterWidth: foldGutterWidth ?? this.foldGutterWidth,
      quickListMaxHeight: quickListMaxHeight ?? this.quickListMaxHeight,
      mcpEditorPaneHeight: mcpEditorPaneHeight ?? this.mcpEditorPaneHeight,
      kvDisabledRowOpacity: kvDisabledRowOpacity ?? this.kvDisabledRowOpacity,
      kvToggleSlotWidth: kvToggleSlotWidth ?? this.kvToggleSlotWidth,
    );
  }

  @override
  AppLayout lerp(ThemeExtension<AppLayout>? other, double t) {
    if (other is! AppLayout) return this;
    double l(double a, double b) => (b - a) * t + a;
    return AppLayout(
      isCompact: other.isCompact,
      pagePadding: l(pagePadding, other.pagePadding),
      sectionSpacing: l(sectionSpacing, other.sectionSpacing),
      verticalDividerWidth: l(verticalDividerWidth, other.verticalDividerWidth),
      iconSize: l(iconSize, other.iconSize),
      smallIconSize: l(smallIconSize, other.smallIconSize),
      badgePaddingHorizontal: l(
        badgePaddingHorizontal,
        other.badgePaddingHorizontal,
      ),
      badgePaddingVertical: l(badgePaddingVertical, other.badgePaddingVertical),
      fontSizeTitle: l(fontSizeTitle, other.fontSizeTitle),
      fontSizeSmall: l(fontSizeSmall, other.fontSizeSmall),
      fontSizeNormal: l(fontSizeNormal, other.fontSizeNormal),
      fontSizeCode: l(fontSizeCode, other.fontSizeCode),
      fontSizeSubtitle: l(fontSizeSubtitle, other.fontSizeSubtitle),
      buttonPaddingHorizontal: l(
        buttonPaddingHorizontal,
        other.buttonPaddingHorizontal,
      ),
      buttonPaddingVertical: l(
        buttonPaddingVertical,
        other.buttonPaddingVertical,
      ),
      inputPadding: l(inputPadding, other.inputPadding),
      inputPaddingVertical: l(inputPaddingVertical, other.inputPaddingVertical),
      cardOffset: l(cardOffset, other.cardOffset),
      headerPaddingVertical: l(
        headerPaddingVertical,
        other.headerPaddingVertical,
      ),
      headerFontSize: l(headerFontSize, other.headerFontSize),
      tabBarHeight: l(tabBarHeight, other.tabBarHeight),
      tabCloseIconSize: l(tabCloseIconSize, other.tabCloseIconSize),
      tabPaddingHorizontal: l(tabPaddingHorizontal, other.tabPaddingHorizontal),
      tabFontSize: l(tabFontSize, other.tabFontSize),
      tabTitleMaxLength: other.tabTitleMaxLength,
      tabSpacing: l(tabSpacing, other.tabSpacing),
      addIconSize: l(addIconSize, other.addIconSize),
      dirtyStarSize: l(dirtyStarSize, other.dirtyStarSize),
      depthPaddingMultiplier: l(
        depthPaddingMultiplier,
        other.depthPaddingMultiplier,
      ),
      treeRowExtent: l(treeRowExtent, other.treeRowExtent),
      sideMenuWidth: l(sideMenuWidth, other.sideMenuWidth),
      borderThin: l(borderThin, other.borderThin),
      borderThick: l(borderThick, other.borderThick),
      borderHeavy: l(borderHeavy, other.borderHeavy),
      dialogWidth: l(dialogWidth, other.dialogWidth),
      settingsDialogWidth: l(settingsDialogWidth, other.settingsDialogWidth),
      settingsDialogHeight: l(settingsDialogHeight, other.settingsDialogHeight),
      splitterGrabSize: l(splitterGrabSize, other.splitterGrabSize),
      splitterLineSize: l(splitterLineSize, other.splitterLineSize),
      foldGutterWidth: l(foldGutterWidth, other.foldGutterWidth),
      quickListMaxHeight: l(quickListMaxHeight, other.quickListMaxHeight),
      mcpEditorPaneHeight: l(mcpEditorPaneHeight, other.mcpEditorPaneHeight),
      kvDisabledRowOpacity: l(kvDisabledRowOpacity, other.kvDisabledRowOpacity),
      kvToggleSlotWidth: l(kvToggleSlotWidth, other.kvToggleSlotWidth),
    );
  }

  static const normal = AppLayout(
    isCompact: false,
    pagePadding: 24,
    sectionSpacing: 24,
    verticalDividerWidth: 48,
    iconSize: 24,
    smallIconSize: 16,
    badgePaddingHorizontal: 10,
    badgePaddingVertical: 2,
    fontSizeTitle: 14,
    fontSizeSmall: 10,
    fontSizeNormal: 12,
    fontSizeCode: 13,
    fontSizeSubtitle: 18,
    buttonPaddingHorizontal: 24,
    buttonPaddingVertical: 16,
    inputPadding: 16,
    inputPaddingVertical: 8,
    cardOffset: 6,
    headerPaddingVertical: 20,
    headerFontSize: 24,
    tabBarHeight: 60,
    tabCloseIconSize: 16,
    tabPaddingHorizontal: 16,
    tabFontSize: 11,
    tabTitleMaxLength: 25,
    tabSpacing: 8,
    addIconSize: 24,
    dirtyStarSize: 16,
    depthPaddingMultiplier: 20,
    treeRowExtent: 40,
    sideMenuWidth: 300,
    borderThin: 2,
    borderThick: 3,
    borderHeavy: 4,
    dialogWidth: 400,
    settingsDialogWidth: 600,
    settingsDialogHeight: 520,
    splitterGrabSize: 40,
    splitterLineSize: 3,
    foldGutterWidth: 20,
    quickListMaxHeight: 360,
    mcpEditorPaneHeight: 160,
    kvDisabledRowOpacity: 0.45,
    kvToggleSlotWidth: 36,
  );

  static const compact = AppLayout(
    isCompact: true,
    pagePadding: 12,
    sectionSpacing: 12,
    verticalDividerWidth: 24,
    iconSize: 18,
    smallIconSize: 14,
    badgePaddingHorizontal: 6,
    badgePaddingVertical: 1,
    fontSizeTitle: 13,
    fontSizeSmall: 10,
    fontSizeNormal: 12,
    fontSizeCode: 13,
    fontSizeSubtitle: 16,
    buttonPaddingHorizontal: 16,
    buttonPaddingVertical: 12,
    inputPadding: 10,
    inputPaddingVertical: 6,
    cardOffset: 3,
    headerPaddingVertical: 12,
    headerFontSize: 20,
    tabBarHeight: 40,
    tabCloseIconSize: 12,
    tabPaddingHorizontal: 8,
    tabFontSize: 10,
    tabTitleMaxLength: 15,
    tabSpacing: 4,
    addIconSize: 18,
    dirtyStarSize: 12,
    depthPaddingMultiplier: 12,
    treeRowExtent: 32,
    sideMenuWidth: 240,
    borderThin: 2,
    borderThick: 3,
    borderHeavy: 4,
    dialogWidth: 320,
    settingsDialogWidth: 480,
    settingsDialogHeight: 440,
    splitterGrabSize: 28,
    splitterLineSize: 2,
    foldGutterWidth: 16,
    quickListMaxHeight: 280,
    mcpEditorPaneHeight: 160,
    kvDisabledRowOpacity: 0.45,
    kvToggleSlotWidth: 30,
  );
}
