// Universal search, saved live filters and local trash. Resolve IDs against
// the current stores again before opening, restoring or removing an item.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/debouncer.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/smart_collection_actions.dart';
import 'package:getman/features/history/presentation/bloc/history_bloc.dart';
import 'package:getman/features/history/presentation/bloc/history_state.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:uuid/uuid.dart';

enum LibraryView { search, smart, trash }

String _label(BuildContext context, TagOrigin origin) {
  final s = context.l10n;
  final visibility = origin.shared ? s.sharedTags : s.personalTags;
  return '#${origin.tag} ($visibility · ${origin.path})';
}

Future<void> editTags(BuildContext context, String id, {bool shared = false}) {
  final bloc = context.read<CollectionsBloc>();
  final s = context.l10n;
  final origin = CollectionActionOrigin.capture(context, bloc);
  return NamePromptDialog.show(
    context,
    title: shared ? s.sharedTags : s.workTags,
    hintText: shared ? s.sharedTagHint : s.workTagHint,
    initialText:
        (shared
                ? CollectionsTreeHelper.findNode(
                    bloc.state.collections,
                    id,
                  )?.sharedTags
                : bloc.state.library.tags[id])
            ?.join(', '),
    allowEmpty: true,
    confirmLabel: s.save,
    beforeConfirm: (value) =>
        origin.confirm(s.collectionDraftConflict, (current, accepted) {
          final tags = value.split(',').toSet();
          return shared
              ? SetSharedTags(id, tags, canApply: current, accepted: accepted)
              : SetNodeTags(id, tags, canApply: current, accepted: accepted);
        }),
    onConfirm: (_) {},
  );
}

Future<void> showLibrary(
  BuildContext context, [
  LibraryView view = LibraryView.search,
]) async {
  final collections = context.read<CollectionsBloc>();
  await showDialogWithFeedback(
    context,
    builder: (_) =>
        BlocProvider.value(value: collections, child: _Browser(view)),
  );
}

class _Browser extends StatefulWidget {
  const new(this.start);
  final LibraryView start;
  @override
  State<_Browser> createState() => _BrowserState();
}

class _BrowserState extends State<_Browser> {
  late LibraryView view = widget.start;
  final text = TextEditingController();
  final delay = Debouncer();
  int version = 0;
  int limit = 80;
  ({String name, String query})? smart;
  bool busy = false;
  List<SearchHit> results = [];
  late CollectionActionOrigin _resultOrigin;
  CollectionsBloc get bloc => context.read<CollectionsBloc>();
  @override
  void initState() {
    super.initState();
    text.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    delay.dispose();
    text.dispose();
    super.dispose();
  }

  void _refresh() {
    final serial = ++version;
    delay.cancel();
    final query = text.text.trim();
    setState(() {
      limit = 80;
      results = [];
      busy = query.isNotEmpty && view != LibraryView.trash;
    });
    if (!busy) return;
    delay.run(() async {
      final origin = CollectionActionOrigin.capture(context, bloc);
      final data = bloc.state;
      final saved = view == LibraryView.smart;
      final output = await compute<WorkspaceQuery, List<SearchHit>>(
        searchWorkspace,
        (
          text: query,
          savedOnly: saved,
          roots: data.collections,
          tags: data.library.tags,
          tabs: saved
              ? []
              : context
                    .read<TabsBloc>()
                    .state
                    .panels
                    .expand((p) => p.tabs)
                    .toList(),
          history: saved ? [] : context.read<HistoryBloc>().state.history,
        ),
      );
      if (!mounted || version != serial) return;
      setState(() {
        results = output;
        _resultOrigin = origin;
        busy = false;
      });
    });
  }

  void _select(LibraryView next, {String? name, String query = ''}) {
    view = next;
    smart = name == null ? null : (name: name, query: query);
    text.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _refresh();
  }

  bool _currentHit(int serial, SearchHit hit) {
    if (version != serial) return false;
    if (hit.source == SearchSource.tab || hit.source == SearchSource.history) {
      return true;
    }
    if (_resultOrigin.current()) return true;
    // The settings path can change before the tree listener refreshes us.
    _refresh();
    return false;
  }

