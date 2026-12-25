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
      'Os teus registos ficam neste dispositivo. A automatização de aulas e a sincronização de conta não estão configuradas. Ainda não existe cópia de segurança nem restauro na aplicação. Guarda os dados desta aplicação. Um código de recuperação de conta não recupera estes registos.';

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
  String get taskChangedReopen =>
      'Esta tarefa foi alterada. Fecha e volta a abri-la antes de editar.';

  @override
  String get evaluationReminderChangedReopen =>
      'Esta avaliação foi alterada. Volta a abri-la antes de definir um lembrete.';

  @override
  String get evaluationReminderSaveFailed =>
      'Não foi possível atualizar este lembrete.';

  @override
  String get evaluationReminderDefaultsPartial =>
      'Não foi possível atualizar todos os lembretes. Revê as opções atuais e tenta novamente.';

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

  @override
  String get setupWelcomeEyebrow => 'BEM-VINDO À ÁREA DE ESTUDO';

  @override
  String get setupWelcomeTitle =>
      'Das aulas aos apontamentos, sem complicações.';

  @override
  String get setupWelcomeDescription =>
      'Usa apenas a área académica ou ativa a automatização para transformar aulas do Fireflies em apontamentos no Notion.';

  @override
  String get setupLocalOnly => 'Apenas área académica';

  @override
  String get setupLocalOnlyHelp =>
      'Horário, notas, tarefas. Sem IA/relay nem cópia de segurança na app.';

  @override
  String get setupRecovery => 'Usar código de recuperação';

  @override
  String get setupRecoveryHelp =>
      'Já tens conta? Recupera a configuração guardada. Isto não é uma cópia de segurança completa dos dados.';

  @override
  String get setupLectureGuide => 'Para automatizar aulas, prepara o seguinte';

  @override
  String get setupGuideFireflies => 'Uma chave da API do Fireflies';

  @override
  String get setupGuideGemini => 'Uma chave da API do Gemini';

  @override
  String get setupGuideNotion =>
      'Um token de integração do Notion com acesso à página do ISEP';

  @override
  String get setupLectureDataNotice =>
      'A automatização de aulas envia conteúdo das transcrições e contexto para o Gemini e publica os resumos gerados no Notion. Processa apenas gravações que tens autorização para usar e verifica os requisitos e termos dos serviços.';

  @override
  String get setupRelayRegistration =>
      'O registo depende do relay escolhido. Pode ser aberto ou exigir um convite ou token de registo. Sem acesso ao registo, não é possível criar uma conta.';

  @override
  String get setupRelayPolicyCheck =>
      'A política de registo é verificada antes de criar a conta.';

  @override
  String get setupPrivacyDisclosure =>
      'As chaves ficam no armazenamento seguro do dispositivo. Ao emparelhar dispositivos, as credenciais dos serviços e alguns dados da fila e das tarefas, incluindo títulos e descrições das tarefas, viajam também em cópias cifradas da conta. O relay trata metadados de webhooks e sincronização.';

  @override
  String get setupAcademicEyebrow => 'FONTES ACADÉMICAS · OPCIONAIS';

  @override
  String get setupAcademicTitle => 'Liga as tuas fontes académicas.';

  @override
  String get setupAcademicLocalDescription =>
      'Liga estas fontes só de leitura agora ou mais tarde nas Definições. As tarefas e avaliações manuais funcionam sem o ISEP.';

  @override
  String get setupAcademicFullDescription =>
      'Opcional: importa o horário e as notas. As tarefas e avaliações manuais funcionam sem o ISEP.';

  @override
  String get setupAcademicToggle => 'Usar o Portal do ISEP e o Moodle';

  @override
  String get setupAcademicToggleHelp =>
      'Consulta o horário e as notas do Portal e os trabalhos do Moodle. Podes ligar mais tarde.';

  @override
  String get setupAcademicLocalPrivacy =>
      'Só de leitura. As credenciais ficam guardadas em segurança apenas neste dispositivo.';

  @override
  String get setupAcademicPairedPrivacy =>
      'Só de leitura. As credenciais ficam no armazenamento seguro e são sincronizadas apenas na cópia cifrada da conta.';

  @override
  String get setupPortalSubtitle => 'Recomendado · utilizador e palavra-passe';

  @override
  String get setupPortalUsername => 'Utilizador do Portal ou e-mail do ISEP';

  @override
  String get setupPortalUsernameHelp =>
      'Na primeira ligação, são necessários o utilizador e a palavra-passe.';

  @override
  String get setupPortalPassword => 'Palavra-passe do Portal';

  @override
  String get setupPortalPasswordHint =>
      'A mesma palavra-passe de portal.isep.ipp.pt';

  @override
  String get setupMoodleSubtitle =>
      'Opcional · utilizador e palavra-passe do ISEP';

  @override
  String get setupUsePortalCredentials => 'Usar as credenciais do Portal';

  @override
  String get setupMoodleUsername => 'Utilizador do Moodle ou e-mail do ISEP';

  @override
  String get setupMoodleUsernameHint =>
      'Normalmente, o mesmo utilizador do Portal';

  @override
  String get setupMoodlePassword => 'Palavra-passe do Moodle';

  @override
  String get setupMoodlePasswordHint => 'Deixa em branco para ligar mais tarde';

  @override
  String get setupMoodleTokenHelp =>
      'O ClassSync usa as credenciais para obter um token da app Moodle. Guarda apenas o token e elimina a palavra-passe do formulário.';

  @override
  String get setupConnectLater =>
      'Podes ligar ou substituir cada fonte mais tarde em Académico → Ligações.';

  @override
  String get setupAccountEyebrow => 'A TUA CONTA';

  @override
  String get setupAccountRestoreTitle => 'Recupera a tua área de estudo.';

  @override
  String get setupAccountNewTitle =>
      'Mantém os espaços de cada pessoa separados.';

  @override
  String get setupAccountDescription =>
      'Uma conta privada liga os teus computadores e telemóvel. Cada pessoa cria a sua conta, chaves, espaço Notion e fila.';

  @override
  String get setupAccountName => 'O teu nome';

  @override
  String get setupAccountNameHint =>
      'Nome apresentado nos teus dispositivos ClassSync';

  @override
  String get setupAccountNew => 'Nova conta';

  @override
  String get setupAccountJoin => 'Ligar à minha conta';

  @override
  String get setupAccountRecoveryHelp =>
      'Usa o código de recuperação para restaurar as chaves API e as ligações Notion guardadas. Não precisas de um token de registo. As avaliações e notas manuais, as tarefas locais e outros dados exclusivamente locais não são recuperados com este código. Guarda os dados da aplicação original.';

  @override
  String get setupAccountCode =>
      'Código de recuperação do primeiro dispositivo';

  @override
  String get setupCustomRelay => 'Relay personalizado (opcional)';

  @override
  String get setupRelayUrl => 'Endereço do relay';

  @override
  String get setupJoinAccount => 'Ligar à conta';

  @override
  String get setupCreateAccount => 'Criar conta privada';

  @override
  String get setupAccountRecoveryTitle => 'Recuperação da conta';

  @override
  String get setupAccountSaveCodeHelp =>
      'Guarda este código de recuperação antes de continuar. Permite recuperar a identidade da conta e decifrar a configuração noutro dispositivo. Não faz cópia de segurança dos registos académicos manuais nem dos dados que ficam no dispositivo.';

  @override
  String get setupCopyRecoveryCode => 'Copiar código de recuperação';

  @override
  String get setupRecoveryCodeSecurity =>
      'Guarda o código de recuperação num gestor de palavras-passe. O relay não tem a chave necessária para decifrar as chaves API e as definições sincronizadas.';

  @override
  String get recoveryScopeWarning =>
      'Um código de recuperação não é uma cópia de segurança completa: não recupera notas manuais, avaliações manuais nem tarefas locais. Ainda não existe cópia de segurança nem restauro académico na aplicação. Guarda os dados da aplicação original.';

  @override
  String get recoveryAccountNoAccount => 'Sem conta ClassSync';

  @override
  String get recoveryAccountJoinHelp =>
      'Aderir à tua conta existente com o código de recuperação ou criar uma conta para os teus dispositivos num perfil novo. Cada pessoa deve usar um perfil local diferente.';

  @override
  String get recoveryAccountConnectedHelp =>
      'O relay guarda cópias cifradas. Mantém o código de recuperação privado: permite associar outro dispositivo e decifrar as tuas chaves.';

  @override
  String get recoveryScopeFollowingTitle => 'O que é sincronizado';

  @override
  String get recoveryScopeSynced =>
      'Configuração guardada da conta: fontes Fireflies, chave Gemini, token e ligações Notion, token Moodle, acesso Portal e preferências sincronizadas. Após uma sincronização entre dispositivos bem-sucedida, também é possível recuperar até 500 registos de metadados de aulas e 500 tarefas geradas a partir de aulas da cópia cifrada.';

  @override
  String get recoveryScopeLocalTitle => 'O que permanece neste dispositivo';

  @override
  String get recoveryScopeLocal =>
      'As avaliações e notas manuais, as tarefas locais, os dados académicos importados e o histórico ficam neste dispositivo. O mesmo acontece com o arranque no Windows, a execução em segundo plano no Android, as notificações locais, as transcrições guardadas e os conteúdos gerados completos. As páginas publicadas no Notion permanecem no Notion.';

  @override
  String get recoveryScopeDataActionsTitle => 'Desligar e apagar localmente';

  @override
  String get recoveryScopeDisconnect =>
      'Desligar localmente remove o acesso à conta e a chave de decifragem deste dispositivo, não os registos, as credenciais das fontes nem as cópias na nuvem. Os outros dispositivos continuam ligados. Não permite revogar o acesso de um dispositivo perdido nem eliminar a conta.';

  @override
  String get recoveryJoinWithCode => 'Aderir com um código';

  @override
  String get recoveryJoinTitle => 'Aderir à tua conta ClassSync';

  @override
  String get recoveryCodeLabel => 'Código de recuperação';

  @override
  String get recoveryJoinAction => 'Aderir';

  @override
  String get recoveryDisconnectDevice => 'Desligar este dispositivo';

  @override
  String get recoveryDisconnectRetry => 'Tentar desligar localmente novamente';

  @override
  String get recoveryDisconnectTitle => 'Desligar este dispositivo?';

  @override
  String get recoveryDisconnectStart =>
      'Remove o acesso local à conta e a chave de decifragem deste dispositivo.';

  @override
  String get recoveryDisconnectFinish =>
      'Conclui a remoção do acesso local à conta e da chave de decifragem que ainda estão neste dispositivo.';

  @override
  String get recoveryDisconnectDetails =>
      'Os registos locais e as credenciais das fontes ficam neste dispositivo. As cópias na nuvem e os outros dispositivos não são alterados; isto não é uma eliminação da conta nem uma revogação remota.\n\nGuarda o código de recuperação num gestor de palavras-passe antes de desligar. Vais precisar desse código para voltares a aderir à conta.';

  @override
  String get recoveryDisconnectAction => 'Desligar';

  @override
  String get recoveryDisconnectDone =>
      'Este dispositivo está desligado. Os dados locais, a conta na nuvem e os outros dispositivos não foram alterados.';

  @override
  String get recoveryDisconnectChanged =>
      'A associação local à conta mudou. Revê-a antes de desligar.';

  @override
  String get recoveryDisconnectFailed =>
      'Não foi possível desligar localmente. Revê a conta atual e tenta novamente.';

  @override
  String get recoveryPurgeTitle => 'Apagar conteúdo de aulas guardado';

  @override
  String get recoveryPurgeHelp =>
      'Remove as transcrições guardadas, o trabalho parcial da IA e os resumos locais. Os metadados das aulas, os registos académicos, a conta e as páginas publicadas no Notion permanecem.';

  @override
  String get recoveryPurgeConfirmTitle => 'Apagar o conteúdo local das aulas?';

  @override
  String get recoveryPurgeAction => 'Apagar';

  @override
  String get setupReadyEyebrow => 'PRONTO';

  @override
  String get setupLocalReadyTitle => 'A tua área académica está pronta.';

  @override
  String get setupLocalReadyDescription =>
      'Os teus registos ficam neste dispositivo. Não estão ligados serviços de aulas, conta ou relay. Se ignoraste as fontes do ISEP, liga-as mais tarde nas Definições. Ainda não existe cópia de segurança nem restauro na aplicação. Guarda os dados desta aplicação; um código de recuperação de conta não recupera estes registos.';

  @override
  String get setupLocalReadyPrivacy =>
      'Apenas área local. A automatização de aulas e a sincronização entre dispositivos não estão configuradas.';

  @override
  String get setupStart => 'Iniciar configuração';

  @override
  String get setupTestContinue => 'Testar e continuar';

  @override
  String get setupSaveSkip => 'Guardar ou ignorar';

  @override
  String get setupCheckRelayContinue => 'Verificar e continuar';

  @override
  String get setupContinue => 'Continuar';

  @override
  String get setupFinish => 'Concluir configuração';

  @override
  String get setupBack => 'Voltar';

  @override
  String get setupProgress => 'Progresso da configuração';

  @override
  String get setupRailTitle => 'Etapas da configuração';

  @override
  String get setupRailPrivacyTitle => 'Privacidade por princípio';

  @override
  String get setupRailPrivacy =>
      'As chaves ficam guardadas em segurança. O emparelhamento sincroniza a configuração cifrada, incluindo credenciais.';

  @override
  String get setupStepWelcome => 'Bem-vindo';

  @override
  String get setupStepAcademic => 'Académico';

  @override
  String get setupStepRelay => 'Relay';

  @override
  String get setupStepAccount => 'Conta';

  @override
  String get setupStepAutomation => 'Automatização';

  @override
  String get setupStepReady => 'Pronto';

  @override
  String get setupStepCompleted => 'concluída';

  @override
  String get setupStepCurrent => 'atual';

  @override
  String get setupStepUpcoming => 'por fazer';

  @override
  String setupStepSemantics(int index, String label, String status) {
    return 'Etapa $index, $label, $status';
  }

  @override
  String get setupLocalIncompatible =>
      'Esta área já tem configuração de aulas ou conta. Continua a configuração existente ou usa a recuperação.';

  @override
  String get setupLocalOwnershipFailed =>
      'Não foi possível verificar a área local. Tenta novamente.';

  @override
  String get setupPortalBothFields => 'Portal: ambos os campos ou nenhum.';

  @override
  String get setupMoodleBothFields => 'Moodle: ambos os campos ou nenhum.';

  @override
  String get restoreReviewTitle => 'Revisão da cópia';

  @override
  String get restoreReviewOnly =>
      'Revê as escolhas. Nenhuma alteração é aplicada.';

  @override
  String get restoreReviewScope =>
      'Apenas avaliações manuais, notas provisórias e tarefas locais. Sem definições de conta, credenciais ou registos importados.';

  @override
  String restoreReviewProgress(int resolved, int total) {
    return '$resolved de $total escolhas';
  }

  @override
  String get restoreNeedsChoice => 'Por decidir';

  @override
  String get restoreAllRecords => 'Todos';

  @override
  String restoreConflictCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count conflitos',
      one: '1 conflito',
    );
    return '$_temp0';
  }

  @override
  String restoreIncomingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count novos registos',
      one: '1 novo registo',
    );
    return '$_temp0';
  }

  @override
  String restoreUnchangedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count registos sem alteração',
      one: '1 registo sem alteração',
    );
    return '$_temp0';
  }

  @override
  String restoreTargetOnlyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count registos existentes preservados',
      one: '1 registo existente preservado',
    );
    return '$_temp0';
  }

  @override
  String get restoreConflictLabel => 'Conflito';

  @override
  String get restoreIncomingLabel => 'Novo registo';

  @override
  String get restoreUnchangedLabel => 'Sem alteração';

  @override
  String get restoreTargetOnlyLabel => 'Registo existente preservado';

  @override
  String get restoreCurrent => 'Registo atual';

  @override
  String get restoreBackup => 'Registo da cópia';

  @override
  String get restoreAllFields => 'Ver todos os campos';

  @override
  String get restoreKeepCurrent => 'Manter o atual';

  @override
  String get restoreUseBackup => 'Usar o da cópia';

  @override
  String get restoreSkip => 'Ignorar';

  @override
  String get restoreChooseSubject => 'Escolhe a associação da cadeira';

  @override
  String get restoreUnlinked => 'Manter sem associação';

  @override
  String get restoreHintWarning =>
      'Uma referência da cópia não é uma associação verificada.';

  @override
  String get restoreNoVerifiedSubjects =>
      'Não existem cadeiras verificadas para associar.';

  @override
  String get restoreBlockedRecord =>
      'Este registo não pode ser usado nesta revisão.';

  @override
  String restoreMissingChoices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Faltam $count escolhas.',
      one: 'Falta 1 escolha.',
    );
    return '$_temp0';
  }

  @override
  String restoreCapacityCount(int count, int slots) {
    return 'Novos registos selecionados: $count / $slots';
  }

  @override
  String get restoreCapacityError =>
      'Demasiadas entradas para o limite indicado. Altera uma escolha.';

  @override
  String get restoreStale =>
      'Os dados para esta revisão mudaram. Volta a comparar.';

  @override
  String get restoreUnavailable =>
      'Esta revisão não está disponível para o espaço de trabalho ou lista de cadeiras indicada.';

  @override
  String get restoreReviewInvalid =>
      'Não é possível rever estas escolhas. Verifica os registos.';

  @override
  String get restoreCompareAgain => 'Voltar a comparar';

  @override
  String get restoreReviewAction => 'Rever escolhas';

  @override
  String get restoreReviewedTitle => 'Escolhas revistas';

  @override
  String get restoreNothingChanged => 'Nenhuma alteração aplicada.';

  @override
  String get restoreBackToChoices => 'Voltar às escolhas';

  @override
  String get restoreClose => 'Fechar';

  @override
  String get restoreClosedTitle => 'Revisão fechada';

  @override
  String get restoreNoActionable =>
      'Não são necessárias escolhas. Os registos existentes ficam preservados.';

  @override
  String get restoreNoValue => 'Não definido';

  @override
  String get restoreEmptyText => 'Vazio';

  @override
  String get restoreReference => 'Referência de cadeira não verificada';

  @override
  String get restoreStart => 'Início';

  @override
  String get restoreEnd => 'Fim';

  @override
  String get restoreDue => 'Prazo';

  @override
  String get restoreLocation => 'Local';

  @override
  String get restoreReminder => 'Lembrete (minutos)';

  @override
  String get restoreAcademicYear => 'Ano letivo';

  @override
  String get restoreGrade => 'Nota provisória';

  @override
  String get restoreWeightFraction => 'Fração do peso guardada';

  @override
  String get restoreMinimum => 'Nota mínima';

  @override
  String get restoreTaskStatus => 'Estado da tarefa';

  @override
  String get restoreTaskPending => 'Pendente';

  @override
  String get restoreTaskCompleted => 'Concluída';

  @override
  String get restoreTaskDismissed => 'Ignorada';

  @override
  String get restoreFieldRecordId => 'Identidade do registo';

  @override
  String get restoreAssessmentComponent => 'Componente da avaliação';

  @override
  String restoreLinkVerifiedSubject(String label) {
    return 'Associar a «$label»';
  }
}

/// The translations for Portuguese, as used in Portugal (`pt_PT`).
class AppLocalizationsPtPt extends AppLocalizationsPt {
  AppLocalizationsPtPt() : super('pt_PT');

  @override
  String get navSettings => 'Definições';
}
