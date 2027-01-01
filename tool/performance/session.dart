// Native release session probe for tool/performance/app.dart only. Drive the
// mounted editors and the real request path in a fresh disposable workspace.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:getman/core/di/injection_container.dart' as di;
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/theme/theme_registry.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/response/response_body_view.dart';
import 'package:getman/features/tabs/presentation/widgets/url_field.dart';
import 'package:re_editor/re_editor.dart' show CodeLineSelection;

typedef SessionReport = Future<void> Function(Map<String, Object?>);

const _channel = MethodChannel('getman/test_window');
const _timeout = Duration(seconds: 15);

Future<void> runSession({
  required WidgetsBinding binding,
  required TabsBloc tabs,
  required SessionReport report,
  required Map<String, String> env,
}) async {
  final url = Uri.parse(env['GETMAN_PERF_URL']!);
  if (url.host != '127.0.0.1' || url.scheme != 'http') {
    throw StateError('Requires a local test fixture');
  }
  final theme = env['GETMAN_PERF_THEME']!;
  if (!appThemes.containsKey(theme)) throw ArgumentError.value(theme);
  final background = env['GETMAN_PERF_MODE'] == 'background_soak';
  final session = _Session(
    binding,
    tabs,
    report,
    url.toString(),
    background: background,
  );
  await session.start(theme);
  await session.exercise();
  final soak = Duration(seconds: int.parse(env['GETMAN_PERF_SOAK']!));
  if (soak > Duration.zero) await session.soak(soak);
  if (background) return;
  final idle = Duration(seconds: int.parse(env['GETMAN_PERF_IDLE']!));
  await session.idle(idle, hidden: false);
  await session.idle(idle, hidden: true);
}

class _Session {
  new(
    this.binding,
    this.tabs,
    this.report,
    this.url, {
    required this.background,
  });

  final bool background;

  final WidgetsBinding binding;
  final TabsBloc tabs;
  final SessionReport report;
  final String url;
  final _ids = <String>[];
  final _samples = <String, List<int>>{};
  String? _lastMarker;
  int _sends = 0;
  int _rotations = 0;

  void _record(String key, int micros) =>
      (_samples[key] ??= <int>[]).add(micros);

  Future<void> _frame() {
    // Background exercise validates the resulting widget tree on real
    // requests, with explicit Flutter frames. No latency data is comparable
    // with a session driven by the display.
    if (background) binding.scheduleWarmUpFrame();
    return binding.endOfFrame.timeout(_timeout);
  }

  // Prune inactive subtrees. Match by tab ID as several tab controllers
  // can stay mounted. Avoid charging the element walk to frame latency.
  Element? _element(bool Function(Widget) matches, {Element? below}) {
    Element? match;
    void visit(Element element) {
      if (match != null) return;
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) return;
      if (matches(widget)) {
        match = element;
      } else {
        element.visitChildElements(visit);
      }
    }

