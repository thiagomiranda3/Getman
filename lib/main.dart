// App entry point: loads only saved settings before the themed StartupGate.
// During the first frame, boots feature DI and re-acquires macOS workspace
// access before the first git-mirror write, then runs MyApp with repository
// and bloc providers wiring every
// feature bloc (settings/history/collections/tabs/environments/scripting/
// realtime/MCP/git review+sync+PRs+conflicts), the root MaterialApp.router
// with theme resolution, and the global keyboard Shortcuts map.
//
// Gotchas: appShortcuts is a computed, @visibleForTesting,
// platform-exclusive map — buildAppShortcuts(useMeta:) picks Meta on macOS,
// Ctrl elsewhere (only the Ctrl+Tab pair stays cross-platform). ONLY the
// Shortcuts map lives at this root — every Action lives in MainScreen or
// deeper, because a root Actions above MaterialApp is reachable from
// focused widgets inside every modal dialog (dialogs push onto the same
// root Navigator) — that's how Cmd/Ctrl+N used to stack invisible tabs
// behind an open dialog.
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/navigation/app_messenger.dart';
import 'package:getman/core/navigation/app_router.dart';
import 'package:getman/core/navigation/intents.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/navigation/url_focus_registry.dart';
import 'package:getman/core/network/cookie_store.dart';
import 'package:getman/core/network/mcp_service.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/realtime_service.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/motion/theme_switch_transition.dart';
import 'package:getman/core/theme/motion/workspace_pulse_controller.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/perf_trace.dart';
import 'package:getman/core/utils/workspace/workspace_bookmark.dart';
import 'package:getman/features/collections/data/services/workspace_sync_service.dart';
import 'package:getman/features/collections/domain/branch_service.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/conflict_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/git_sync_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/review_bloc.dart';
import 'package:getman/features/collections/presentation/widgets/branch_sync_listener.dart';
import 'package:getman/features/collections/presentation/widgets/workspace_sync_listener.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/home/domain/usecases/tab_dirty_checker.dart';
import 'package:getman/features/home/presentation/widgets/exit_flush_guard.dart';
import 'package:getman/features/home/presentation/widgets/startup_gate.dart';
import 'package:getman/features/home/presentation/widgets/tab_close_teardown_listener.dart';
import 'package:getman/features/mcp/presentation/bloc/agent_server_cubit.dart';
import 'package:getman/features/mcp/presentation/bloc/mcp_bloc.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_cursor.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:getman/features/realtime/presentation/bloc/realtime_bloc.dart';
import 'package:getman/features/scripting/domain/repositories/script_trust_repository.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/backup_repository.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/features/settings/domain/usecases/settings_usecases.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_state.dart';
import 'package:getman/features/settings/presentation/widgets/network_settings_listener.dart';
import 'package:getman/features/tabs/domain/repositories/oauth2_repository.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/graph_editor_cubit.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/updates/data/datasources/portable_profile_stub.dart'
    if (dart.library.io) 'package:getman/features/updates/data/datasources/portable_profile_io.dart';
import 'package:getman/features/updates/presentation/update_controller.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // All Google Fonts variants the app uses are bundled in assets/google_fonts/.
  // Disallow runtime fetching so a missing variant fails loudly in debug
  // instead of silently downloading over HTTP (jank + offline breakage).
  GoogleFonts.config.allowRuntimeFetching = false;
  const portable = bool.fromEnvironment('GETMAN_PORTABLE');
  runApp(
    await prepareStartup(
      storageDirectoryOverride: portable ? portableProfile() : null,
    ),
  );
}

/// Even if the vault metadata or saved settings cannot be opened, the
/// startup gate must paint a failure instead of leaving a blank window.
/// Never initialize storage or create a fresh key after a read failure.
Future<StartupGate> prepareStartup({String? storageDirectoryOverride}) async {
  late SettingsEntity initialSettings;
  try {
    initialSettings = await traceAsync(
      'startup.settings',
      () => di.initSettings(storageDirectoryOverride: storageDirectoryOverride),
    );
  } on Object catch (error, stack) {
    return StartupGate(
      settings: const SettingsEntity(),
      initialize: () => Future<Widget>.error(error, stack),
    );
  }
  final vault = di.sl<VaultRepository>();
  return StartupGate(
    settings: initialSettings,
    vault: vault,
    initialize: () => traceAsync('startup.services', () async {
      if (vault.enabled) initialSettings = await di.unlockedSettings();
      final bookmark = initialSettings.workspaceBookmark;
      final (_, access) = await (
        di.initServices(initialSettings),
        bookmark != null && WorkspaceBookmarks.supported
            ? WorkspaceBookmarks.resolveAndAccess(bookmark)
            : Future<WorkspaceAccessResult?>.value(),
      ).wait;
      final settings = await _resumeWorkspaceAccess(initialSettings, access);
      return MyApp.forStartup(initialSettings: settings);
    }),
  );
}

