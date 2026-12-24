import 'package:classsync/features/academic/academic_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);
  testWidgets(
    'fresh PT-PT academic-only at 200% skips sources with truthful privacy',
    (t) async {
      final f = AcademicOnlyFixture();
      await f.initialize();
      try {
        await mountOnboarding(t, f);
        expect(
          find.text(
            'A automatização de aulas envia conteúdo das transcrições e contexto para o Gemini e publica os resumos gerados no Notion. Processa apenas gravações que tens autorização para usar e verifica os requisitos e termos dos serviços.',
          ),
          findsOneWidget,
        );
        final privacy = find.textContaining('credenciais dos serviços');
        expect(privacy, findsOneWidget);
        await t.ensureVisible(privacy);
        await t.pumpAndSettle();
        expect(find.textContaining('cópias cifradas da conta'), findsOneWidget);
        expect(
          find.textContaining('incluindo títulos e descrições das tarefas'),
          findsOneWidget,
        );
        final disclosureScroll = find
            .ancestor(of: privacy, matching: find.byType(SingleChildScrollView))
            .first;
        for (
          var attempt = 0;
          attempt < 4 &&
              t.getRect(privacy).bottom > t.getRect(disclosureScroll).bottom;
          attempt++
        ) {
          await t.drag(disclosureScroll, const Offset(0, -300));
          await t.pumpAndSettle();
        }
        expect(
          t.getRect(privacy).bottom,
          lessThanOrEqualTo(t.getRect(disclosureScroll).bottom + 1),
        );
        await tapOnboarding(t, find.text('Apenas área académica'));
        expect(find.text('Liga as tuas fontes académicas.'), findsOneWidget);
        expect(find.textContaining('apenas neste dispositivo'), findsOneWidget);

        // Invalid partial credentials are refused locally, not sent anywhere.
        await enterOnboarding(
          t,
          'Utilizador do Portal ou e-mail do ISEP',
          'synthetic-only',
        );
        t.view.viewInsets = const FakeViewPadding(bottom: 240);
        await t.pumpAndSettle();
        await tapOnboarding(t, find.text('Guardar ou ignorar'));
        expect(find.text('Portal: ambos os campos ou nenhum.'), findsOneWidget);
        final error = find.text('Portal: ambos os campos ou nenhum.');
        final body = find
            .ancestor(of: error, matching: find.byType(SingleChildScrollView))
            .first;
        final viewport = t.getRect(body);
        final errorRect = t.getRect(error);
        expect(errorRect.top, greaterThanOrEqualTo(viewport.top - 1));
        expect(errorRect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
        for (final label in ['Voltar', 'Guardar ou ignorar']) {
          final action = t.getRect(find.text(label));
          expect(action.top, greaterThanOrEqualTo(viewport.bottom));
          expect(action.bottom, lessThanOrEqualTo(328));
        }
        expect(t.view.viewInsets.bottom, 240);
        expect(
          find.ancestor(
            of: error,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.liveRegion == true,
            ),
          ),
          findsOneWidget,
        );
        expect((await f.database.readSettings()).setupComplete, isFalse);
        expectNoOnboardingEffects(f);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        await enterOnboarding(t, 'Utilizador do Portal ou e-mail do ISEP', '');
        await tapOnboarding(t, find.text('Guardar ou ignorar'));
        expect(find.text('A tua área académica está pronta.'), findsOneWidget);
        expect(find.textContaining('não estão configuradas'), findsOneWidget);
        await tapOnboarding(t, find.text('Concluir configuração'));
        final settings = await f.database.readSettings();
        expect(settings.setupComplete, isTrue);
        expect(settings.isLocalAcademicOnly, isTrue);
        expect(settings.relayBaseUrl, isNull);
        expect(settings.notionSubjectsDataSourceId, isNull);
        expect(settings.notionSummariesDataSourceId, isNull);
        expect(find.byType(AcademicScreen), findsOneWidget);
        expect(find.text('Horário'), findsWidgets);
        expect(find.text('Biblioteca'), findsNothing);
        expect(find.text('Sincronização'), findsNothing);
        expectNoOnboardingEffects(f);
      } finally {
        await f.dispose(t);
      }
    },
  );
}
