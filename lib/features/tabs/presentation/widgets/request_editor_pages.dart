// The five request pages shared by the split and compact tab strips.
// Move the live page with its field state when a resize changes the strip.
// The owner is one mounted RequestView. Never share keys between tabs,
// split sides or two simultaneous instances of the same request.
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/auth_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/body_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/headers_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/params_tab_view.dart';
import 'package:re_editor/re_editor.dart';

List<Widget> requestEditorPages({
  required String tabId,
  required CodeLineEditingController bodyController,
  required CodeLineEditingController variablesController,
}) => [
  ParamsTabView(tabId: tabId),
  AuthTabView(tabId: tabId),
  HeadersTabView(tabId: tabId),
  BodyTabView(
    tabId: tabId,
    controller: bodyController,
    variablesController: variablesController,
  ),
  ScriptsTabView(key: ValueKey('scripts_$tabId'), tabId: tabId),
];