/// Re-acquires macOS security-scoped access to the workspace folder from the
/// persisted bookmark before the first mirror write — the open-panel grant does
/// not survive relaunch under the App Sandbox. If macOS reports the bookmark as
/// stale, the refreshed bookmark is persisted so it keeps resolving. No-op on
/// other platforms / when no bookmark is stored; returns the settings to boot
/// with (refreshed when the bookmark changed, otherwise unchanged).
Future<SettingsEntity> _resumeWorkspaceAccess(
  SettingsEntity settings,
  WorkspaceAccessResult? access,
) async {
  final bookmark = settings.workspaceBookmark;
  // Null → access could not be re-acquired; the mirror quietly fails until the
  // user reconnects the folder (the settings tile surfaces a reconnect hint).
  if (access == null) return settings;
  // Reconcile to the path/bookmark the OS actually authorized. A security-scoped
  // bookmark tracks the folder, not the path string, so the resolved path can
  // differ from the stored one if the folder was moved/renamed between launches.
  // Mirror writes target settings.workspacePath, so it must follow the resolved
  // path or writes hit a location we no longer have a grant for. Compare on the
  // path, not the `stale` flag — a move often resolves with stale=false, and
  // stale can be set with the path unchanged (app re-sign / OS upgrade).
  if (access.path != settings.workspacePath || access.bookmark != bookmark) {
    final refreshed = settings.copyWith(
      workspacePath: access.path,
      workspaceBookmark: access.bookmark,
    );
    await di.sl<SaveSettingsUseCase>()(refreshed);
    return refreshed;
  }
  return settings;
}

/// Digit keys for Cmd/Ctrl+1..9 → jump-to-tab (index 0..8).
const List<LogicalKeyboardKey> _tabDigitKeys = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

/// Builds the global keyboard-shortcut map for one platform convention.
///
/// [useMeta] picks the *primary* modifier: ⌘ on macOS, Ctrl on Windows/Linux.
/// Each shortcut is bound to that single modifier only — so on macOS Ctrl+S no
/// longer saves, and on Windows the ⌘/Windows key no longer triggers app
/// actions. The lone exception is the tab-switch pair (`Ctrl+Tab` /
/// `Ctrl+Shift+Tab`), which is Ctrl on every platform: ⌘+Tab is the macOS app
/// switcher, and Ctrl+Tab is the universal in-app tab-cycle convention.
///
/// Exposed for tests so both platform variants can be asserted without an
/// `debugDefaultTargetPlatformOverride` dance.
@visibleForTesting
Map<ShortcutActivator, Intent> buildAppShortcuts({required bool useMeta}) {
  SingleActivator primary(
    LogicalKeyboardKey key, {
    bool shift = false,
    bool alt = false,
    bool repeat = false,
  }) => SingleActivator(
    key,
    control: !useMeta,
    meta: useMeta,
    shift: shift,
    alt: alt,
    // A fast POST can finish before the next OS repeat. Require a new
    // physical press for commands, even when their action has completed.
    includeRepeats: repeat,
  );

  return {
    primary(LogicalKeyboardKey.keyN): const NewTabIntent(),
    primary(LogicalKeyboardKey.keyW): const CloseTabIntent(),
    primary(LogicalKeyboardKey.keyS): const SaveRequestIntent(),
    primary(LogicalKeyboardKey.enter): const SendRequestIntent(),
    // Numpad Enter is a distinct LogicalKeyboardKey — without this row
    // Cmd/Ctrl+numpad-Enter is dead outside the code editors (K5; the
    // editor-side strip lives in AppCodeShortcutsActivatorsBuilder).
    primary(LogicalKeyboardKey.numpadEnter): const SendRequestIntent(),
    primary(LogicalKeyboardKey.keyB): const BeautifyJsonIntent(),
    primary(LogicalKeyboardKey.keyK): const CommandPaletteIntent(),
    primary(LogicalKeyboardKey.keyE): const SwitchEnvironmentIntent(),
    primary(LogicalKeyboardKey.keyL): const FocusUrlIntent(),
    primary(LogicalKeyboardKey.slash): const ShowShortcutsIntent(),
    primary(LogicalKeyboardKey.keyT, shift: true):
        const ReopenClosedTabIntent(),
    primary(LogicalKeyboardKey.keyS, alt: true): const SaveAllTabsIntent(),
    // Tab-switch stays Ctrl on every platform (⌘+Tab is the OS app switcher).
    const SingleActivator(LogicalKeyboardKey.tab, control: true):
        const NextTabIntent(),
    const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true):
        const PrevTabIntent(),
    for (var i = 0; i < _tabDigitKeys.length; i++)
      primary(_tabDigitKeys[i]): JumpToTabIntent(i),
    primary(LogicalKeyboardKey.keyN, shift: true): const NewPanelIntent(),
    primary(LogicalKeyboardKey.bracketRight, shift: true, repeat: true):
        const NextPanelIntent(),
    primary(LogicalKeyboardKey.bracketLeft, shift: true, repeat: true):
        const PrevPanelIntent(),
    for (var i = 0; i < _tabDigitKeys.length; i++)
      primary(_tabDigitKeys[i], shift: true): JumpToPanelIntent(i),
  };
}

