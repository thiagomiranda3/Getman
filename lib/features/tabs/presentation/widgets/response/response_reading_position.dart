// One reading position per open tab. Neither this value nor the weak result
// token owns a response, document, controller or tab. A new opening starts
// fresh, even if Reopen restores the exact same response object.
import 'package:flutter/widgets.dart';
import 'package:getman/features/tabs/presentation/widgets/indexed_code_find_controller.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_action_target.dart';
import 'package:re_editor/re_editor.dart';

typedef ResponseTextPosition = ({
  bool raw,
  bool? wrap,
  CodeLineSelection selection,
  double top,
  double left,
});

// Only small independent paths and offsets survive releasing a TREE view.
// A null expansion set means the tree should seed its normal defaults.
class ResponseTreePosition {
  TextEditingValue? filter;
  Set<String>? expanded;
  Set<String> collapsed = const {};
  double top = 0;
  double unfilteredTop = 0;
}

class ResponseTablePosition {
  TextEditingValue? filter;
  double top = 0;
}

class ResponseReadingPosition {
  new _(this._result, this._entry);

  static final _positions = Expando<ResponseReadingPosition>();
  static final _results = Expando<Object>();

  static ResponseReadingPosition? of(ResponseActionTarget target) {
    final opening = target.opening;
    if (opening == null) return null;
    final response = target.value;
    if (response == null) {
      _positions[opening] = null;
      return null;
    }
    final result = _results[response] ??= Object();
    final current = _positions[opening];
    if (current != null &&
        current._result == result &&
        current._entry == target.entry) {
      return current;
    }
    return _positions[opening] = ResponseReadingPosition._(
      result,
      target.entry,
    );
  }

  final Object _result;
  final String? _entry;
  int page = 0;
  ResponseTextPosition? body;
  CodeFindPosition? find;
  ResponseTreePosition? tree;
  final headers = ResponseTablePosition();
  final cookies = ResponseTablePosition();
}
