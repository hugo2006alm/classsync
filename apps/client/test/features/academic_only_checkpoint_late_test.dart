import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/academic_only_fixture.dart';

void main() {
  testWidgets(
    'existing durable owner checkpoint blocks late completion even without secure material',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await f.pump(t);
        await t.ensureVisible(find.text('Academic workspace only'));
        await t.tap(find.text('Academic workspace only'));
        await t.pumpAndSettle();
        await t.tap(find.text('Save or skip'));
        await t.pumpAndSettle();
        const owner = 'synthetic-owner';
        final checkpoint = await f.database.initializeAcademicCheckpoint(
          accountId: owner,
          seed: (_) => AcademicSnapshot.empty(owner),
        );
        final action = find.text('Finish setup');
        await t.ensureVisible(action);
        await t.tap(action);
        await t.pumpAndSettle();
        expect(
          find.text(
            'This workspace already has lecture or account setup. Continue the existing setup or use recovery instead.',
          ),
          findsOneWidget,
        );
        expect((await f.database.readSettings()).setupComplete, isFalse);
        final preserved = await f.database.readAcademicCheckpoint(owner);
        expect(preserved?.writerId, checkpoint.writerId);
        expect(preserved?.snapshot.encode(), checkpoint.snapshot.encode());
        expect(preserved?.generation, checkpoint.generation);
        expect(f.credentials.writes, isEmpty);
        expect(f.requests, isEmpty);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
