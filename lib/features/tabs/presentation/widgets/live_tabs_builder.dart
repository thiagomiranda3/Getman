// Rebuild from the live workspace without retaining a historical TabsState.
// Prefer BlocSelector for simple projections. Use this for comparisons that
// depend on both snapshots (e.g. identity checks on large response bodies).
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';

/// A filtered BlocBuilder caches the entire last accepted state. That pins
/// every tab's old response even when this widget only needs one field.
/// BlocListener advances its previous state on every emission. Use its
/// filter to schedule builds and read the latest state on the first frame,
/// an accepted change, a new widget input or a theme change. Children and
/// callbacks must keep only the fields they display.
class LiveTabsBuilder extends StatefulWidget {
  const new({
    required this.buildWhen,
    required this.builder,
    this.listenWhen,
    this.listener,
    super.key,
  }) : assert(
         (listenWhen == null) == (listener == null),
         'Provide both listener and listenWhen, or neither.',
       );

  final BlocBuilderCondition<TabsState> buildWhen;
  final BlocWidgetBuilder<TabsState> builder;
  final BlocListenerCondition<TabsState>? listenWhen;
  final BlocWidgetListener<TabsState>? listener;

  @override
  State<LiveTabsBuilder> createState() => _LiveTabsBuilderState();
}

class _LiveTabsBuilderState extends State<LiveTabsBuilder> {
  @override
  Widget build(BuildContext context) {
    final tabs = context.select<TabsBloc, TabsBloc>((bloc) => bloc);
    return BlocListener<TabsBloc, TabsState>(
      bloc: tabs,
      listenWhen: (previous, current) {
        // Preserve BlocConsumer's order and single stream subscription.
        if (widget.listenWhen?.call(previous, current) ?? false) {
          widget.listener!(context, current);
        }
        return widget.buildWhen(previous, current);
      },
      listener: (_, _) => setState(() {}),
      child: widget.builder(context, tabs.state),
    );
  }
}
