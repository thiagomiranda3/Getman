// Shared row layout and input lifecycle for settings panes. Numeric edits
// commit on focus loss, submission, dismissal or a shutdown checkpoint.
// Partial input stays local and a checkpoint never moves the selection.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/settings_section.dart';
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

  /// Native exit and update requests can arrive without a focus change.
  /// Only the active numeric field of this workspace can submit a draft.
  static bool flushFocused(SettingsBloc? settings) =>
      _NumberFocus.current?.submit(settings) ?? false;

  @override
  State<SettingsNumberField> createState() => _SettingsNumberFieldState();
}

class _NumberFocus extends FocusNode {
  new(this.submit);
  final bool Function(SettingsBloc?) submit;

  // Desktop and web suspend focus at the root when the window goes
  // inactive. The scopes remember the field for resume or an explicit
  // quit while hidden. A normal blur must still commit immediately.
  static _NumberFocus? get current {
    final manager = FocusManager.instance;
    var node = manager.primaryFocus;
    if (node == manager.rootScope &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      while (node is FocusScopeNode) {
        node = node.focusedChild;
      }
    }
    return node is _NumberFocus ? node : null;
  }
}

class _SettingsNumberFieldState extends State<SettingsNumberField> {
  late final _focus = _NumberFocus(
    (settings) =>
        identical(settings, _bloc) &&
        !_controller.value.composing.isValid &&
        _submit(),
  );
  bool _edited = false;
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
    if (_focus != _NumberFocus.current) _commit();
  }

  bool _submit() {
    if (!_edited || _bloc.isClosed) return false;
    final value = int.tryParse(_controller.text.trim());
    if (value == null) return false;
    _edited = false;
    if (value == widget.read(_bloc.state.settings)) return false;
    _bloc.add(widget.update(value));
    return true;
  }

  void _commit() {
    if (_bloc.isClosed) return;
    _submit();
    _edited = false;
    // Even if clamping produces the previous value there may be no emission.
    _echo(widget.read(_bloc.state.settings));
  }

  void _echo(int value) {
    final text = value.toString();
    if (_controller.text != text) _controller.text = text;
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    if (_edited) _submit();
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
        if (_focus != _NumberFocus.current) _echo(widget.read(state.settings));
      },
      child: SizedBox(
        width: layout.settingsNumberWidth,
        child: TextField(
          key: widget.fieldKey,
          style: settingsFieldStyle(context),
          textAlign: TextAlign.end,
          keyboardType: TextInputType.number,
          controller: _controller,
          focusNode: _focus,
          decoration: settingsInputDecoration(context),
          onChanged: (_) => _edited = true,
          onSubmitted: (_) => _focus.unfocus(),
        ),
      ),
    );
  }
}

TextStyle? settingsFieldStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: context.appLayout.fontSizeNormal,
      fontWeight: context.appTypography.titleWeight,
      color: Theme.of(context).colorScheme.onSurface,
    );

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
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
            fontSize: layout.fontSizeNormal,
            fontWeight: context.appTypography.titleWeight,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: settingsDescriptionStyle(context)),
        // An editable field owns a separate semantics node. Its value
        // alone can't distinguish connection, send and receive timeouts.
        trailing: trailing is SettingsNumberField
            ? Semantics(label: title, child: trailing)
            : trailing,
        onTap: onTap,
      ),
    );
    if (below == null) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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

/// Bounded choice field. Give the label its own line if the control would
/// crowd it out on a small screen or with enlarged text.
class SettingsChoice extends StatelessWidget {
  const new({
    required this.title,
    required this.icon,
    required this.fieldKey,
    required this.value,
    required this.items,
    required this.onChanged,
    super.key,
  });

  final String title;
  final IconData icon;
  final Key fieldKey;
  final String value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final colors = Theme.of(context).colorScheme;
    final fontSize = layout.fontSizeNormal;
    final width =
        layout.settingsChoiceWidth *
        MediaQuery.textScalerOf(context).scale(fontSize) /
        fontSize;
    final radius = BorderRadius.circular(context.appShape.inputRadius);
    final field = DecoratedBox(
      decoration: BoxDecoration(
        color:
            Theme.of(context).inputDecorationTheme.fillColor ?? colors.surface,
        border: Border.all(
          color: Theme.of(context).dividerColor,
          width: layout.borderThin,
        ),
        borderRadius: radius,
      ),
      child: DropdownButton<String>(
        key: fieldKey,
        value: value,
        isExpanded: true,
        isDense: true,
        padding: EdgeInsets.symmetric(
          horizontal: layout.controlSpacing,
          vertical: layout.inputPaddingVertical,
        ),
        borderRadius: radius,
        iconSize: layout.smallIconSize,
        underline: const SizedBox.shrink(),
        style: settingsFieldStyle(context)
            ?.copyWith(overflow: TextOverflow.ellipsis),
        items: items,
        onChanged: onChanged,
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final stacked =
            bounds.maxWidth <
            width + layout.tabMinWidth + layout.inputPadding * 2;
        return SettingRow(
          title: title,
          icon: icon,
          trailing: stacked ? null : SizedBox(width: width, child: field),
          below: stacked ? field : null,
        );
      },
    );
  }
}
