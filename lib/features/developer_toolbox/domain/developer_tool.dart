// Session-only tools. The first operation is the default for each tool.
enum DeveloperTool {
  jwt,
  base64,
  base64Url,
  url,
  json,
  jsonString,
  timestamp,
  uuid,
  hash,
  hmac;

  List<ToolOperation> get operations => switch (this) {
    DeveloperTool.base64 ||
    DeveloperTool.base64Url ||
    DeveloperTool.url => const [ToolOperation.encode, ToolOperation.decode],
    DeveloperTool.json => const [ToolOperation.format, ToolOperation.minify],
    DeveloperTool.jsonString => const [
      ToolOperation.escape,
      ToolOperation.unescape,
    ],
    _ => const [ToolOperation.convert],
  };
}

enum ToolOperation { convert, encode, decode, format, minify, escape, unescape }

enum ToolOutput {
  result,
  header,
  payload,
  expires,
  expired,
  seconds,
  milliseconds,
  utc,
  local,
  md5,
  sha1,
  sha256,
  sha512,
}

typedef ToolInput = ({
  DeveloperTool tool,
  ToolOperation operation,
  String text,
  String key,
});
typedef ToolResults = Map<ToolOutput, String>;

// The domain exposes a single operation across the isolate boundary.
// ignore: one_member_abstracts
abstract interface class ToolboxRepository {
  Future<ToolResults> convert(ToolInput input);
}

class RunDeveloperTool {
  const RunDeveloperTool(this._repository);
  final ToolboxRepository _repository;
  Future<ToolResults> call(
    DeveloperTool tool, {
    String text = '',
    String key = '',
    ToolOperation? operation,
  }) async {
    final mode = operation ?? tool.operations.first;
    if (!tool.operations.contains(mode)) throw const FormatException();
    if (tool == DeveloperTool.hmac && key.isEmpty) return const {};
    if (text.isEmpty &&
        tool != DeveloperTool.uuid &&
        tool != DeveloperTool.hash) {
      return const {};
    }
    return _repository.convert((
      tool: tool,
      text: text,
      key: key,
      operation: mode,
    ));
  }
}
