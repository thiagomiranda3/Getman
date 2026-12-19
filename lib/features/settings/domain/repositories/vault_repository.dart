// A locked vault gates feature storage. The passphrase never leaves the
// local implementation and the UI has no access to the data key.
abstract interface class VaultRepository {
  bool get locked;
  bool get enabled;
  bool get pending;
  Future<bool> unlock(String password);
  Future<void> setPassword(String password);
}
