// Keep a pane's live editor mounted when a theme changes its surface wrappers.
// Each instance owns its own content key so split panes remain independent.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';

class WorkspaceSurface extends StatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  State<WorkspaceSurface> createState() => _WorkspaceSurfaceState();
}

class _WorkspaceSurfaceState extends State<WorkspaceSurface> {
  final GlobalKey _content = GlobalKey();

  @override
  Widget build(BuildContext context) => context.appComponents.surface(
    context,
    child: KeyedSubtree(key: _content, child: widget.child),
  );
}