  void _open(SearchHit hit) {
    final tabs = context.read<TabsBloc>();
    if (hit.source == SearchSource.tab) {
      tabs.add(ActivateTab(hit.id));
    } else if (hit.source == SearchSource.history) {
      final entry = context.read<HistoryBloc>().state.entryById(hit.id);
      if (entry == null) return;
      tabs.add(AddTab.fromHistory(entry));
    } else {
      final node = hit.node == null
          ? null
          : CollectionsTreeHelper.findNode(bloc.state.collections, hit.node!);
      final linked = hit.source == SearchSource.collection;
      final c = switch (hit.source) {
        SearchSource.example =>
          node?.examples.firstWhereOrNull((e) => e.id == hit.id)?.config,
        _ => node?.config,
      };
      if (c == null) return;
      tabs.add(
        AddTab(
          config: linked ? c : c.withId(const Uuid().v4()),
          collectionNodeId: linked ? node?.id : null,
          collectionName: linked ? node?.name : null,
          response: c.statusCode == null
              ? null
              : HttpResponseEntity(
                  statusCode: c.statusCode!,
                  headers: c.responseHeaders ?? const {},
                  body: c.responseBody ?? '',
                  durationMs: c.durationMs ?? 0,
                ),
        ),
      );
    }
    Navigator.pop(context);
  }

  void _save() {
    final s = context.l10n;
    final query = text.text.trim();
    if (query.isEmpty) return;
    final b = bloc;
    // The selected query can predate this prompt. Other names use the
    // immutable map from when naming started, including absent names.
    final selected = smart;
    final filters = b.state.library.smart;
    unawaited(
      NamePromptDialog.show(
        context,
        title: s.workSmartSave,
        initialText: selected?.name,
        confirmLabel: s.save,
        beforeConfirm: (value) async {
          final name = value.trim();
          final accepted = await applySmartFilter(
            b,
            name,
            expected: selected?.name == name ? selected!.query : filters[name],
            query: query,
          );
          return accepted && b.state.library.smart[name] == query
              ? null
              : s.workSmartConflict;
        },
        onConfirm: (name) {
          if (!mounted) return;
          _select(LibraryView.smart, name: name.trim(), query: query);
        },
      ),
    );
  }

  Future<void> _forget(String name, String query) async {
    final removed = await deleteSmartCollectionWithUndo(
      context,
      bloc,
      name,
      query,
    );
    if (!mounted) return;
    if (!removed) {
      showAppSnackBar(context, context.l10n.collectionDeleteChanged);
      return;
    }
    if (smart != (name: name, query: query)) return;
    if (text.text == query) {
      _select(LibraryView.smart);
    } else {
      // Keep an unsaved expression available for a new name.
      setState(() => smart = null);
    }
  }

