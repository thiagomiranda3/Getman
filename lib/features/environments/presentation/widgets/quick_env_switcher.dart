// Cmd/Ctrl+E quick switcher: arrow-navigable list of "No Environment" plus
// every saved environment, dispatching UpdateActiveEnvironmentId directly
// (no new bloc) -- a smaller sibling of CommandPalette scoped to envs only.

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/ui/widgets/suggestion_menu.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/l10n/l10n.dart';

/// Cmd/Ctrl+E quick switcher: an arrow-navigable list of `No Environment` plus
/// every saved environment. A smaller sibling of `CommandPalette` scoped to
/// environments only, with no text search. Reads both blocs at open time
/// (passed in by [show]) and dispatches the existing
/// [UpdateActiveEnvironmentId] event — no new bloc.
class QuickEnvSwitcher extends StatefulWidget {
  const new({
    required this.environments,
    required this.activeId,
    required this.settingsBloc,
    this.environmentsBloc,
    super.key,
  });

  /// Snapshot of the env list read at open time.
  final List<EnvironmentEntity> environments;

  /// Active environment id at open time; null == No Environment.
  final String? activeId;

  /// Held so the widget can dispatch the switch itself, mirroring how
  /// `CommandPalette` holds [SettingsBloc].
  final SettingsBloc settingsBloc;

  // Keep the displayed order stable. Recheck the ID and label before
  // committing a choice, even if a change has not painted yet.
  final EnvironmentsBloc? environmentsBloc;

  static Future<void> show(BuildContext context) {
    final environmentsBloc = context.read<EnvironmentsBloc>();
    final envState = environmentsBloc.state;
    final settingsBloc = context.read<SettingsBloc>();
    return showResponsiveDialog<void>(
      context,
      builder: (_) => QuickEnvSwitcher(
        environments: envState.environments,
        environmentsBloc: environmentsBloc,
        activeId: settingsBloc.state.settings.activeEnvironmentId,
        settingsBloc: settingsBloc,
      ),
    );
  }

  @override
  State<QuickEnvSwitcher> createState() => _QuickEnvSwitcherState();
}

class _QuickEnvSwitcherState extends State<QuickEnvSwitcher> {
  late List<EnvironmentEntity> _items = widget.environments;
  late String? _active = widget.activeId;
  bool _updated = false;
  bool _refreshPending = false;

  // Row zero is always "No Environment", also the fallback for a missing ID.
  int _indexOf(String? id) => _items.indexWhere((e) => e.id == id) + 1;
  EnvironmentEntity? _item(int i) => i == 0 ? null : _items[i - 1];

  late final _selected = ValueNotifier<int>(_indexOf(_active));
  late final _scroll = SuggestionScrollController(
    itemCount: () => _items.length + 1,
    selected: () => _selected.value,
  );

  @override
  void dispose() {
    _scroll.dispose();
    _selected.dispose();
    super.dispose();
  }

  void _moveSelection(int delta) {
    _selected.value = (_selected.value + delta).clamp(0, _items.length);
    _scroll.revealSelected();
    if (_updated) setState(() => _updated = false);
  }

  void _invoke(EnvironmentEntity? choice) {
    if (_refreshPending ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final live = widget.environmentsBloc?.state.environments;
    if (choice != null &&
        live != null &&
        !identical(live, _items) &&
        !live.any((e) => e.id == choice.id && e.name == choice.name)) {
      // Let the new choices paint before another Enter or tap. A second
      // input in the same frame still belongs to the previous list.
      _refreshPending = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _refreshPending = false,
      );
      setState(() {
        _updated = true;
        _items = live;
        _active = widget.settingsBloc.state.settings.activeEnvironmentId;
        final renamed = _indexOf(choice.id);
        _selected.value = renamed == 0 ? _indexOf(_active) : renamed;
      });
      _scroll.revealSelected();
      return;
    }
    if (dismissCurrentDialog(context)) {
      widget.settingsBloc.add(UpdateActiveEnvironmentId(choice?.id));
    }
  }

  // The list takes one traversal stop. Tab still reaches Close and Back,
  // where Enter activates the focused button.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    // Full-screen routes have no dismissible barrier to handle Escape.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) dismissCurrentDialog(context);
      return KeyEventResult.handled;
    }
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _moveSelection(1);
      case LogicalKeyboardKey.arrowUp:
        _moveSelection(-1);
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
      case LogicalKeyboardKey.space:
        if (event is KeyDownEvent && _scroll.ensureVisibleForAcceptance()) {
          _invoke(_item(_selected.value));
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: ResponsiveDialogScaffold(
        contentHandlesScroll: true,
        title: Semantics(
          liveRegion: _updated,
          child: Text(
            _updated
                ? context.l10n.paletteUpdated
                : context.l10n.switchEnvironment,
          ),
        ),
        content: SizedBox(
          width: context.isDialogFullscreen
              ? double.maxFinite
              : layout.dialogWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: layout.quickListMaxHeight),
            child: ExcludeFocus(
              child: ListView.builder(
                controller: _scroll,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                prototypeItem: _tile(context, label: ' '),
                itemCount: _items.length + 1,
                itemBuilder: _row,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => dismissCurrentDialog(context),
            child: Text(context.l10n.close),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, int i) {
    final env = _item(i);
    final active = env?.id == _active;
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return ValueListenableBuilder<int>(
      key: ValueKey((env?.id, env?.name)),
      valueListenable: _selected,
      child: _tile(
        context,
        label: env?.name ?? context.l10n.noEnvironment,
        active: active,
        onTap: () => _invoke(env),
      ),
      builder: (context, selected, child) => MergeSemantics(
        child: Semantics(
          selected: i == selected,
          checked: active,
          inMutuallyExclusiveGroup: true,
          liveRegion: i == selected,
          child: Material(
            key: ValueKey('quick_env_row_$i'),
            animationDuration: Duration.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(context.appShape.inputRadius),
              side: i == selected
                  ? BorderSide(
                      color: theme.colorScheme.onSurface,
                      width: layout.borderThin,
                    )
                  : BorderSide.none,
            ),
            color: i == selected
                ? theme.colorScheme.primary.withValues(alpha: 0.1)
                : Colors.transparent,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    required String label,
    bool active = false,
    VoidCallback? onTap,
  }) {
    final layout = context.appLayout;
    return ListTile(
      dense: true,
      leading: active
          ? Icon(
              Icons.check,
              size: layout.smallIconSize,
              color: Theme.of(context).colorScheme.secondary,
            )
          : SizedBox(width: layout.smallIconSize),
      title: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: context.appTypography.titleWeight),
      ),
      onTap: onTap,
    );
  }
}
