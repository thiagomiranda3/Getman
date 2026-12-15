// Browser handoff is native only. Web cannot bind a local callback socket.
export 'package:getman/core/network/oauth_callback_stub.dart'
    if (dart.library.io) 'package:getman/core/network/oauth_callback_io.dart';