/// Global keyboard shortcuts for the running platform (⌘ on macOS, Ctrl
/// elsewhere). Built once at load from [buildAppShortcuts]. Actions are
/// resolved at the root (new tab / command palette) and in `MainScreen`
/// (tab/send/save/focus).
@visibleForTesting
final Map<ShortcutActivator, Intent> appShortcuts = buildAppShortcuts(
  useMeta: useMetaShortcuts,
);

class MyApp extends StatelessWidget {
  const new({required this.initialSettings, super.key})
    : _initialCollections = null,
      _initialTabs = null;

  // Start local reads between service readiness and the first shell frame.
  // Keep the regular constructor free of side effects on widget rebuilds.
  factory forStartup({required SettingsEntity initialSettings}) {
    // A connected workspace must first mount WorkspaceSyncListener so it
    // observes the load and imports disk changes before any mirror.
    final path = initialSettings.workspacePath;
    if (path != null && path.isNotEmpty) {
      return MyApp(initialSettings: initialSettings);
    }
    return MyApp._restoring(
      initialSettings,
      di.sl<CollectionsBloc>()..add(const LoadCollections()),
      di.sl<TabsBloc>()..add(const LoadTabs()),
    );
  }

  const new _restoring(
    this.initialSettings,
    this._initialCollections,
    this._initialTabs,
  );

