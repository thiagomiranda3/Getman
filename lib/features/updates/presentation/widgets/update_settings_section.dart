// GENERAL-tab auto-update settings block; see class doc below. Hidden on web.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/settings_controls.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';

/// GENERAL-tab settings block: "check on startup" toggle + a manual
/// "Check for updates" button. Hidden on web (no desktop updater there).
class UpdateSettingsSection extends StatefulWidget {
  const new({this.tabs, super.key});
  final TabController? tabs;

  @override
  State<UpdateSettingsSection> createState() => _UpdateSettingsSectionState();
}

class _UpdateSettingsSectionState extends State<UpdateSettingsSection>
    with WidgetsBindingObserver {
  ManualUpdateCheck? _check;
  int? _initialTab;
  String? _message;

  void _leave() {
    if (_check == null) return;
    _check?.leave();
    _check = null;
    widget.tabs?.removeListener(_tabChanged);
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // updat may first report the result on the frame after resuming.
    if (state != AppLifecycleState.resumed) _leave();
  }

  void _tabChanged() {
    if (widget.tabs?.index != _initialTab) _leave();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A second route may be gone again by the time the check finishes.
    if (ModalRoute.isCurrentOf(context) == false) {
      _leave();
      _message = null;
    }
  }

  @override
  void didUpdateWidget(UpdateSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tabs != oldWidget.tabs) {
      oldWidget.tabs?.removeListener(_tabChanged);
      _leave();
    }
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  void _checkNow(UpdateController controller) {
    final route = ModalRoute.of(context);
    if (route?.isCurrent == false) return;
    final focus = FocusManager.instance.primaryFocus;
    _leave();
    _initialTab = widget.tabs?.index;
    widget.tabs?.addListener(_tabChanged);
    WidgetsBinding.instance.addObserver(this);
    if (_message != null) setState(() => _message = null);
    _check = ManualUpdateCheck(
      isCurrent: () {
        // A pop or push takes effect before the next widget rebuild.
        if (!mounted || route?.isCurrent == false) return false;
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
          return false;
        }
        // The same page also contains editable limits. Don't steal a draft.
        final current = FocusManager.instance.primaryFocus;
        final field = current?.context;
        return current == focus ||
            field == null ||
            !field.mounted ||
            field.findAncestorStateOfType<EditableTextState>() == null;
      },
      onMessage: (text) {
        _leave();
        setState(() => _message = text);
      },
    );
    controller.checkNow(from: _check);
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || const bool.fromEnvironment('GETMAN_PORTABLE')) {
      return const SizedBox.shrink();
    }
    final layout = context.appLayout;
    final controller = context.read<UpdateController>();
    final bloc = context.read<SettingsBloc>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BlocBuilder<SettingsBloc, SettingsState>(
          buildWhen: (p, n) =>
              p.settings.checkForUpdatesOnStartup !=
              n.settings.checkForUpdatesOnStartup,
          builder: (context, state) => settingsToggle(
            context,
            title: context.l10n.startupUpdate,
            icon: Icons.system_update,
            switchKey: const ValueKey('check_updates_switch'),
            value: state.settings.checkForUpdatesOnStartup,
            onChanged: (v) =>
                bloc.add(UpdateCheckForUpdatesOnStartup(enabled: v)),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: layout.inputPadding,
            vertical: layout.tabSpacing,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: layout.tabSpacing,
              runSpacing: layout.tabSpacing,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.updates,
                      style: TextStyle(
                        fontSize: layout.fontSizeNormal,
                        fontWeight: context.appTypography.titleWeight,
                      ),
                    ),
                    SizedBox(height: layout.inputPaddingVertical),
                    AnimatedBuilder(
                      animation: controller,
                      builder: (context, _) {
                        final current = controller.currentVersion;
                        final latest = controller.backgroundVersion;
                        final label = current == null
                            ? 'Getman'
                            : latest == null
                            ? 'Getman $current'
                            : context.l10n.versionAvailable(current, latest);
                        final style = TextStyle(fontSize: layout.fontSizeSmall);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: style),
                            if (latest == null && _message != null)
                              Semantics(
                                liveRegion: true,
                                child: Text(_message!, style: style),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
                TextButton(
                  key: const ValueKey('check_updates_button'),
                  onPressed: () => _checkNow(controller),
                  child: Text(context.l10n.checkUpdates),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
