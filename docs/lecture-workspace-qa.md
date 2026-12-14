# Verificação da fila e do leitor

A pré-visualização usa aulas fictícias e dados em memória. Os ecrãs usam a navegação, o tema e os componentes da app. O alvo de pré-visualização abre diretamente em **Sync**.

## Executar

Em `apps/client`:

```powershell
flutter pub get
flutter analyze
flutter test test/features/lecture_flow_test.dart test/features/navigation_test.dart test/features/manual_import_test.dart test/features/responsive_pages_test.dart test/integration/sync_coordinator_test.dart
flutter run -d windows -t tool/lecture_design_preview.dart
flutter devices
flutter run -d <android-device-id> -t tool/lecture_design_preview.dart
```

## Verificar no Windows e no Android

1. Na fila, confirme que **Needs review**, **Failed** e **Ready to study** identificam ações diferentes. Filtre as aulas prontas e abra **Breadth-first search**.
2. No Windows, alargue a janela até ver a fila e o detalhe lado a lado. Alterne entre duas aulas e reduza a largura para verificar o regresso à navegação de um painel. Use Tab para percorrer os controlos e Enter para abrir a aula e o leitor. Use Esc para fechar o leitor e confirme que regressa ao detalhe.
3. No Android, abra o leitor e percorra toda a transcrição. Seleccione texto, feche com o botão Voltar e confirme que os controlos continuam acessíveis com o tamanho de texto do sistema aumentado. Repita em tema claro e escuro.
4. Abra **Hash tables and collisions**. A escolha de classe deve estar acima da classificação e do histórico. Abra a lista de classes e cancele. Abra **Normal forms in practice** e confirme que a falha tem uma ação junto à explicação. Uma aula em processamento deve mostrar a fase atual.
5. Active o modo de avião e compare **Breadth-first search** com **How DNS resolves a name**. A primeira deve abrir a transcrição guardada. A segunda deve indicar que o estado foi recebido e que o conteúdo da transcrição está indisponível neste dispositivo.
6. Os testes cobrem a fila vazia e o cancelamento da importação. O processamento efetivo, as novas tentativas e a publicação são responsabilidade dos testes de integração com serviços simulados.

## Capturas reproduzíveis

O teste de captura renderiza os widgets da app no motor do Flutter e escreve PNGs. Os dois perfis espelham as dimensões de uma janela Windows e de um telefone Android. O teste permite comparar a hierarquia, os temas e a legibilidade com o mesmo conteúdo em cada revisão.

| Perfil | Ecrã | Antes | Depois |
|---|---|---|---|
| Windows, claro | Fila | [PNG](lecture-workspace-captures/before/desktop-queue.png) | [PNG](lecture-workspace-captures/after/desktop-queue.png) |
| Windows, claro | Detalhe | [PNG](lecture-workspace-captures/before/desktop-detail.png) | [PNG](lecture-workspace-captures/after/desktop-detail.png) |
| Windows, claro | Leitor | [PNG](lecture-workspace-captures/before/desktop-reader.png) | [PNG](lecture-workspace-captures/after/desktop-reader.png) |
| Android, escuro | Fila | [PNG](lecture-workspace-captures/before/phone-queue.png) | [PNG](lecture-workspace-captures/after/phone-queue.png) |
| Android, escuro | Detalhe | [PNG](lecture-workspace-captures/before/phone-detail.png) | [PNG](lecture-workspace-captures/after/phone-detail.png) |
| Android, escuro | Leitor | [PNG](lecture-workspace-captures/before/phone-reader.png) | [PNG](lecture-workspace-captures/after/phone-reader.png) |

```powershell
$env:CLASSSYNC_DESIGN_CAPTURES = Join-Path $PWD 'build/lecture-captures'
flutter test tool/lecture_design_capture_test.dart
```

## Resultados

- `flutter analyze --no-pub` terminou sem problemas. Passaram 58 testes, incluindo as duas sessões de captura.
- Windows nativo confirmou a fila e o detalhe lado a lado. Tab, Enter e Esc foram verificados em testes de widgets. [Captura Windows](lecture-workspace-captures/native/windows-native-queue.png)
- O emulador Android API 36 abriu a fila, o detalhe e o leitor. Em modo de avião, o leitor abriu a transcrição guardada e permitiu ler até à última passagem em tema escuro. [Fila offline](lecture-workspace-captures/native/android-native-offline.png) · [Detalhe](lecture-workspace-captures/native/android-native-dark-detail.png) · [Leitor](lecture-workspace-captures/native/android-native-dark-reader.png)
- O perfil compacto foi testado a 200% em Flutter. A escala de texto do sistema, a navegação integral no Windows nativo, um dispositivo Android físico e iOS ficaram por verificar.


