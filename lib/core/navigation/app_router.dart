// go_router setup: a single '/' route rendering MainScreen. Room to grow as
// more routes are added.

import 'package:flutter/foundation.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/home/presentation/screens/main_screen.dart';
import 'package:go_router/go_router.dart';

class AppRouter {
  static const String home = '/';

  final router = GoRouter(
    initialLocation: home,
    routes: [
      GoRoute(
        path: home,
        builder: (context, state) {
          final url = state.uri.queryParameters['openapi'];
          if (!kIsWeb || url == null) return const MainScreen();
          return _LinkedSpec(url: url, key: ValueKey(url));
        },
      ),
    ],
  );
}

class _LinkedSpec extends StatefulWidget {
  const new({required this.url, super.key});
  final String url;
  @override
  State<_LinkedSpec> createState() => _LinkedSpecState();
}

class _LinkedSpecState extends State<_LinkedSpec> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        SpecImportDialog.openImporter(context, initialUrl: widget.url);
      }
    });
  }

  @override
  Widget build(BuildContext context) => const MainScreen();
}
