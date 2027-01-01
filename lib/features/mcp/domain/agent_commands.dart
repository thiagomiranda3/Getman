// Typed, opt-in command catalog. The same descriptors validate input and
// produce MCP schemas. Commands operate on live IDs from the workspace.
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/mcp/domain/agent_server.dart';

typedef AgentDesktop = Future<AgentJson> Function(
  AgentCommand command,
  AgentJson args,
  bool Function() active,
);

enum AgentCommand {
  workspace(
    'workspace',
    'List all panels, tabs, groups, split and active IDs.',
    read: true,
  ),
  newTab(
    'new_tab',
    'Create and activate a tab in the active panel. '
        'Put query parameters in url.',
    fields: _request,
  ),
  edit(
    'edit_request',
    'Change specified fields only. Maps replace '
        'entire maps. Use the URL for query params. Auth '
        'uses type and token or username/password.',
    requiredKeys: ['tab'],
    fields: ['tab', ..._request],
  ),
  request(
    'get_request',
    'Read editable request, auth, scripts and response history IDs.',
    fields: ['tab'],
    requiredKeys: ['tab'],
    read: true,
  ),
  response(
    'get_response',
    'Read displayed response in chunks. Poll sending '
        'before using it. Binary bodies are base64. If bodyUnavailable is '
        'present, only response metadata was available.',
    fields: ['tab', 'offset', 'limit'],
    requiredKeys: ['tab'],
    read: true,
  ),
  tab(
    'tab',
    'Operate on a tab. Move needs panel, reorder '
        'needs index, group needs name (empty clears), '
        'history needs entry, checkpoint accepts name, '
        'restore needs index. Close may open a save '
        'dialog.',
    actions: [
      'close',
      'duplicate',
      'pin',
      'unpin',
      'move',
      'reorder',
      'split',
      'group',
      'cancel',
      'history',
      'baseline',
      'checkpoint',
      'revisions',
      'restore',
      'apply_playground',
      'revert',
    ],
    fields: ['tab', 'panel', 'index', 'name', 'entry'],
    requiredKeys: ['tab'],
  ),
  reopen('reopen_tab', 'Reopen the last closed editor.'),
  unsplit('exit_split', 'Return to one editor.'),
  panel(
    'panel',
    'Create and activate a panel or change an '
        'existing panel by ID. Reorder uses a zero-based '
        'index. Closing shows the usual prompts.',
    actions: ['create', 'activate', 'rename', 'reorder', 'close'],
    fields: ['panel', 'name', 'index'],
  ),
  collections(
    'list_collections',
    'Search folders and saved requests by name, or '
        'list immediate children of parent. Omit parent '
        'for the whole tree.',
    fields: ['parent', 'query', 'offset', 'limit'],
    read: true,
  ),
  node(
    'collection',
    'Create a folder or inspect, open, rename, move, '
        'delete, favorite or annotate a node. Omit parent '
        'to use root. Folder variables merge. Open '
        'accepts a saved example ID.',
    actions: [
      'create_folder',
      'inspect',
      'open',
      'rename',
      'move',
      'delete',
      'favorite',
      'unfavorite',
      'describe',
      'variables',
      'save_example',
      'rename_example',
      'delete_example',
    ],
    fields: [
      'node',
      'parent',
      'name',
      'text',
      'variables',
      'remove',
      'secretKeys',
      'example',
      'tab',
    ],
  ),
  save(
    'save_request',
    'Save a tab to its linked request or supply name '
        'to create a new request under parent (root by '
        'default). New tabs become linked.',
    fields: ['tab', 'name', 'parent'],
    requiredKeys: ['tab'],
  ),
  environments(
    'environments',
    'List, inspect, create, edit, select or remove an '
        'environment. Omit environment on activate to '
        'clear. Variables merge, remove names keys to '
        'delete. secretKeys replaces secret flags.',
    actions: ['list', 'inspect', 'create', 'edit', 'activate', 'delete'],
    fields: ['environment', 'name', 'variables', 'remove', 'secretKeys'],
  ),
  history(
    'request_history',
    'List recent requests or open an entry by ID.',
    actions: ['list', 'open'],
    fields: ['entry', 'query', 'offset', 'limit'],
  ),
  library(
    'snippets',
    'List, save, delete or apply a snippet. Use body, '
        'headers, graphql, pre or post as kind.',
    actions: ['list', 'save', 'apply', 'delete'],
    fields: ['kind', 'name', 'text', 'tab'],
  ),
  settings(
    'settings',
    'Read preferences, optionally set language, '
        'theme, dark mode, compact mode and zen.',
    fields: ['language', 'theme', 'dark', 'compact', 'zen'],
  ),
  stream(
    'connection',
    'Connect, inspect or disconnect a WebSocket, SSE '
        'or MCP tab. Send WebSocket text or call a named '
        'MCP tool with arguments.',
    fields: ['tab', 'name', 'arguments', 'text'],
    requiredKeys: ['tab'],
    actions: ['connect', 'disconnect', 'inspect', 'send', 'call'],
  ),
  importRequest(
    'import_request',
    'Open a request from curl, .http or HAR text without sending. '
        'Select one by zero-based index (default 0). '
        'HAR credentials are stripped. No external files.',
    actions: ['curl', 'http', 'har'],
    fields: ['text', 'index'],
    requiredKeys: ['text'],
  ),
  export(
    'export',
    'Export a collection node to Postman v2.1 or a tab to HTTP '
        'or code. Set resolve to substitute variables in generated code.',
    actions: [
      'postman',
      'http',
      'curl',
      'jsFetch',
      'nodeAxios',
      'pythonRequests',
      'goNetHttp',
      'javaOkHttp',
    ],
    fields: ['node', 'tab', 'resolve'],
    read: true,
  ),
  wait(
    'wait_for_event',
    'Wait for a tab event. Pass after from the workspace cursor or a '
        'previous event to avoid missing a fast response. Omit after for '
        'future events. timeoutMs defaults to 15000, maximum 25000.',
    fields: ['event', 'after', 'timeoutMs', 'tab'],
    read: true,
  ),
  ui(
    'ui',
    'List Flutter controls by query and role. For actions provide '
        'control (numeric ID from list) or an exact unique name. '
        'Refresh the list after each interaction.',
    actions: [
      'list',
      'tap',
      'longPress',
      'setText',
      'focus',
      'showOnScreen',
      'scrollUp',
      'scrollDown',
      'scrollLeft',
      'scrollRight',
      'increase',
      'decrease',
    ],
    fields: ['control', 'name', 'query', 'role', 'text', 'limit', 'offset'],
  ),
  search(
    'search',
    'Search all requests or apply a named smart collection. Filters '
        'include method:GET, tag:billing, favorite:true and status:4xx.',
    fields: ['query', 'name', 'offset', 'limit'],
    read: true,
  ),
  organize(
    'organize',
    'Manage tags and smart collections or restore from trash. '
        'Use node for tags and restore. Save filters with name and query.',
    actions: [
      'tags',
      'smart',
      'save_smart',
      'remove_smart',
      'trash',
      'restore',
    ],
    fields: ['node', 'tags', 'name', 'query'],
  ),
  screen(
    'screenshot',
    'View the Flutter window for any remaining UI '
        'tasks. Coordinates are logical pixels from top '
        'left. Close the MCP server dialog first.',
    read: true,
  ),
  pointer(
    'pointer',
    'Interact inside the Getman screenshot. Drag to '
        'endX/endY. Scroll by deltaY logical pixels. Use '
        'right for context menus.',
    actions: ['click', 'right', 'hover', 'drag', 'scroll'],
    fields: ['x', 'y', 'endX', 'endY', 'deltaY'],
    requiredKeys: ['x', 'y'],
  ),
  type(
    'type_text',
    'Insert into the focused text or code editor. Set replace to replace all.',
    fields: ['text', 'replace'],
    requiredKeys: ['text'],
  ),
  key(
    'key',
    'Press a navigation key inside Getman.',
    actions: [
      'enter',
      'escape',
      'tab',
      'up',
      'down',
      'left',
      'right',
      'backspace',
      'space',
    ],
  );

