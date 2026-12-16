// Common scrollable surface for request actions on desktop and phones.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/l10n/l10n.dart';

class ToolDialog extends StatelessWidget {
  const ToolDialog(
    this.title,
    this.children, {
    super.key,
    this.actions = const [],
  });
  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => ResponsiveDialogScaffold(
    title: Text(title),
    content: SizedBox(
      width: context.appLayout.settingsDialogWidth,
      height: context.appLayout.settingsDialogHeight,
      child: ListView(children: children),
    ),
    actions: [
      ...actions,
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.close),
      ),
    ],
  );
}

HttpRequestTabEntity? liveTab(BuildContext context, String id) =>
    context.read<TabsBloc>().state.tabs.byId(id) ??
    context.read<TabsBloc>().state.panels.expand((p) => p.tabs).byId(id);
