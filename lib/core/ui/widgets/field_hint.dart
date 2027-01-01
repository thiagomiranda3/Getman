// Material merges hintText into the text field's accessible name and drops
// it after the first edit. Keep a separately named field's placeholder styled
// like hintText. Only extra instructions belong in its semantic hint.

import 'package:getman/core/ui/material.dart';

Widget fieldHint(
  BuildContext context,
  String text, {
  TextStyle? inputStyle,
  bool instruction = false,
}) {
  final theme = Theme.of(context);
  final decoration = InputDecorationTheme.of(context);
  final base = theme.useMaterial3
      ? theme.textTheme.bodyLarge
      : theme.textTheme.titleMedium;
  final style = base?.merge(inputStyle).merge(decoration.hintStyle);
  return Semantics(
    excludeSemantics: true,
    hint: instruction ? text : null,
    // InputDecorator only applies hintMaxLines to its built-in Text.
    child: Text(
      text,
      style: style,
      textAlign: TextAlign.start,
      maxLines: decoration.hintMaxLines ?? 1,
      overflow: style?.overflow ?? TextOverflow.ellipsis,
    ),
  );
}
