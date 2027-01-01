# Getman's local Re-Editor dependency

The application uses the source from [re_editor 0.10.0](https://pub.dev/packages/re_editor/versions/0.10.0)
under the [MIT license](LICENSE). The [source repository](https://github.com/reqable/re-editor)
belongs to Reqable. The original [pub archive](https://pub.dev/api/archives/re_editor-0.10.0.tar.gz)
has this SHA-256 digest.

```
66671c4774a6b4c5254c9a53ab35a083e7e7da9ae371c519bcf491c70a2a4e56
```

The checkout contains the runtime library, license and package metadata.
It has no external patch step. Run `fvm flutter pub get` in the app root as
usual. This path dependency is private and stays out of the shared pub cache.
It uses the same runtime dependencies as 0.10.0.

## Changes to review on an upgrade

- `_code_editable.dart` keeps one cancellable timer for the first mobile
  cursor flash. Stop it on blur and disposal. Fast typing must still show
  the cursor.
- `_code_input.dart` and `_code_floating_cursor.dart` give one gesture
  ownership of the scroll timer and return animation. Keep a valid position
  even without an update event. Refresh the selection during edge scroll
  and retire drag state on blur, connection closure and disposal. Ignore an
  obsolete platform echo without swallowing the next valid composition.
- `code_editor.dart` checks the actual hardware key event on Android and
  iOS. A parent Focus handles editing keys only if the app's focus node
  declines them. This lets Enter accept a completion. Leave read-only
  documents, composition and app shortcuts alone.
  `_consts.dart` reads the current mobile platform for each test variant.
- The package uses URI part directives, `flutter_lints` 6.x, super parameters
  in the scrollbar, current Flutter color APIs and the SDK Material and
  Cupertino types used by the rest of the app. The unused debug trace
  and example application are omitted. License headers and whitespace
  are normalized. The original editing, search and storage APIs are intact.

These callbacks are private inside the package. Hiding a painted cursor in
the app still leaves a scheduled callback, or an active scroll timer, and
cannot recover a discarded keyboard edit.

## Removing the local copy

Once a hosted version handles these cases, switch the root `pubspec.yaml`
back to a hosted version and run `fvm flutter pub get`. Check the lockfile,
run the normal application checks and repeat the focused tests on the VM
and in Chrome. On iOS check a short drag, edge scroll, switching to Find
and the next composed character with a software keyboard. Verify a physical
keyboard with a read-only response. Remove this folder once those checks pass.

```sh
fvm flutter test test/features/tabs/presentation/widgets/{mobile_editor_caret,mobile_editor_input,code_delete_gesture,read_only_focus}_test.dart
fvm flutter test --platform chrome test/features/tabs/presentation/widgets/{mobile_editor_caret,mobile_editor_input,code_delete_gesture,read_only_focus}_test.dart
```

The Dart tests use simulated mobile platforms. For comparison, 139 of the
140 tests in the original package archive passed against both libraries.
The same `deleteForward()` assertion at line 2451 of
`test/code_line_editing_controller_test.dart` expects the pair of braces
around a caret to disappear. Both implementations delete just the following
brace. Keep forward Delete confined to the character after the caret.
Getman's `code_delete_gesture_test.dart` checks the real keyboard action,
the restored text and the caret after Undo.
