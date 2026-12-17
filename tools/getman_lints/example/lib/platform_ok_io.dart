// Fixture: *_io.dart files MAY import dart:io (platform_io_outside_io_files).
// ignore_for_file: uri_does_not_exist, unused_import
import 'dart:io';

import 'package:path_provider/path_provider.dart';
// _io.dart suffix: all four platform-gated imports are permitted here — must NOT be flagged.
import 'package:updat/updat.dart';
import 'package:package_info_plus/package_info_plus.dart';
