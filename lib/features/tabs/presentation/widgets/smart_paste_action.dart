// Clipboard routing shared by the URL field and command palette. Only an
// explicit paste reads clipboard text; structured data never enters the URL.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> smartPaste(
  BuildContext context,
  String tabId, {
  ValueChanged<String>? insertText,
}) async {
  final strings = context.l10n;
  final tabs = context.read<TabsBloc>();
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  if (!context.mounted) return;
  final paste = text.length > 64 * 1024
      ? await compute(SmartPaste.parse, text)
      : SmartPaste.parse(text);
  if (!context.mounted) return;
  final tab = tabs.state.tabs.byId(tabId);
  if (tab == null) return;
  if (insertText != null &&
      (tab.config.kind != RequestKind.http ||
          paste == null ||
          paste.kind == PasteKind.url)) {
    if (text.isNotEmpty) insertText(text);
    return;
  }
  if (paste == null) {
    showAppSnackBar(context, strings.pasteUnknown);
    return;
  }
  if (paste.kind == PasteKind.spec) {
    SpecImportDialog.openImporter(context, initialText: paste.text);
    return;
  }
  if (paste.kind == PasteKind.environment) {
    final environments = context.read<EnvironmentsBloc>();
    await NamePromptDialog.show(
      context,
      title: strings.pasteEnv,
      onConfirm: (name) {
        environments.add(
          AddEnvironment(
            EnvironmentEntity(
              name: name,
              variables: paste.values,
              secretKeys: paste.values.keys
                  .where(
                    (key) => RegExp(
                      'secret|token|password|passwd|key|credential',
                      caseSensitive: false,
                    ).hasMatch(key),
                  )
                  .toSet(),
            ),
          ),
        );
      },
    );
    return;
  }
  final (message, index) = switch (paste.kind) {
    PasteKind.headers => (strings.pasteHeaders, 2),
    PasteKind.json => (strings.pasteJson, 3),
    PasteKind.query => (strings.pasteQuery, 0),
    PasteKind.bearer => (strings.pasteAuth, 1),
    PasteKind.curl => (strings.pasteRequest, 0),
    PasteKind.url => (strings.pasteUrl, 0),
    _ => throw StateError('Not a request edit'),
  };
  final section = context.read<RequestSectionIndex?>();
  Future<void> apply() async {
    final current = tabs.state.tabs.byId(tabId);
    if (current == null) return;
    final updated = paste.apply(current.config);
    if (updated == null) {
      if (context.mounted) showAppSnackBar(context, strings.invalidCurl);
      return;
    }
    tabs.add(UpdateTab(current.copyWith(config: updated)));
    if (context.mounted) section?.value = index;
    if (paste.kind == PasteKind.json || paste.kind == PasteKind.curl) {
      final body = await JsonUtils.prettify(updated.body);
      if (tabs.isClosed || body == updated.body) return;
      final latest = tabs.state.tabs.byId(tabId);
      if (latest != null && latest.config.body == updated.body) {
        tabs.add(
          UpdateTab(
            latest.copyWith(config: latest.config.copyWith(body: body)),
          ),
        );
      }
    }
  }

  if (insertText != null && paste.kind == PasteKind.curl) {
    await apply();
    return;
  }
  await ConfirmDialog.show(
    context,
    title: strings.smartPaste,
    message: message,
    confirmLabel: strings.pasteApply,
    destructive: false,
    onConfirm: () => unawaited(apply()),
  );
}