    (below ?? binding.rootElement!).visitChildElements(visit);
    return match;
  }

  EditableTextState? _input() {
    final id = tabs.state.activeTab!.tabId;
    final root = _element((w) => w is UrlField && w.tabId == id);
    if (root == null) return null;
    final field = _element(
      (w) => w is TextField && w.key == const ValueKey('url_field'),
      below: root,
    );
    if (field == null) return null;
    final editable = _element((w) => w is EditableText, below: field);
    return (editable as StatefulElement?)?.state as EditableTextState?;
  }

  Future<int> _visible(Stopwatch watch, bool Function() ready) async {
    while (watch.elapsed < _timeout) {
      await _frame();
      final us = watch.elapsedMicroseconds;
      if (ready()) return us;
    }
    throw TimeoutException('View not ready after $_timeout');
  }

  Future<void> _resize(double width) async {
    final watch = Stopwatch()..start();
    await _channel.invokeMethod<void>('setContentSize', {
      'width': width,
      'height': 780.0,
    });
    final view = binding.platformDispatcher.views.single;
    final us = await _visible(
      watch,
      () =>
          (view.physicalSize.width / view.devicePixelRatio - width).abs() < 1 &&
          _input() != null,
    );
    _record('resize_frame', us);
  }

  Future<void> start(String theme) async {
    final settings = di.sl<SettingsBloc>();
    if (settings.state.settings.themeId != theme) {
      settings.add(UpdateThemeId(theme));
      await settings.stream
          .firstWhere((state) => state.settings.themeId == theme)
          .timeout(_timeout);
    }
    await _resize(1260);
    await Future<void>.delayed(const Duration(seconds: 1));
    _samples.clear();
    if (tabs.state.tabs.length != 1) {
      throw StateError('Expected a fresh profile');
    }
    _ids.add(tabs.state.activeTab!.tabId);
    await _edit('$url/fixture/0', sample: false);
    await report({
      'event': 'session_start',
      'theme': theme,
      'lifecycle': binding.lifecycleState?.name,
      'scale': binding.platformDispatcher.views.single.devicePixelRatio,
      'rss': ProcessInfo.currentRss,
    });
  }

  Future<void> _edit(String value, {bool sample = true}) async {
    final input = _input()!;
    final next = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    final clock = Stopwatch()..start();
    input.userUpdateTextEditingValue(next, SelectionChangedCause.keyboard);
    final us = await _visible(
      clock,
      () =>
          tabs.state.activeTab!.config.url == value &&
          input.mounted &&
          input.widget.controller.text == value,
    );
    if (sample) _record('url_frame', us);
  }

  Future<void> _activate(int index) async {
    final id = _ids[index];
    if (tabs.state.activeTab!.tabId == id) throw StateError('Already active');
    final watch = Stopwatch()..start();
    tabs.add(ActivateTab(id));
    final us = await _visible(
      watch,
      () =>
          tabs.state.activeTab!.tabId == id &&
          _input()?.widget.controller.text == tabs.state.activeTab!.config.url,
    );
    _record('tab_ready', us);
    _rotations++;
  }

  Future<void> _send({String prefix = ''}) async {
    final target = tabs.state.activeTab!;
    final input = _input()!;
    final field = input.context.findAncestorWidgetOfExactType<TextField>()!;
    final start = Stopwatch()..start();
    final result = tabs.stream
        .firstWhere((state) {
          final tab = state.activeTab!;
          return tab.tabId == target.tabId &&
              !tab.isSending &&
              !identical(tab.response, target.response);
        })
        .timeout(_timeout);
    field.onSubmitted!(target.config.url);
    final tab = (await result).activeTab!;
    final received = start.elapsedMicroseconds;
    if (tab.response?.statusCode != 200) {
      throw StateError('No fixture response');
    }
    final body = jsonDecode(tab.response!.body) as Map<String, dynamic>;
    final marker = body['marker'] as String;
    if (_lastMarker == marker) throw StateError('Repeated fixture response');
    _lastMarker = marker;
    final us = await _visible(start, () {
      final view = _element(
        (w) => w is ResponseBodyView && w.tabId == tab.tabId,
      );
      if (view == null) return false;
      final controller = (view.widget as ResponseBodyView).responseController;
      return controller.text.contains(marker) &&
          _element(
                (w) =>
                    w is JsonCodeEditor &&
                    w.readOnly &&
                    w.controller == controller,
                below: view,
              ) !=
              null;
    });
    _record('${prefix}send_frame', us);
    _record('${prefix}result_frame', us - received);
    _sends++;
  }

  Future<void> _cancel() async {
    final previous = tabs.state.activeTab!;
    await _edit('$url/slow/request', sample: false);
    tabs.add(SendRequest(tabId: previous.tabId));
    await tabs.stream
        .firstWhere((s) => s.activeTab!.isSending)
        .timeout(_timeout);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!tabs.state.activeTab!.isSending) {
      throw StateError('Fixture not pending');
    }
    final clock = Stopwatch()..start();
    tabs.add(CancelRequest(previous.tabId));
    final us = await _visible(clock, () => !tabs.state.activeTab!.isSending);
    if (previous.response == null ||
        tabs.state.activeTab!.response != previous.response) {
      throw StateError('Cancel lost the displayed result');
    }
    _record('cancel_frame', us);
    await _edit(previous.config.url, sample: false);
  }

  Future<void> _denseResponse() async {
    final previous = tabs.state.activeTab!.config.url;
    await _edit('$url/fixture/dense', sample: false);
    await _send(prefix: 'dense_');
    final id = tabs.state.activeTab!.tabId;
    final view = _element((w) => w is ResponseBodyView && w.tabId == id)!;
    final editor =
        _element((w) => w is JsonCodeEditor && w.readOnly, below: view)!.widget
            as JsonCodeEditor;
    final finder = editor.findController!;
    final clock = Stopwatch()..start();
    finder.findMode();
    finder.findInputController.text = 'needle';
    bool matches() =>
        finder.value?.searching == false &&
        finder.value?.result?.matches.length == 8192;
    _record('response_search_frame', await _visible(clock, matches));
    final previousResult = finder.value!.result;
    final refresh = Stopwatch()..start();
    await _send(prefix: 'dense_');
    final us = await _visible(
      refresh,
      () => matches() && !identical(finder.value!.result, previousResult),
    );
    if (finder.findInputController.text != 'needle') {
      throw StateError('Response search lost the query');
    }
    _record('response_refresh_frame', us);
    finder.close();
    await _edit(previous, sample: false);
  }

  Future<void> _largeDocument() async {
    const rows = 32768;
    final body = '[\n${List.filled(rows, '{"token":1}').join(',\n')}\n]';
    final tab = tabs.state.activeTab!;
    tabs.add(UpdateTab(tab.copyWith(config: tab.config.copyWith(body: body))));
    di.sl<RequestSectionIndex>().value = 3;
    final open = Stopwatch()..start();
    JsonCodeEditor? editor;
    final opened = await _visible(open, () {
      final e = _element(
        (w) =>
            w is JsonCodeEditor &&
            !w.readOnly &&
            w.controller.codeLines.length == rows + 2,
      );
      editor = e?.widget as JsonCodeEditor?;
      return editor != null;
    });
    _record('document_frame', opened);
    final controller = editor!.controller;
    if (controller.text != body) throw StateError('Document truncated');
    final finder = editor!.findController!;
    final search = Stopwatch()..start();
    finder.findMode();
    finder.findInputController.text = 'token';
    final found = await _visible(
      search,
      () =>
          finder.value?.searching == false &&
          finder.value?.result?.matches.length == rows,
    );
    _record('search_frame', found);
    // Opening Find can select the first match. Exercise ten *insertions*
    // before the JSON array, independent of the finder selection policy.
    for (var i = 0; i < 10; i++) {
      controller.selection = CodeLineSelection.collapsed(index: 0, offset: i);
      final clock = Stopwatch()..start();
      controller.replaceSelection(' ');
      await _frame();
      _record('document_edit_frame', clock.elapsedMicroseconds);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final expected = '${' ' * 10}$body';
    final edited = controller.text;
    final live = tabs.state.activeTab!.config.body;
    if (edited != expected || live != expected) {
      throw StateError(
        'Edit mismatch (editor ${edited.length}, tab ${live.length}, '
        'expected ${expected.length}, equal ${edited == live})',
      );
    }
    if (finder.value?.result?.matches.length != rows) {
      throw StateError('Search lost matches after editing');
    }
    finder.close();
    di.sl<RequestSectionIndex>().value = 0;
    await _frame();
    final current = tabs.state.activeTab!;
    tabs.add(
      UpdateTab(current.copyWith(config: current.config.copyWith(body: ''))),
    );
    await _visible(
      Stopwatch()..start(),
      () => tabs.state.activeTab!.config.body.isEmpty,
    );
  }

  Future<void> exercise() async {
    final timings = <FrameTiming>[];
    void record(List<FrameTiming> values) => timings.addAll(values);
    binding.addTimingsCallback(record);
    try {
      for (var i = 1; i < 20; i++) {
        final id = 'session-$i';
        final clock = Stopwatch()..start();
        tabs.add(
          AddTab(
            config: HttpRequestConfigEntity(id: id, url: '$url/fixture/$i'),
          ),
        );
        final us = await _visible(
          clock,
          () =>
              tabs.state.activeTab!.config.id == id &&
              _input()?.widget.controller.text == '$url/fixture/$i',
        );
        _record('new_tab_frame', us);
        _ids.add(tabs.state.activeTab!.tabId);
      }
      if (_ids.toSet().length != 20 || tabs.state.tabs.length != 20) {
        throw StateError('Tab count mismatch');
      }
      for (var i = 0; i < 20; i++) {
        await _activate(i);
      }
      _input()!.widget.focusNode.requestFocus();
      await _frame();
      for (var i = 0; i < 30; i++) {
        await _edit('${tabs.state.activeTab!.config.url}a');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      for (var i = 0; i < 30; i++) {
        await _send();
      }
      for (var i = 0; i < 3; i++) {
        await _cancel();
      }
      for (var i = 0; i < 4; i++) {
        for (final width in [970.0, 710.0, 1050.0, 1260.0]) {
          await _resize(width);
        }
      }
      await report({
        'event': 'requests_checked',
        'sends': _sends,
        'switches': _rotations,
        'lifecycle': binding.lifecycleState?.name,
      });
      await _largeDocument();
      await _denseResponse();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    } finally {
      binding.removeTimingsCallback(record);
    }
    await report({
      'event': 'session',
      'samples_us': _samples,
      'rss': ProcessInfo.currentRss,
      'peak_rss': ProcessInfo.maxRss,
      'tabs': tabs.state.tabs.length,
      'lifecycle': binding.lifecycleState?.name,
      'frames': [
        for (final t in timings)
          {
            'build_us': t.buildDuration.inMicroseconds,
            'raster_us': t.rasterDuration.inMicroseconds,
            'total_us': t.totalSpan.inMicroseconds,
          },
      ],
    });
    _samples.clear();
  }

  Future<void> soak(Duration duration) async {
    final clock = Stopwatch()..start();
    var next = Duration.zero;
    var iteration = 0;
    while (true) {
      if (clock.elapsed >= next || clock.elapsed >= duration) {
        await report({
          'event': 'soak',
          'elapsed_ms': clock.elapsedMilliseconds,
          'iteration': iteration,
          'sends': _sends,
          'switches': _rotations,
          'tabs': tabs.state.tabs.length,
          'samples_us': _samples,
          'rss': ProcessInfo.currentRss,
          'peak_rss': ProcessInfo.maxRss,
          'lifecycle': binding.lifecycleState?.name,
        });
        _samples.clear();
        next = clock.elapsed + const Duration(seconds: 30);
      }
      if (clock.elapsed >= duration) break;
      await _activate(iteration % _ids.length);
      await _edit('$url/fixture/round-$iteration');
      await _send();
      iteration++;
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }

  Future<void> idle(Duration duration, {required bool hidden}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tabs.flushPendingSaves();
    await _frame();
    if (hidden) await _channel.invokeMethod<void>('hide');
    await Future<void>.delayed(const Duration(seconds: 3));
    var frames = 0;
    void count(List<FrameTiming> values) => frames += values.length;
    binding.addTimingsCallback(count);
    try {
      await report({
        'event': 'idle_begin',
        'hidden': hidden,
        'lifecycle': binding.lifecycleState?.name,
      });
      await Future<void>.delayed(duration);
      await report({
        'event': 'idle_end',
        'hidden': hidden,
        'lifecycle': binding.lifecycleState?.name,
        'frames': frames,
      });
    } finally {
      binding.removeTimingsCallback(count);
    }
  }
}