  new(
    this.suffix,
    this.description, {
    this.fields = const [],
    this.requiredKeys = const [],
    this.actions = const [],
    this.read = false,
  });
  final String suffix;
  final String description;
  final List<String> fields;
  final List<String> requiredKeys;
  final List<String> actions;
  final bool read;
  String get wire => 'getman_$suffix';
  static const _request = [
    'method',
    'url',
    'headers',
    'body',
    'bodyType',
    'auth',
    'form',
    'graphqlVariables',
    'protocol',
    'preRequest',
    'postResponse',
    'preRequestEnabled',
    'postResponseEnabled',
  ];

  List<String> get _required => [
    ...requiredKeys,
    if (actions.isNotEmpty) 'action',
  ];
  AgentJson _field(String key) {
    final choices = switch (key) {
      'action' => actions,
      'event' => [
        'response',
        'frame',
        'connected',
        'disconnected',
        'tool',
        'opened',
        'closed',
        'changed',
        'collections',
        'environment',
        'panel',
      ],
      'method' => HttpMethods.all,
      'protocol' => RequestKind.values.map((k) => k.name).toList(),
      'bodyType' => BodyType.values.map((k) => k.name).toList(),
      'language' => ['en', 'pt', 'es', 'system'],
      'kind' => ['body', 'headers', 'graphql', 'pre', 'post'],
      _ => null,
    };
    if (choices != null) return {'type': 'string', 'enum': choices};
    return switch (key) {
      'variables' || 'auth' || 'headers' || 'form' => {
        'type': 'object',
        'additionalProperties': {'type': 'string'},
      },
      'arguments' => {'type': 'object'},
      'tags' || 'secretKeys' || 'remove' => {
        'type': 'array',
        'items': {'type': 'string'},
      },
      'control' ||
      'after' ||
      'timeoutMs' ||
      'index' ||
      'limit' ||
      'offset' => {'type': 'integer', 'minimum': key == 'limit' ? 1 : 0},
      'x' || 'y' || 'endX' || 'endY' || 'deltaY' => {'type': 'number'},
      'compact' ||
      'dark' ||
      'zen' ||
      'resolve' ||
      'replace' ||
      'preRequestEnabled' ||
      'postResponseEnabled' => {'type': 'boolean'},
      _ => {'type': 'string'},
    };
  }

  AgentJson get schema => {
    'name': wire,
    'description': description,
    'inputSchema': {
      'type': 'object',
      'properties': {
        for (final key in fields) key: _field(key),
        if (actions.isNotEmpty) 'action': _field('action'),
      },
      'required': _required,
      'additionalProperties': false,
    },
    'annotations': {'readOnlyHint': read},
  };
  bool accepts(AgentJson args) {
    if (!_required.every(args.containsKey)) return false;
    for (final e in args.entries) {
      if (!fields.contains(e.key) &&
          !(e.key == 'action' && actions.isNotEmpty)) {
        return false;
      }
      final rule = _field(e.key);
      final value = e.value;
      if (rule['enum'] case final List<String> choices) {
        if (!choices.contains(value)) return false;
      }
      final ok = switch (rule['type']) {
        'integer' => value is int && value >= (rule['minimum']! as int),
        'number' => value is num && value.isFinite,
        'boolean' => value is bool,
        'array' => value is List<Object?> && value.every((v) => v is String),
        'object' =>
          value is AgentJson &&
              (e.key == 'arguments' || value.values.every((v) => v is String)),
        _ => value is String,
      };
      if (!ok) return false;
    }
    return true;
  }
}
