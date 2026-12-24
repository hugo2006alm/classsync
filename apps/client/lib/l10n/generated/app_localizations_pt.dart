// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get navOverview => 'Início';

  @override
  String get navClasses => 'Cadeiras';

  @override
  String get navLibrary => 'Biblioteca';

  @override
  String get navAcademic => 'Académico';

  @override
  String get navSync => 'Sincronização';

  @override
  String get navSettings => 'Definições';

  @override
  String get more => 'Mais';

  @override
  String get moreDestinations => 'Mais destinos';

  @override
  String get workspaceTools => 'Ferramentas';

  @override
  String get workspaceSyncSubtitle => 'Fila de aulas e importações';

  @override
  String get workspaceSettingsSubtitle =>
      'Ligações, dispositivos e preferências';

  @override
  String get studyDesk => 'Área de estudo';

  @override
  String get classesSubtitle =>
      'Cadeiras atuais, futuras e concluídas do Notion';

  @override
  String get librarySubtitle => 'Apontamentos de aulas no Notion, por semestre';

  @override
  String get settingsSubtitle =>
      'Integrações, automatização, IA, armazenamento e diagnóstico';

  @override
  String get lectureQueue => 'Fila de aulas';

  @override
  String get starting => 'O ClassSync está a iniciar';

  @override
  String get localDatabaseOpenFailed =>
      'O ClassSync não conseguiu abrir a base de dados local.';

  @override
  String get refresh => 'Atualizar';

  @override
  String get refreshing => 'A atualizar';

  @override
  String get syncNow => 'Sincronizar agora';

  @override
  String get syncing => 'A sincronizar…';

  @override
  String get importTranscript => 'Importar transcrição';

  @override
  String get syncInProgress => 'Sincronização em curso';

  @override
  String get tryAgain => 'Tentar novamente';

  @override
  String get openQueue => 'Abrir fila';

  @override
  String syncFailed(String error) {
    return 'Falha na sincronização: $error';
  }

  @override
  String get syncComplete => 'Sincronização concluída · Está tudo atualizado.';

  @override
  String syncCompleteCounts(int discovered, int processed) {
    return 'Sincronização concluída · $discovered encontrados · $processed processados';
  }

  @override
  String syncFailedSuffix(int failed) {
    return ' · $failed com falha';
  }

  @override
  String get classesLoadError => 'Não foi possível carregar as cadeiras';

  @override
  String get libraryLoadError =>
      'Não foi possível carregar a biblioteca do Notion.';

  @override
  String get academicCacheError =>
      'Não foi possível abrir os dados académicos guardados';

  @override
  String get academicCacheHelp =>
      'Não foi possível abrir os dados académicos guardados. Tente novamente sem alterar as credenciais do Portal.';

  @override
  String get academicConnections => 'Ligações';

  @override
  String get refreshSection => 'Atualizar secção';

  @override
  String get academicTimetable => 'Horário';

  @override
  String get academicTasks => 'Tarefas';

  @override
  String get academicEvaluations => 'Avaliações';

  @override
  String get academicAbsences => 'Faltas';

  @override
  String get academicSchoolCalendar => 'Calendário escolar';

  @override
  String get academicGradesProgress => 'Notas e progresso';

  @override
  String get academicFinance => 'Finanças';

  @override
  String get moreAcademicSections => 'Mais secções académicas';

  @override
  String moreSectionLabel(String section) {
    return 'Mais · $section';
  }

  @override
  String get retryModelTitle => 'Experimentar outro modelo Gemini?';

  @override
  String get classIdentification => 'A identificação da cadeira';

  @override
  String get summaryGeneration => 'A geração do resumo';

  @override
  String retryModelSummary(String operation, int count, String model) {
    return '$operation falhou $count vezes. Modelo atual: $model.';
  }

  @override
  String get retryModelLabel => 'Modelo para nova tentativa';

  @override
  String get keepScheduledRetry => 'Manter tentativa agendada';

  @override
  String get keepCurrentModel => 'Manter modelo atual';

  @override
  String get switchRetryNow => 'Trocar e tentar novamente';

  @override
  String retryFailed(String error) {
    return 'A nova tentativa falhou: $error';
  }
}

/// The translations for Portuguese, as used in Portugal (`pt_PT`).
class AppLocalizationsPtPt extends AppLocalizationsPt {
  AppLocalizationsPtPt() : super('pt_PT');

  @override
  String get navSettings => 'Definições';
}
