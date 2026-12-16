// Names, roles and actions from Flutter's live accessibility tree. No OS
// automation. Resolve every target again and reject ambiguous matches.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:getman/features/mcp/domain/agent_edits.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_cursor.dart';

const Map<String, ui.SemanticsAction> _actions = {
  'tap': ui.SemanticsAction.tap,
  'longPress': ui.SemanticsAction.longPress,
  'setText': ui.SemanticsAction.setText,
  'focus': ui.SemanticsAction.focus,
  'showOnScreen': ui.SemanticsAction.showOnScreen,
  'scrollUp': ui.SemanticsAction.scrollUp,
  'scrollDown': ui.SemanticsAction.scrollDown,
  'scrollLeft': ui.SemanticsAction.scrollLeft,
  'scrollRight': ui.SemanticsAction.scrollRight,
  'increase': ui.SemanticsAction.increase,
  'decrease': ui.SemanticsAction.decrease,
};

AgentJson useSemantics(
  RenderRepaintBoundary surface,
  AgentJson args,
  double pixelRatio,
) {
  final owner = surface.owner?.semanticsOwner;
  final root = owner?.rootSemanticsNode;
  if (root == null || owner == null) return {'error': 'No accessibility tree'};
  final action = args.require('action');
  final query = args.string('query')?.toLowerCase() ?? '';
  final name = args.string('name')?.trim().toLowerCase();
  final role = args.string('role');
  final matches = <({SemanticsNode node, AgentJson item})>[];
  void walk(SemanticsNode node) {
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    if (flags.isHidden || node.isInvisible && node != root) return;
    final actions = [
      for (final entry in _actions.entries)
        if (data.hasAction(entry.value)) entry.key,
    ];
    final labels = [
      data.label,
      node.tooltip,
      data.hint,
      data.identifier,
    ].where((s) => s.trim().isNotEmpty).toSet();
    final kind = flags.isTextField
        ? 'textField'
        : flags.isButton
        ? 'button'
        : flags.isLink
        ? 'link'
        : flags.isToggled.toBoolOrNull() != null
        ? 'switch'
        : flags.isChecked != ui.CheckedState.none
        ? 'checkbox'
        : actions.contains('tap')
        ? 'button'
        : actions.any((s) => s.startsWith('scroll'))
        ? 'scroll'
        : 'text';
    if (!node.isMergedIntoParent &&
        (labels.isNotEmpty || actions.isNotEmpty) &&
        (args['control'] == null || args['control'] == node.id) &&
        (role == null || role == kind) &&
        (query.isEmpty || labels.any((s) => s.toLowerCase().contains(query))) &&
        (name == null || labels.any((s) => s.trim().toLowerCase() == name)) &&
        (action == 'list' || actions.contains(action))) {
      matches.add((
        node: node,
        item: {
          'control': node.id,
          'role': kind,
          'name': labels.firstOrNull ?? '',
          'labels': labels.toList(),
          'actions': actions,
          'enabled': flags.isEnabled.toBoolOrNull() ?? true,
          if (flags.isTextField && !flags.isObscured) 'value': data.value,
        },
      ));
    }
    node.visitChildren((child) {
      walk(child);
      return true;
    });
  }

  walk(root);
  if (action == 'list') {
    return args.page('controls', matches.map((m) => m.item));
  }
  if (args['control'] == null && (name == null || name.isEmpty)) {
    return {'error': 'Specify a control ID or exact name'};
  }
  if (matches.length != 1) {
    return {
      'error': matches.isEmpty
          ? 'Control or action unavailable'
          : 'Ambiguous name. Choose a control ID.',
    };
  }
  final match = matches.single;
  if (match.item['enabled'] == false) return {'error': 'Disabled control'};
  final value = args.string('text');
  if (action == 'setText' && value == null) return {'error': 'Missing text'};
  var p = match.node.rect.center;
  for (SemanticsNode? n = match.node; n != null; n = n.parent) {
    final matrix = n.transform;
    if (matrix != null) p = MatrixUtils.transformPoint(matrix, p);
  }
  p = p / pixelRatio;
  if (p.isFinite) agentCursorKey.currentState?.mark(p);
  owner.performAction(
    match.node.id,
    _actions[action]!,
    action == 'setText' ? value : null,
  );
  return {'dispatched': true, 'control': match.node.id};
}