  List<Widget> _search(CollectionLibrary library) {
    final serial = version;
    final s = context.l10n;
    return [
      if (view == LibraryView.smart) ...[
        Text(s.workSmartHint),
        for (final e in library.smart.entries)
          ListTile(
            key: ValueKey((e.key, e.value)),
            leading: const Icon(Icons.folder_special_outlined),
            selected: smart == (name: e.key, query: e.value),
            title: Text(e.key),
            subtitle: Text(e.value),
            trailing: IconButton(
              tooltip: s.delete,
              onPressed: () => unawaited(_forget(e.key, e.value)),
              icon: const Icon(Icons.delete_outline),
            ),
            onTap: () {
              if (bloc.state.library.smart[e.key] != e.value) return;
              _select(LibraryView.smart, name: e.key, query: e.value);
            },
          ),
      ],
      if (view == LibraryView.smart)
        SizedBox(height: context.appLayout.controlSpacing),
      TextField(
        key: const ValueKey('workspace_search'),
        controller: text,
        autofocus: view == LibraryView.search,
        decoration: InputDecoration(
          labelText: s.workSearchScope,
          hintText: 'tag:api method:POST favorite:true',
          suffixIcon: IconButton(
            tooltip: s.workSmartSave,
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: text.text.trim().isEmpty ? null : _save,
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.symmetric(
          vertical: context.appLayout.controlSpacing,
        ),
        child: Text(
          'tag:api  ·  method:POST  ·  favorite:true  ·  status:2xx',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (busy)
        const LinearProgressIndicator()
      else if (text.text.trim().isNotEmpty && results.isEmpty)
        Text(s.noMatches),
      for (final (index, hit) in results.take(limit).indexed)
        ListTile(
          // A new result set must not inherit an old press at this index.
          key: ValueKey((serial, index)),
          leading: Text(hit.method),
          title: Text(
            hit.title.isEmpty ? s.newRequest : hit.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              switch (hit.source) {
                SearchSource.tab => s.openTabs,
                SearchSource.collection => s.collections,
                SearchSource.history => s.history,
                SearchSource.example => s.workExampleLabel,
              },
              for (final origin in hit.origins) _label(context, origin),
            ].join(' · '),
          ),
          trailing: hit.source == SearchSource.collection
              ? IconButton(
                  icon: const Icon(Icons.label_outline),
                  tooltip: s.workTags,
                  onPressed: () {
                    if (_currentHit(serial, hit)) {
                      unawaited(editTags(context, hit.id));
                    }
                  },
                )
              : null,
          onTap: () {
            if (_currentHit(serial, hit)) _open(hit);
          },
        ),
      if (results.length > limit)
        TextButton(
          onPressed: () => setState(() => limit += 80),
          child: Text(s.workSearchMore),
        ),
    ];
  }

  Future<void> _trashAction(
    CollectionActionOrigin origin,
    CollectionDialogEdit Function(bool Function(), Completer<bool>) edit,
  ) async {
    if (!mounted) return;
    final problem = await origin.confirm(context.l10n.workTrashChanged, edit);
    if (problem != null && mounted && ModalRoute.isCurrentOf(context) == true) {
      showAppSnackBar(context, problem);
    }
  }

  void _purge(CollectionActionOrigin origin, Map<String, Object> captures) {
    final s = context.l10n;
    if (!origin.current() || !bloc.state.library.containsCaptures(captures)) {
      showAppSnackBar(context, s.workTrashChanged);
      return;
    }
    unawaited(
      ConfirmDialog.show(
        context,
        title: s.workTrashPurge,
        message: s.workTrashWarning,
        confirmLabel: s.workTrashPurge,
        onConfirm: () => unawaited(
          _trashAction(
            origin,
            (current, accepted) =>
                PurgeTrash(captures, canApply: current, accepted: accepted),
          ),
        ),
      ),
    );
  }

  List<Widget> _trash(CollectionLibrary library) {
    final s = context.l10n;
    final origin = CollectionActionOrigin.capture(context, bloc);
    final opening = bloc.state.workspaceOpening;
    final entries = library.trash.values.toList()
      ..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return [
      if (entries.isEmpty)
        Text(s.workTrashEmpty)
      else
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: ValueKey((opening, library.trash)),
            onPressed: () => _purge(origin, {
              for (final item in entries) item.node.id: item.receipt,
            }),
            child: Text(s.clearAll),
          ),
        ),
      for (final item in entries)
        ListTile(
          key: ValueKey((opening, item.receipt)),
          leading: Icon(
            item.node.isFolder
                ? Icons.folder_outlined
                : Icons.description_outlined,
          ),
          title: Text(item.node.name),
          subtitle: Text(
            MaterialLocalizations.of(context).formatMediumDate(
              DateTime.fromMillisecondsSinceEpoch(item.deletedAt),
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: s.workTrashRestore,
                icon: const Icon(Icons.restore),
                onPressed: () {
                  if (!canRestore(bloc.state.collections, item.node)) {
                    showAppSnackBar(context, s.workTrashConflict);
                    return;
                  }
                  unawaited(
                    _trashAction(
                      origin,
                      (current, accepted) => RestoreNodeSubtree.fromTrash(
                        item,
                        canApply: current,
                        accepted: accepted,
                      ),
                    ),
                  );
                },
              ),
              IconButton(
                tooltip: s.workTrashPurge,
                icon: const Icon(Icons.delete_forever_outlined),
                onPressed: () => _purge(origin, {item.node.id: item.receipt}),
              ),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final library = context.select<CollectionsBloc, CollectionLibrary>(
      (b) => b.state.library,
    );
    final labels = {
      LibraryView.search: s.workUniversal,
      LibraryView.smart: s.workSmart,
      LibraryView.trash: s.workTrash,
    };
    return MultiBlocListener(
      listeners: [
        BlocListener<CollectionsBloc, CollectionsState>(
          listenWhen: (a, b) =>
              !identical(a.workspaceOpening, b.workspaceOpening) ||
              a.collections != b.collections ||
              a.library != b.library,
          listener: (_, _) => _refresh(),
        ),
        BlocListener<TabsBloc, TabsState>(
          listenWhen: (a, b) => a.panels != b.panels,
          listener: (_, _) => _refresh(),
        ),
        BlocListener<HistoryBloc, HistoryState>(
          listenWhen: (a, b) => a.history != b.history,
          listener: (_, _) => _refresh(),
        ),
      ],
      child: ResponsiveDialogScaffold(
        title: DialogHeading(switch (view) {
          LibraryView.search => Icons.manage_search,
          LibraryView.smart => Icons.folder_special_outlined,
          LibraryView.trash => Icons.delete_outline,
        }, labels[view]!),
        content: SizedBox(
          width: context.appLayout.settingsDialogWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: context.appLayout.settingsDialogHeight,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: context.appLayout.tabSpacing,
                  runSpacing: context.appLayout.tabSpacing,
                  children: [
                    for (final e in labels.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: view == e.key,
                        onSelected: (_) => _select(e.key),
                      ),
                  ],
                ),
                Flexible(
                  child: ListView(
                    padding: EdgeInsets.symmetric(
                      vertical: context.appLayout.inputPadding,
                    ),
                    shrinkWrap: true,
                    key: ValueKey(view),
                    children: view == LibraryView.trash
                        ? _trash(library)
                        : _search(library),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.close),
          ),
        ],
      ),
    );
  }
}
