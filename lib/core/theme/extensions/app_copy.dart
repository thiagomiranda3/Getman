// The AppCopy theme extension: per-theme user-facing strings so copy such as
// empty-state text can vary by theme's voice without hardcoding it in
// widgets.
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

/// Per-theme user-facing copy (strings), so empty states read in each theme's
/// voice without hardcoding text in widgets.
class AppCopy extends ThemeExtension<AppCopy> {
  const new({required this.emptyResponse});
  final String Function(AppLocalizations) emptyResponse;

  @override
  AppCopy copyWith({String Function(AppLocalizations)? emptyResponse}) =>
      AppCopy(emptyResponse: emptyResponse ?? this.emptyResponse);

  // Strings don't interpolate — snap to the target.
  @override
  AppCopy lerp(ThemeExtension<AppCopy>? other, double t) =>
      other is AppCopy ? other : this;
}
