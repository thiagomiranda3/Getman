// Fixture: a non-bloc widget file is exempt from bloc_depends_on_abstractions.
// ignore_for_file: uri_does_not_exist, unused_import
import 'package:getman/features/x/data/x_repository_impl.dart';
import 'package:dio/dio.dart';
// Non-bloc file: hive import must NOT be flagged by bloc_depends_on_abstractions.
import 'package:hive_ce/hive.dart';
import 'package:getman_lints_example/core/di/injection_container.dart';

// expect_lint: avoid_get_it_in_widgets
Object invalidLookup() => sl();
