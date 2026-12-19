// NetworkCancelHandle: a pure-Dart cancellation token carried through the
// domain layer, bound to a real Dio CancelToken by NetworkService at
// request time (bindCancel) so domain code never imports dio directly.

import 'package:getman/core/network/network_service.dart' show NetworkService;
import 'package:getman/core/network/request_inspection.dart';

/// Pure-Dart cancellation handle carried across the send pipeline.
///
/// Holds **no** networking dependency: [NetworkService] binds it to a Dio
/// `CancelToken` at request time via [bindCancel], so the domain layer can pass
/// a cancel handle around without importing dio/flutter. Cancelling before the
/// request dispatches is safe — a late [bindCancel] fires immediately so the
/// in-flight request is still torn down.
class NetworkCancelHandle {
  /// Set by the HTTP repository only after the OAuth exchange completes.
  RequestInspection? inspection;

  /// Prompted sends must never populate persistent cookie or token caches.
  bool transientInput = false;

  /// Intersection of all required secret origins for this HTTP send.
  Set<String>? secretDestinations;
  bool _cancelled = false;
  String _reason = 'Cancelled';
  void Function(String reason)? _onCancel;

  bool get isCancelled => _cancelled;

  void cancel([String reason = 'Cancelled']) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    _onCancel?.call(reason);
  }

  /// Bridges this handle to a concrete canceller (e.g. Dio's
  /// `CancelToken.cancel`). If the handle was already cancelled, [onCancel]
  /// fires immediately with the original reason.
  void bindCancel(void Function(String reason) onCancel) {
    _onCancel = onCancel;
    if (_cancelled) onCancel(_reason);
  }
}
