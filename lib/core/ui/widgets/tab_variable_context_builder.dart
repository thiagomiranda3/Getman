// Assembles the layered (environment + collection + dynamic) variable
// context for a tab from live SettingsBloc/EnvironmentsBloc/TabsBloc/
// CollectionsBloc state, rebuilding only when the fields that actually feed
// it change; shared by params, headers, auth, form-data, and the body
// editor so every field offers identical suggestions.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/domain/logic/active_environment_helper.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

/// Builds the layered (environment + collection + dynamic) variable context
/// for [tabId] from live bloc state, rebuilding when the active environment,
/// the environment set, the collection tree, or the tab's linked node change.
/// Shared by params, headers, auth, form-data, and the body editor so every
/// field offers identical suggestions.
class TabVariableContextBuilder extends StatelessWidget {
  const TabVariableContextBuilder({
    required this.tabId,
    required this.builder,
    super.key,
  });

  final String tabId;
  final Widget Function(BuildContext, LayeredVariableContext) builder;

  @override
  Widget build(BuildContext context) {
    // Use a record so provider compares collection references by identity,
    // without a deep comparison of the tree on each emission.
    context
      ..select<SettingsBloc, String?>(
        (b) => b.state.settings.activeEnvironmentId,
      )
      ..select<EnvironmentsBloc, Record>((b) => (b.state.environments,))
      ..select<CollectionsBloc, Record>((b) => (b.state.collections,))
      ..select<TabsBloc, String?>(
        (b) => b.state.tabs.byId(tabId)?.variableNodeId,
      );
    return builder(context, readTabVariables(context, tabId));
  }
}

/// Editors with controllers can refresh highlights in the listener itself,
/// before Flutter schedules the next build.
LayeredVariableContext readTabVariables(BuildContext context, String tabId) {
  final env = ActiveEnvironmentHelper.activeEnvironment(
    context.read<EnvironmentsBloc>().state.environments,
    context.read<SettingsBloc>().state.settings.activeEnvironmentId,
  );
  final nodeId = context
      .read<TabsBloc>()
      .state
      .tabs
      .byId(tabId)
      ?.variableNodeId;
  final collected = nodeId == null
      ? (
          variables: const <String, String>{},
          secretKeys: const <String>{},
        )
      : CollectionsTreeHelper.collectVariables(
          context.read<CollectionsBloc>().state.collections,
          nodeId,
        );
  return LayeredVariableContext(
    environmentVariables: env?.variables ?? const {},
    environmentSecrets: env?.secretKeys ?? const {},
    collectionVariables: collected.variables,
    collectionSecrets: collected.secretKeys,
    environmentName: env?.name,
  );
}
