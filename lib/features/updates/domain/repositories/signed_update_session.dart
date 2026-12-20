// One session owns a signed offer until it is replaced, installed or closed.
import 'package:getman/features/updates/domain/entities/release_info.dart';

abstract interface class SignedUpdateSession {
  Future<ReleaseInfo?> check({required bool manual});

  Future<void> stage(ReleaseInfo expected, void Function(double) progress);

  Future<void> install(ReleaseInfo expected);

  void cancel();

  Future<void> close();
}
