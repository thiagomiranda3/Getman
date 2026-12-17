// Shared row layout and input lifecycle for settings panes. Numeric edits
// commit on focus loss, submission or dismissal. Partial input stays local.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';

class SettingsNumberField extends StatefulWidget {
  const new({
    required this.read,
    required this.update,
    this.fieldKey,
    super.key,
  });
  final int Function(SettingsEntity) read;
  final SettingsEvent Function(int) update;
  final Key? fieldKey;
  @override
  State<SettingsNumberField> createState() => _SettingsNumberFieldState();
}

class _SettingsNumberFieldState extends State<SettingsNumberField> {
  final _focus = FocusNode();
  late final TextEditingController _controller;
  late final SettingsBloc _bloc;

  @override
  void initState() {
    super.initState();
    _bloc = context.read<SettingsBloc>();
    _controller = TextEditingController(
      text: widget.read(_bloc.state.settings).toString(),
    );
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    if (_bloc.isClosed) return;
    final value = int.tryParse(_controller.text.trim());
    final current = widget.read(_bloc.state.settings);
    if (value != null && value != current) _bloc.add(widget.update(value));
    // Even if clamping produces the previous value there may be no emission.
    _echo(current);
  }

  void _echo(int value) {
    final text = value.toString();
    if (_controller.text != text) _controller.text = text;
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    if (_focus.hasFocus) _commit();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return BlocListener<SettingsBloc, SettingsState>(
      listenWhen: (p, n) => widget.read(p.settings) != widget.read(n.settings),
      listener: (_, state) {
        if (!_focus.hasFocus) _echo(widget.read(state.settings));
      },
      child: SizedBox(
        width: layout.settingsNumberWidth,
        child: TextField(
          key: widget.fieldKey,
          keyboardType: TextInputType.number,
          controller: _controller,
          focusNode: _focus,
          decoration: settingsInputDecoration(context),
          onSubmitted: (_) => _focus.unfocus(),
        ),
      ),
    );
  }
}

InputDecoration settingsInputDecoration(BuildContext context, {String? hint}) {
  final layout = context.appLayout;
  return InputDecoration(
    hintText: hint,
    isDense: true,
    contentPadding: EdgeInsets.symmetric(
      horizontal: layout.inputPadding,
      vertical: layout.inputPaddingVertical,
    ),
  );
}

Widget settingsToggle(
  BuildContext context, {
  required String title,
  required bool value,
  required ValueChanged<bool> onChanged,
  IconData? icon,
  String? subtitle,
  Key? switchKey,
}) {
  return SettingRow(
    title: title,
    subtitle: subtitle,
    icon: icon,
    onTap: () => onChanged(!value),
    trailing: KeyedSubtree(
      key: switchKey,
      child: context.appComponents.toggle(
        context,
        value: value,
        onChanged: onChanged,
      ),
    ),
  );
}

/// A single labelled settings row with a uniform vertical rhythm: a leading
/// icon + title, an optional [trailing] control on the right, an optional
/// [subtitle], and an optional full-width [below] control (e.g. the proxy
/// text field).
class SettingRow extends StatelessWidget {
  const new({
    required this.title,
    super.key,
    this.icon,
    this.subtitle,
    this.trailing,
    this.below,
    this.onTap,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final Widget? below;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    // A transparent Material gives tiles their own ink on frosted surfaces.
    final tile = Material(
      type: MaterialType.transparency,
      child: ListTile(
        contentPadding: EdgeInsets.symmetric(horizontal: layout.inputPadding),
        minLeadingWidth: layout.iconSize,
        horizontalTitleGap: layout.controlSpacing,
        leading: icon == null ? null : Icon(icon, size: layout.iconSize),
        title: Text(
          title,
          style: TextStyle(
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: TextStyle(fontSize: layout.fontSizeSmall)),
        trailing: trailing,
        onTap: onTap,
      ),
    );
    if (below == null) return tile;
    return Column(
      children: [
        tile,
        Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.inputPadding),
          child: below,
        ),
        SizedBox(height: layout.tabSpacing),
      ],
    );
  }
}
