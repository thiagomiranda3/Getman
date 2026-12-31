// Keep E2E clipboard text in memory for one test. Forward unrelated platform
// messages unchanged, including native menus, haptics and window operations.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class TestClipboard {
  new install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const platform = SystemChannels.platform;
    final codec = platform.codec;
    messenger.setMockMessageHandler(platform.name, (message) async {
      if (message != null) {
        final call = codec.decodeMethodCall(message);
        final text = writes.lastOrNull;
        switch (call.method) {
          case 'Clipboard.setData':
            final data = call.arguments as Map<Object?, Object?>;
            writes.add(data['text']! as String);
            return codec.encodeSuccessEnvelope(null);
          case 'Clipboard.getData':
            return codec.encodeSuccessEnvelope(
              text != null && call.arguments == Clipboard.kTextPlain
                  ? {'text': text}
                  : null,
            );
          case 'Clipboard.hasStrings':
            return codec.encodeSuccessEnvelope({
              'value': text?.isNotEmpty ?? false,
            });
        }
      }
      return await messenger.delegate.send(platform.name, message);
    });
    addTearDown(() => messenger.setMockMessageHandler(platform.name, null));
  }

  final List<String> writes = [];
}
