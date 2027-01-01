// Common scrollable surface for request actions on desktop and phones.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';

class ToolDialog extends StatelessWidget {
  const new(
    this.title,
    this.children, {
    super.key,
    this.actions = const [],
    this.icon,
  });
  final String title;
  final IconData? icon;
  final List<Widget> children;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => ResponsiveDialogScaffold(
    title: icon == null ? Text(title) : DialogHeading(icon!, title),
    content: DialogList(children),
    actions: [
      TextButton(
        onPressed: () => dismissCurrentDialog(context),
        child: Text(context.l10n.close),
      ),
      ...actions,
    ],
  );
}

HttpRequestTabEntity? liveTab(BuildContext context, String id) {
  final state = context.read<TabsBloc>().state;
  return state.tabs.byId(id) ?? state.findTab(id);
}