  final CollectionsBloc? _initialCollections;
  final TabsBloc? _initialTabs;
  final SettingsEntity initialSettings;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        if (di.sl.isRegistered<VaultRepository>())
          RepositoryProvider<VaultRepository>.value(
            value: di.sl<VaultRepository>(),
          ),
        if (di.sl.isRegistered<StorageInspector>())
          RepositoryProvider<StorageInspector>.value(
            value: di.sl<StorageInspector>(),
          ),
        RepositoryProvider<BackupRepository>.value(
          value: di.sl<BackupRepository>(),
        ),
        RepositoryProvider<ScriptTrustRepository>.value(
          value: di.sl<ScriptTrustRepository>(),
        ),
        RepositoryProvider<TabDirtyChecker>.value(
          value: di.sl<TabDirtyChecker>(),
        ),
        RepositoryProvider<UrlFocusRegistry>.value(
          value: di.sl<UrlFocusRegistry>(),
        ),
        ChangeNotifierProvider<RequestSectionIndex>.value(
          value: di.sl<RequestSectionIndex>(),
        ),
        RepositoryProvider<TabsRepository>.value(
          value: di.sl<TabsRepository>(),
        ),
        RepositoryProvider<RequestJournal>.value(
          value: di.sl<RequestJournal>(),
        ),
        RepositoryProvider<RunDeveloperTool>.value(
          value: di.sl<RunDeveloperTool>(),
        ),
        RepositoryProvider<OAuth2Repository>.value(
          value: di.sl<OAuth2Repository>(),
        ),
        RepositoryProvider<NetworkService>.value(
          value: di.sl<NetworkService>(),
        ),
        RepositoryProvider<RealtimeService>.value(
          value: di.sl<RealtimeService>(),
        ),
        RepositoryProvider<McpService>.value(value: di.sl<McpService>()),
        RepositoryProvider<CookieStore>.value(value: di.sl<CookieStore>()),
        RepositoryProvider<BranchService>.value(value: di.sl<BranchService>()),
        RepositoryProvider<WorkspaceSyncService>.value(
          value: di.sl<WorkspaceSyncService>(),
        ),
        ChangeNotifierProvider<WorkspacePulseController>.value(
          value: di.sl<WorkspacePulseController>(),
        ),
        ChangeNotifierProvider<UpdateController>.value(
          value: di.sl<UpdateController>(),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => di.sl<EditorLibraryCubit>()),
          BlocProvider(create: (_) => di.sl<SettingsBloc>()),
          // HistoryBloc loads itself by subscribing to watchHistory().
          BlocProvider(create: (_) => di.sl<HistoryBloc>()),
          BlocProvider(
            create: (_) =>
                _initialCollections ??
                (di.sl<CollectionsBloc>()..add(const LoadCollections())),
          ),
          BlocProvider(
            create: (_) =>
                _initialTabs ?? (di.sl<TabsBloc>()..add(const LoadTabs())),
          ),
          BlocProvider(create: (_) => GraphEditorCubit()),
          BlocProvider(create: (_) => di.sl<BodyFieldDictionaryCubit>()),
          BlocProvider(
            create: (_) =>
                di.sl<EnvironmentsBloc>()..add(const LoadEnvironments()),
          ),
          BlocProvider(create: (_) => di.sl<RealtimeBloc>()),
          BlocProvider(create: (_) => di.sl<McpBloc>()),
          BlocProvider(create: (_) => di.sl<AgentServerCubit>()),
          BlocProvider(create: (_) => di.sl<ReviewBloc>()),
          BlocProvider(create: (_) => di.sl<GitSyncBloc>()),
          BlocProvider(create: (_) => di.sl<PullRequestsBloc>()),
          BlocProvider(create: (_) => di.sl<ConflictBloc>()),
        ],
        child: ExitFlushGuard(
          flushStorage: di.sl<StorageConnection>().flush,
          child: TabCloseTeardownListener(
            child: NetworkSettingsListener(
              child: WorkspaceSyncListener(
                child: BranchSyncListener(
                  child: BlocBuilder<SettingsBloc, SettingsState>(
                    // Rebuilding here re-runs the theme builder and rebuilds
                    // the entire MaterialApp — gate it to the settings
                    // that actually feed it.
                    buildWhen: (prev, next) =>
                        prev.settings.languageCode !=
                            next.settings.languageCode ||
                        prev.settings.themeId != next.settings.themeId ||
                        prev.settings.isDarkMode != next.settings.isDarkMode ||
                        prev.settings.isCompactMode !=
                            next.settings.isCompactMode,
                    builder: (context, state) {
                      final settings = state.settings;
                      // NewTabIntent (and every other tab-strip shortcut) is
                      // wired in MainScreen, not here — see the D8 note
                      // there. A root Actions above MaterialApp/the Navigator
                      // is reachable from focused widgets INSIDE every modal
                      // dialog (showDialog pushes onto the same root
                      // Navigator this Shortcuts wraps), so Cmd/Ctrl+N used
                      // to fire from inside e.g. the settings dialog or the
                      // command palette's search field, silently stacking new
                      // tabs behind the modal barrier. MainScreen's Actions
                      // sits BELOW the router (a sibling of the dialog's
                      // overlay route, not an ancestor of it), so shortcuts
                      // wired there are correctly unreachable from a dialog —
                      // exactly like CloseTabIntent etc. already were.
                      return Shortcuts(
                        shortcuts: appShortcuts,
                        child: MaterialApp.router(
                          title: 'GETMAN',
                          locale: languageOverride(settings.languageCode),
                          supportedLocales: AppLocalizations.supportedLocales,
                          localizationsDelegates:
                              AppLocalizations.localizationsDelegates,
                          localeListResolutionCallback: resolveLanguage,
                          debugShowCheckedModeBanner: false,
                          // Lets coordinators mounted ABOVE this MaterialApp
                          // (BranchSyncListener, WorkspaceSyncListener) reach
                          // a real ScaffoldMessenger for failure snackbars —
                          // maybeOf(context) is null up there.
                          scaffoldMessengerKey: appMessengerKey,
                          // Lerping ThemeData triggers ~12 full-tree rebuilds
                          // per theme change. The app's widget tree is too
                          // heavy for that; a single instant rebuild is both
                          // faster and visually cleaner.
                          themeAnimationDuration: Duration.zero,
                          theme: resolveThemeData(
                            settings.themeId,
                            settings.isDarkMode
                                ? Brightness.dark
                                : Brightness.light,
                            isCompact: settings.isCompactMode,
                          ),
                          routerConfig: di.sl<AppRouter>().router,
                          builder: (context, child) {
                            return Focus(
                              autofocus: true,
                              child: ThemeSwitchTransition(
                                themeId: settings.themeId,
                                reduceEffects: false,
                                child: context.appDecoration.scaffoldBackground(
                                  context,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      RepaintBoundary(
                                        key: agentSurfaceKey,
                                        child: child ?? const SizedBox.shrink(),
                                      ),
                                      AgentCursor(key: agentCursorKey),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
