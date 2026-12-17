// Verify the palette check on a resolved Material identifier.
import 'package:getman_lints_example/material_fixture.dart';

// expect_lint: avoid_hardcoded_brand_colors
int brandColorIsFlagged() => Colors.red;
