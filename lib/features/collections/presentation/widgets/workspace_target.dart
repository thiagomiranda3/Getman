// Local target shown before connecting a folder and in the branch tooltip.
// Never ask for or render remote URLs, which may contain credentials.
import 'package:getman/features/collections/domain/entities/branch_status.dart';
import 'package:getman/l10n/l10n.dart';

/// Keep names on a single logical line. A filename may include newlines or
/// directional controls that would otherwise look like part of the prompt.
String _name(String text) => text.replaceAllMapped(
  RegExp(r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]'),
  (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
);

String workspaceTarget(
  AppLocalizations strings,
  String path,
  BranchStatus status, {
  bool includeRebase = true,
}) {
  final current = status.current;
  return [
    _name(path),
    if (!status.isRepo)
      strings.workspaceLocal
    else ...[
      if (current == null)
        strings.workspaceDetached
      else
        strings.workspaceBranch(_name(current)),
      if (includeRebase && status.rebaseInProgress) strings.workspaceRebase,
      if (status.remoteNames.isNotEmpty)
        strings.workspaceRemotes(status.remoteNames.map(_name).join(', '))
      else if (!status.hasRemote)
        strings.workspaceNoRemotes,
    ],
  ].join('\n');
}
