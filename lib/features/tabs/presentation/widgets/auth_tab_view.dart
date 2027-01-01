// AUTH tab of the request editor: bearer/basic/api-key/inherit form over
// AuthConfig, composed by RequestConfigSection and UnifiedRequestPanel.
// Secret fields (bearer TOKEN, basic PASSWORD, api-key VALUE) are obscured
// by default with a per-field, session-only eye reveal toggle (B3),
// mirroring the env editor's reveal affordance.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart'
    show HttpRequestConfigEntity;
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/tab_variable_context_builder.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/equality.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/repositories/oauth2_repository.dart';
import 'package:getman/features/tabs/domain/usecases/acquire_oauth2_token.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input_scroll.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/l10n/l10n.dart';

/// AUTH tab — a fixed-field form over [HttpRequestConfigEntity.auth]. Holds its
/// own controllers and ignores intermediate echoes during text input. Field
/// values may contain `{{env vars}}` and resolve at send time.
class AuthTabView extends StatefulWidget {
  const new({required this.tabId, super.key})
    : folderAuth = null,
      onFolderAuth = null;
  const new folder({
    required this.folderAuth,
    required this.onFolderAuth,
    super.key,
  }) : tabId = '';
  final AuthConfig? folderAuth;
  final ValueChanged<AuthConfig>? onFolderAuth;
  final String tabId;

  @override
  State<AuthTabView> createState() => _AuthTabViewState();
}

class _AuthTabViewState extends State<AuthTabView> {
  String _authLabel(AuthType type) => switch (type) {
    AuthType.none => context.l10n.noAuth,
    AuthType.inherit => context.l10n.inherit,
    AuthType.oauth2 => 'OAuth 2.0',
    AuthType.bearer => context.l10n.bearer,
    AuthType.basic => context.l10n.basicAuth,
    AuthType.apiKey => context.l10n.apiKey,
  };

  final _scroll = RequestInputScrollController();
  late AuthType _type;
  late bool _pkce;
  late bool _basic;
  final _fields = <String, VariableHighlightController>{};
  final _focus = <String, FocusNode>{};
  NetworkCancelHandle? _acquiring;
  void _syncOAuth(OAuth2Config config) {
    _pkce = config.pkce;
    _basic = config.basic;
    for (final e in config.copyWith(pkce: true).toMap().entries) {
      if (e.key == 'grant_type' || e.key == 'client_authentication') continue;
      _setIfChanged(
        _fields.putIfAbsent(e.key, VariableHighlightController.new),
        _focus.putIfAbsent(e.key, FocusNode.new),
        e.value,
      );
    }
  }

  late ApiKeyLocation _apiKeyLocation;
  late final VariableHighlightController _token;
  late final VariableHighlightController _username;
  late final VariableHighlightController _password;
  late final VariableHighlightController _apiKeyName;
  late final VariableHighlightController _apiKeyValue;
  late final FocusNode _tokenFocus;
  late final FocusNode _usernameFocus;
  late final FocusNode _passwordFocus;
  late final FocusNode _apiKeyNameFocus;
  late final FocusNode _apiKeyValueFocus;

  Map<String, String>? _lastEmitted;
  int? _syncFrame;

  /// Stable IDs of obscurable fields currently revealed. Per-field and
  /// session-only by design (B3) — never persisted.
  final Set<String> _revealedFields = {};

  @override
  void initState() {
    super.initState();
    final auth = widget.folderAuth ?? AuthConfig.fromMap(_currentAuth());
    _syncOAuth(auth.oauth2);
    _type = auth.type;
    _apiKeyLocation = auth.apiKeyLocation;
    _token = VariableHighlightController(text: auth.token);
    _username = VariableHighlightController(text: auth.username);
    _password = VariableHighlightController(text: auth.password);
    _apiKeyName = VariableHighlightController(text: auth.apiKeyName);
    _apiKeyValue = VariableHighlightController(text: auth.apiKeyValue);
    _tokenFocus = FocusNode();
    _usernameFocus = FocusNode();
    _passwordFocus = FocusNode();
    _apiKeyNameFocus = FocusNode();
    _apiKeyValueFocus = FocusNode();
  }

