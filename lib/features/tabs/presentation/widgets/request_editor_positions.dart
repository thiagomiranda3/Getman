// Numeric positions for an evicted editor. The immutable tab is a weak key:
// a replaced or closed tab cannot leave a controller or its text in this cache.
import 'package:flutter/widgets.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:re_editor/re_editor.dart';

typedef BodyPosition = ({CodeLineSelection selection, double top});

class RequestEditorPositions {
  new _();

  factory of(HttpRequestTabEntity tab) =>
      _locations[tab] ??= RequestEditorPositions._();

  static final _locations = Expando<RequestEditorPositions>();

  TextSelection? url;
  BodyPosition? body;
  BodyPosition? variables;
}
