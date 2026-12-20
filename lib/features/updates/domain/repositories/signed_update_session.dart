// One session owns a signed offer until it is replaced, installed or closed.
import 'package:getman/features/updates/domain/entities/release_info.dart';

/// Logical installer bytes and actual network body bytes can differ.
typedef UpdateTransfer = ({
  int assembled,
  int total,
  int transferred,
  int bytesPerSecond,
  bool verified,
});

extension TransferSummary on UpdateTransfer {
  double get fraction => total == 0 ? 0 : (assembled / total).clamp(0.0, 1.0);

  int get saved => verified && total > transferred ? total - transferred : 0;

  // Conservative estimate. More of the remaining blocks may be local.
  int? get secondsLeft => !verified && bytesPerSecond > 0 && assembled < total
      ? ((total - assembled) / bytesPerSecond).ceil()
      : null;
}

abstract interface class SignedUpdateSession {
  Future<ReleaseInfo?> check({required bool manual});

  Future<void> stage(
    ReleaseInfo expected,
    void Function(UpdateTransfer) progress,
  );

  Future<void> install(ReleaseInfo expected);

  void cancel();

  Future<void> close();
}