  Map<String, String> _currentAuth() =>
      context.read<TabsBloc>().state.tabs.byId(widget.tabId)?.config.auth ??
      const {};

  void _scheduleSync() {
    // Several input callbacks can be queued before one frame. Read the
    // final map before build: changing a focused controller may synchronously
    // open a variable suggestion overlay.
    _syncFrame ??= WidgetsBinding.instance.scheduleFrameCallback((_) {
      _syncFrame = null;
      if (!mounted || widget.folderAuth != null) return;
      final auth = _currentAuth();
      if (stringMapEquality.equals(auth, _lastEmitted)) return;
      setState(() {
        _syncFrom(AuthConfig.fromMap(auth));
        _lastEmitted = null;
      });
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    if (_syncFrame case final frame?) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(frame);
    }
    _acquiring?.cancel();
    for (final field in _fields.values) {
      field.dispose();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    _token.dispose();
    _username.dispose();
    _password.dispose();
    _apiKeyName.dispose();
    _apiKeyValue.dispose();
    _tokenFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _apiKeyNameFocus.dispose();
    _apiKeyValueFocus.dispose();
    super.dispose();
  }

  void _syncFrom(AuthConfig auth) {
    _syncOAuth(auth.oauth2);
    _type = auth.type;
    _apiKeyLocation = auth.apiKeyLocation;
    _setIfChanged(_token, _tokenFocus, auth.token);
    _setIfChanged(_username, _usernameFocus, auth.username);
    _setIfChanged(_password, _passwordFocus, auth.password);
    _setIfChanged(_apiKeyName, _apiKeyNameFocus, auth.apiKeyName);
    _setIfChanged(_apiKeyValue, _apiKeyValueFocus, auth.apiKeyValue);
  }

  void _setIfChanged(
    TextEditingController controller,
    FocusNode focus,
    String text,
  ) {
    if (controller.text == text) return;
    if (!focus.hasFocus) {
      controller.text = text;
      return;
    }
    // The text setter briefly invalidates the selection. Desktop and web
    // can then select the entire replacement as though focus had changed.
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  AuthConfig _build() => AuthConfig(
    type: _type,
    oauth2: OAuth2Config.fromMap({
      for (final e in _fields.entries) e.key: e.value.text,
    }).copyWith(pkce: _pkce, basic: _basic),
    token: _token.text,
    username: _username.text,
    password: _password.text,
    apiKeyName: _apiKeyName.text,
    apiKeyValue: _apiKeyValue.text,
    apiKeyLocation: _apiKeyLocation,
  );

  void _emit() {
    if (widget.onFolderAuth case final update?) {
      update(_build());
      return;
    }
    final map = _build().toMap();
    _lastEmitted = map;
    context.read<TabsBloc>().add(EditTabAuth(widget.tabId, map));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.folderAuth != null) {
      return _form(context, LayeredVariableContext.empty);
    }
    return BlocListener<TabsBloc, TabsState>(
      listenWhen: (prev, next) => !stringMapEquality.equals(
        prev.tabs.byId(widget.tabId)?.config.auth,
        next.tabs.byId(widget.tabId)?.config.auth,
      ),
      listener: (context, state) {
        final auth = state.tabs.byId(widget.tabId)?.config.auth ?? const {};
        if (!stringMapEquality.equals(auth, _lastEmitted)) _scheduleSync();
      },
      child: TabVariableContextBuilder(tabId: widget.tabId, builder: _form),
    );
  }

  Widget _form(BuildContext context, LayeredVariableContext varContext) {
    final layout = context.appLayout;
    return ListView(
      controller: widget.folderAuth == null ? _scroll : null,
      padding: EdgeInsets.all(layout.pagePadding),
      children: [
        _label(context, context.l10n.authType),
        SizedBox(height: layout.tabSpacing),
        DropdownButton<AuthType>(
          key: const ValueKey('auth_type_dropdown'),
          value: _type,
          isExpanded: true,
          items: [
            for (final t in AuthType.values)
              DropdownMenuItem(value: t, child: Text(_authLabel(t))),
          ],
          onChanged: (next) {
            if (next == null) return;
            setState(() => _type = next);
            _emit();
          },
        ),
        SizedBox(height: layout.sectionSpacing),
        ..._fieldsFor(context, varContext),
      ],
    );
  }

  List<Widget> _fieldsFor(
    BuildContext context,
    LayeredVariableContext varContext,
  ) {
    switch (_type) {
      case AuthType.none:
        return [_hint(context, context.l10n.noAuthHint)];
      case AuthType.inherit:
        if (widget.folderAuth != null) return const [];
        final tab = context.read<TabsBloc>().state.tabs.byId(widget.tabId);
        final source = tab == null
            ? null
            : currentFolders(context, tab).authSource;
        if (source == null) return [_hint(context, context.l10n.inheritHint)];
        final type = AuthConfig.fromMap(source.defaults.auth).type;
        return [_hint(context, '${source.name} · ${_authLabel(type)}')];
      case AuthType.oauth2:
        return _oauthFields(context, varContext);
      case AuthType.bearer:
        return [
          _field(
            context,
            'TOKEN',
            context.l10n.token,
            _token,
            _tokenFocus,
            varContext,
            obscurable: true,
          ),
        ];
      case AuthType.basic:
        return [
          _field(
            context,
            'USERNAME',
            context.l10n.username,
            _username,
            _usernameFocus,
            varContext,
          ),
          _field(
            context,
            'PASSWORD',
            context.l10n.password,
            _password,
            _passwordFocus,
            varContext,
            obscurable: true,
          ),
        ];
      case AuthType.apiKey:
        return [
          _field(
            context,
            'KEY',
            context.l10n.fieldKey,
            _apiKeyName,
            _apiKeyNameFocus,
            varContext,
          ),
          _field(
            context,
            'VALUE',
            context.l10n.value,
            _apiKeyValue,
            _apiKeyValueFocus,
            varContext,
            obscurable: true,
          ),
          _label(context, context.l10n.addTo),
          SizedBox(height: context.appLayout.tabSpacing),
          DropdownButton<ApiKeyLocation>(
            value: _apiKeyLocation,
            isExpanded: true,
            items: [
              DropdownMenuItem(
                value: ApiKeyLocation.header,
                child: Text(context.l10n.header),
              ),
              DropdownMenuItem(
                value: ApiKeyLocation.query,
                child: Text(context.l10n.queryParam),
              ),
            ],
            onChanged: (next) {
              if (next == null) return;
              setState(() => _apiKeyLocation = next);
              _emit();
            },
          ),
        ];
    }
  }

  Future<void> _getToken(
    OAuth2Repository repository,
    LayeredVariableContext variables,
  ) async {
    final request = context
        .read<TabsBloc>()
        .state
        .tabs
        .byId(widget.tabId)
        ?.config;
    if (request == null) return;
    final cancel = NetworkCancelHandle();
    setState(() => _acquiring = cancel);
    try {
      await AcquireOAuth2Token(repository)(
        request,
        variables.allVariables,
        cancelHandle: cancel,
      );
      if (mounted && !cancel.isCancelled) {
        showAppSnackBar(context, context.l10n.oauthDone);
      }
    } on NetworkFailure {
      if (mounted && !cancel.isCancelled) {
        showAppSnackBar(context, context.l10n.oauthFailed);
      }
    } finally {
      if (mounted) setState(() => _acquiring = null);
    }
  }

  List<Widget> _oauthFields(BuildContext context, LayeredVariableContext vars) {
    final s = context.l10n;
    final gap = SizedBox(height: context.appLayout.sectionSpacing);
    final repo = context.read<OAuth2Repository?>();
    Widget field(String key, String name) => _field(
      context,
      key,
      name,
      _fields[key]!,
      _focus[key]!,
      vars,
      obscurable: key == 'clientSecret',
    );
    Widget dropdown(
      String yes,
      String no,
      ValueChanged<bool> change, {
      required bool value,
    }) => DropdownButton<bool>(
      value: value,
      isExpanded: true,
      items: [
        DropdownMenuItem(value: true, child: Text(yes)),
        DropdownMenuItem(value: false, child: Text(no)),
      ],
      onChanged: (next) {
        if (next != null) {
          setState(() => change(next));
          _emit();
        }
      },
    );
    return [
      _label(context, s.oauthGrant),
      dropdown(
        s.oauthPkce,
        s.oauthClient,
        (value) => _pkce = value,
        value: _pkce,
      ),
      gap,
      if (_pkce) ...[
        _hint(context, s.oauthPkceHint),
        gap,
        field('authUrl', s.oauthAuthorization),
        field('redirect_uri', s.oauthCallback),
      ],
      field('accessTokenUrl', s.oauthEndpoint),
      field('clientId', s.oauthClientId),
      _hint(context, s.oauthHint),
      gap,
      field('clientSecret', s.oauthSecret),
      field('scope', s.oauthScope),
      _label(context, s.oauthMethod),
      dropdown(
        s.oauthBasic,
        s.oauthBody,
        (value) => _basic = value,
        value: _basic,
      ),
      gap,
      if (repo != null && widget.folderAuth == null)
        Wrap(
          spacing: context.appLayout.tabSpacing,
          runSpacing: context.appLayout.tabSpacing,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ElevatedButton(
              onPressed: () => _acquiring != null
                  ? _acquiring!.cancel()
                  : unawaited(_getToken(repo, vars)),
              child: Text(_acquiring == null ? s.oauthGet : s.cancel),
            ),
            TextButton(
              onPressed: _acquiring != null
                  ? null
                  : () {
                      final config = context
                          .read<TabsBloc>()
                          .state
                          .tabs
                          .byId(widget.tabId)
                          ?.config;
                      if (config == null) return;
                      repo.clear(config.id);
                      showAppSnackBar(context, s.oauthForgot);
                    },
              child: Text(s.oauthClear),
            ),
          ],
        ),
    ];
  }

  Widget _label(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      fontSize: context.appLayout.fontSizeSmall,
      fontWeight: context.appTypography.titleWeight,
      color: Theme.of(context).colorScheme.onSurface,
    ),
  );

