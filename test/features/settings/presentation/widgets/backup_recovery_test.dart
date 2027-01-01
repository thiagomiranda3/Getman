// A backup snapshots settings and the worker's environment rows. Ask the
// editors to confirm both before handing anything to the exporter.
import 'dart:async';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/bloc/environments_state.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/backup_settings_tile.dart';
import 'package:getman/features/tabs/domain/repositories/editor_library.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../support/memory_editor_library.dart';

class _Backup extends Mock implements BackupRepository;
class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc;
class _Collections extends MockBloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc;
class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc;
class _Environments extends MockBloc<EnvironmentsEvent, EnvironmentsState>
    implements EnvironmentsBloc;

void main() {
  late _Backup backup;
  late _Tabs tabs;
  late _Collections collections;
  late _Settings settings;
  late _Environments environments;

  setUpAll(() => registerFallbackValue(const SettingsEntity()));
  setUp(() {
    backup = _Backup();
    tabs = _Tabs();
    collections = _Collections();
    settings = _Settings();
    environments = _Environments();
    addTearDown(tabs.close);
    addTearDown(collections.close);
    addTearDown(settings.close);
    addTearDown(environments.close);
    when(() => backup.restorePending).thenReturn(false);
    when(() => settings.state).thenReturn(SettingsState.initial());
    when(tabs.flushPendingSaves).thenAnswer((_) async {});
    when(collections.flushPendingSaves).thenAnswer((_) async {});
    when(settings.flushPendingSaves).thenAnswer((_) async {});
    when(environments.flushPendingSaves).thenAnswer((_) async {});
  });

  Future<void> export(
    WidgetTester tester, {
    EditorLibraryCubit? library,
  }) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<CollectionsBloc>.value(value: collections),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<EnvironmentsBloc>.value(value: environments),
          if (library != null)
            BlocProvider<EditorLibraryCubit>.value(value: library),
        ],
        child: RepositoryProvider<BackupRepository>.value(
          value: backup,
          child: MaterialApp(
            theme: brutalistTheme(Brightness.light),
            home: const Scaffold(body: BackupSettingsTile()),
          ),
        ),
      ),
    );
    await tester.tap(find.text(english.exportBackup));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (final field in [
      find.byType(TextField).first,
      find.byType(TextField).last,
    ]) {
      await tester.enterText(field, 'test-password');
    }
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, english.exportBackup));
    await tester.pump();
  }

  testWidgets('a snippet failure prevents an out-of-date export', (
    tester,
  ) async {
    final repo = MemoryEditorLibrary()
      ..beforeSave = (_) => throw StateError('/unavailable');
    final library = EditorLibraryCubit(repo, const EditorLibrary());
    addTearDown(library.close);
    library.snippet('sample', (kind: SnippetKind.body, text: 'draft'));
    await export(tester, library: library);
    await tester.pumpAndSettle();
    verifyNever(() => backup.export(any(), any()));
    expect(find.text(english.backupError).hitTestable(), findsOneWidget);
    expect(find.textContaining('/unavailable'), findsNothing);
    expect(library.state.saveFailed, isTrue);
  });

  testWidgets('export waits for a late change while settings are saving', (
    tester,
  ) async {
    final store = MemoryEditorLibrary();
    final library = EditorLibraryCubit(store, const EditorLibrary());
    addTearDown(library.close);
    final preference = Completer<void>();
    final gate = Completer<void>();
    final bytes = Completer<Uint8List>();
    when(settings.flushPendingSaves).thenAnswer((_) => preference.future);
    when(() => backup.export(any(), any())).thenAnswer((_) => bytes.future);
    await export(tester, library: library);
    store.beforeSave = (_) => gate.future;
    library.group('id', 'G', 1);
    preference.complete();
    await tester.pump();
    verifyNever(() => backup.export(any(), any()));
    gate.complete();
    await tester.pump();
    expect(store.stored.groups, {'id': 'G'});
    verify(() => backup.export(any(), any())).called(1);
    await tester.pumpWidget(const SizedBox.shrink());
    bytes.complete(Uint8List(0));
    await tester.pump();
  });

  testWidgets('a failed environment save prevents a stale backup', (
    tester,
  ) async {
    when(environments.flushPendingSaves)
        .thenThrow(const PersistenceFailure('/private/settings.db'));
    await export(tester);
    await tester.pumpAndSettle();
    verifyNever(() => backup.export(any(), any()));
    verify(settings.flushPendingSaves).called(1);
    verify(environments.flushPendingSaves).called(1);
    expect(find.text(english.backupError).hitTestable(), findsOneWidget);
    expect(find.textContaining('/private/settings.db'), findsNothing);
  });

  testWidgets('export waits and takes settings after the confirmations', (
    tester,
  ) async {
    final saved = Completer<void>();
    final bytes = Completer<Uint8List>();
    when(settings.flushPendingSaves).thenAnswer((_) => saved.future);
    when(() => backup.export(any(), any())).thenAnswer((_) => bytes.future);
    await export(tester);
    verifyNever(() => backup.export(any(), any()));
    const latest = SettingsEntity(languageCode: 'pt');
    when(() => settings.state)
        .thenReturn(const SettingsState(settings: latest));
    saved.complete();
    await tester.pump();
    verify(() => backup.export(latest, 'test-password')).called(1);
    await tester.pumpWidget(const SizedBox.shrink());
    bytes.complete(Uint8List(0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
