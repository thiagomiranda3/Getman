// Confirmation is the sole path to a history-only mutation.
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/theme/themes/brutalist/brutalist_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/domain/repositories/storage_inspector.dart';
import 'package:getman/features/settings/domain/repositories/vault_repository.dart';
import 'package:getman/features/settings/presentation/widgets/storage_inspector_dialog.dart';

class _Inspector implements StorageInspector {
  int calls = 0;
  @override
  Future<void> clearHistory() async => calls++;
  @override
  Future<List<StorageEntry>> inspect() async => [
    (
      category: StorageCategory.history,
      records: calls == 0 ? 3 : 0,
      protected: false,
      bytes: null,
    ),
    (
      category: StorageCategory.cookies,
      records: 7,
      protected: false,
      bytes: null,
    ),
  ];
}

class _Vault extends Fake implements VaultRepository {
  @override
  bool get pending => true;
}

void main() {
  testWidgets('cancel preserves records, confirm clears history only', (
    tester,
  ) async {
    final inspector = _Inspector();
    await tester.pumpWidget(
      MaterialApp(
        theme: brutalistTheme(Brightness.light),
        home: Scaffold(
          body: StorageInspectorDialog(inspector: inspector, vault: _Vault()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Restart and unlock to finish encryption.'),
      findsOneWidget,
    );
    expect(find.text('Outside vault'), findsNWidgets(2));
    Future<void> choose(String label) async {
      await tester.tap(find.text('CLEAR ALL HISTORY'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('CANCEL');
    expect(inspector.calls, 0);
    expect(find.text('3'), findsOneWidget);
    await choose('CLEAR');
    expect(inspector.calls, 1);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });
}