  Widget _hint(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      fontSize: context.appLayout.fontSizeNormal,
      fontWeight: context.appTypography.bodyWeight,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
    ),
  );

  Widget _field(
    BuildContext context,
    String id,
    String label,
    VariableHighlightController controller,
    FocusNode focusNode,
    LayeredVariableContext variables, {
    bool obscurable = false,
  }) {
    final layout = context.appLayout;
    final revealed = _revealedFields.contains(id);
    return Padding(
      padding: EdgeInsets.only(bottom: layout.sectionSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(context, label),
          SizedBox(height: layout.tabSpacing),
          VariableTextField(
            fieldKey: ValueKey('auth_field_$id'),
            variables: variables,
            controller: controller,
            focusNode: focusNode,
            obscureText: obscurable && !revealed,
            onChanged: (_) => _emit(),
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.titleWeight,
            ),
            decoration: InputDecoration(
              hintText: label,
              isDense: true,
              contentPadding: EdgeInsets.all(layout.isCompact ? 8 : 12),
              // Mirrors the env editor's reveal affordance in
              // key_value_list_editor.dart — same icon, tooltip, sizing.
              suffixIcon: obscurable
                  ? IconButton(
                      key: ValueKey('auth_reveal_$id'),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        revealed ? Icons.visibility_off : Icons.visibility,
                        size: layout.isCompact ? 18 : 20,
                      ),
                      tooltip: revealed
                          ? context.l10n.hideValue
                          : context.l10n.revealValue,
                      onPressed: () => setState(() {
                        revealed
                            ? _revealedFields.remove(id)
                            : _revealedFields.add(id);
                      }),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
