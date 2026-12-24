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

  @override
  String get localAcademicWorkspace => 'Área académica local';

  @override
  String get localAcademicPreferencesUnavailable =>
      'As preferências académicas não estão disponíveis.';

  @override
  String get localAcademicScope =>
      'Os teus registos ficam neste dispositivo. A automatização de aulas e a sincronização de conta não estão configuradas.';

  @override
  String get localAcademicConnections => 'Portal do ISEP e Moodle';

  @override
  String get localAcademicOptionalSources =>
      'Fontes académicas só de leitura · opcionais';

  @override
  String get localAcademicAutoRefresh =>
      'Atualizar fontes académicas automaticamente';

  @override
  String get localAcademicAutoRefreshHelp =>
      'Manter as fontes ligadas atualizadas.';

  @override
  String get localAcademicReminders => 'Lembretes académicos';

  @override
  String get localAcademicRemindersHelp => 'Notificações locais opcionais.';

  @override
  String get checkForUpdates => 'Procurar atualizações';

  @override
  String get preferenceSaveFailed =>
      'Não foi possível guardar esta preferência.';

  @override
  String get upcomingTasks => 'Próximas tarefas';

  @override
  String get addLocalTask => 'Adicionar tarefa local';

  @override
  String get localTasksMoodleEmpty =>
      'Sem tarefas locais nem próximas entregas na cópia guardada do Moodle.';

  @override
  String get localTasksConnectMoodle =>
      'Adiciona uma tarefa local ou liga o Moodle para consultares os prazos oficiais.';

  @override
  String get taskLabel => 'Tarefa';

  @override
  String get optionalSubject => 'Cadeira (opcional)';

  @override
  String get optionalDetails => 'Detalhes (opcional)';

  @override
  String get noDeadline => 'Sem prazo';

  @override
  String get noConfirmedDeadline => 'Sem prazo confirmado';

  @override
  String get clearDeadline => 'Remover prazo';

  @override
  String get cancelAction => 'Cancelar';

  @override
  String get addAction => 'Adicionar';

  @override
  String get saveAction => 'Guardar';

  @override
  String get editAction => 'Editar';

  @override
  String get completeAction => 'Concluir';

  @override
  String get reopenAction => 'Reabrir';

  @override
  String get restoreAction => 'Restaurar';

  @override
  String get dismissAction => 'Dispensar';

  @override
  String get enterTaskTitle => 'Introduz um título para a tarefa.';

  @override
  String get taskSaveFailed => 'Não foi possível guardar esta tarefa.';

  @override
  String get editLocalTask => 'Editar tarefa local';

  @override
  String get reviewLectureTask => 'Rever tarefa da aula';

  @override
  String get detailsLabel => 'Detalhes';

  @override
  String get manualEvaluation => 'Avaliação manual';

  @override
  String get noUpcomingEvaluations => 'Sem próximas avaliações';

  @override
  String get noUpcomingEvaluationsHelp =>
      'Os testes, exames, apresentações e outras avaliações com nota aparecem aqui. Os prazos de entrega ficam em Tarefas.';

  @override
  String get titleLabel => 'Título';

  @override
  String get assessmentType => 'Tipo de avaliação';

  @override
  String get assessmentTypeHelp =>
      'Adiciona apenas avaliações que contem diretamente para a nota.';

  @override
  String get assessmentTest => 'Teste';

  @override
  String get assessmentExam => 'Exame';

  @override
  String get assessmentPresentation => 'Apresentação';

  @override
  String get assessmentOral => 'Prova oral';

  @override
  String get assessmentDefence => 'Defesa de projeto';

  @override
  String get subjectLabel => 'Cadeira';

  @override
  String get ownLocalSubject => 'Nome da tua cadeira · fica neste dispositivo';

  @override
  String get enterTitleAndSubject => 'Introduz um título e uma cadeira.';

  @override
  String get addAssessmentWeight => 'Adicionar ponderação';

  @override
  String get assessmentLabel => 'Avaliação';

  @override
  String get assessmentExample => 'Exemplo: Teste 1';

  @override
  String get optionalGrade => 'Nota (opcional, 0–20)';

  @override
  String get gradeWeight => 'Ponderação (%)';

  @override
  String get optionalMinimumGrade => 'Nota mínima (opcional)';

  @override
  String get manualGradeRequiredError => 'Indica a cadeira e a avaliação.';

  @override
  String get manualGradeValueError => 'Nota: 0–20 ou em branco.';

  @override
  String get manualGradeWeightError => 'Ponderação: mais de 0%, até 100%.';

  @override
  String get manualGradeMinimumError => 'Nota mínima: 0–20 ou em branco.';

  @override
  String manualGradeNotOfficial(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count valores manuais · não oficiais',
      one: '1 valor manual · não oficial',
    );
    return '$_temp0';
  }

  @override
  String get manualProvisionalValue => 'Valor provisório manual';

  @override
  String get noGradesCached => 'Sem notas guardadas';

  @override
  String get noGradesCachedHelp =>
      'Os valores do Portal continuam a ser oficiais. Os valores provisórios manuais estão sempre identificados.';
}

/// The translations for Portuguese, as used in Portugal (`pt_PT`).
class AppLocalizationsPtPt extends AppLocalizationsPt {
  AppLocalizationsPtPt() : super('pt_PT');

  @override
  String get navSettings => 'Definições';
}
