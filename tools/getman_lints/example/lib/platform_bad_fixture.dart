// Fixture: platform_io_outside_io_files — platform-gated imports outside a
// *_io.dart file must be flagged.
// ignore_for_file: uri_does_not_exist, unused_import

// expect_lint: platform_io_outside_io_files
import 'dart:io';

// expect_lint: platform_io_outside_io_files
import 'package:updat/updat.dart';
// expect_lint: platform_io_outside_io_files
import 'package:path_provider/path_provider.dart';
// expect_lint: platform_io_outside_io_files
import 'package:package_info_plus/package_info_plus.dart';
