# operational_rules

Validação do hexa (Swift/SwiftUI, SwiftPM, macOS 14+). Este arquivo é a fonte única de validação do repositório; os demais apontam para cá.

## Validação de escopo fechado

- Rodar só o que pode falhar por causa do diff da tarefa. Antes de cada comando, ligá-lo a um arquivo alterado. Sem essa ligação, não rodar.
- Rodar os testes dos arquivos alterados e dos chamadores diretos do contrato que mudou. Informar as classes de teste no comando, nunca o alvo `hexaTests` inteiro nem `swift test` sem filtro.
- Rodar compilação só quando houver código alterado, limitada ao produto ou alvo tocado. O projeto não tem lint configurado; a checagem de tipos é a própria compilação.
- Mudança só em documentação, prompt, skill ou texto não roda build nem testes de código, exceto os testes que validam aquele próprio arquivo.
- Mudança em migração de dados, API, permissão ou vários módulos soma os testes de cada parte tocada. Ela não aciona a suíte completa.
- Cada validação passa uma vez. Depois de nova edição, repetir só o que ela afetou.
- Se um comando passar de cerca de 2 minutos, conferir o escopo. Se houver teste sem relação com o diff, parar e recortar. Se tudo for do escopo, deixar terminar.
- A suíte completa só roda na preparação de release (`scripts/release/BUILD_AND_RELEASE.md`), em mudança na configuração global dos testes (alvo `hexaTests` no `Package.swift`) ou a pedido explícito do usuário.
- Falha fora do escopo é informada, não corrigida, e não bloqueia a tarefa. Falha causada pela mudança é corrigida.
- No relatório final, dizer o que rodou e o que ficou de fora. Nunca chamar de aprovado o que não rodou.

## Comandos por escopo

| Diff da tarefa | Comando |
|---|---|
| Código do app (`Sources/Hexa/`) | `swift build --product Hexa` |
| Helper do Fan Control | `swift build --product FanControlHelper` |
| Ponte do player | `swift build --product NowPlayingAdapter` |
| Biblioteca usada por mais de um produto (`FanControlCore`, `NotchPlaybackCore`) | os produtos que dependem dela no `Package.swift` |
| `Package.swift` (alvos, produtos, dependências) | `swift build` |
| Código coberto por testes, ou o próprio teste | `swift test --filter 'hexaTests\.(ClasseATests\|ClasseBTests)/'` |
| Script Python com teste em `scripts/` | `python3 <caminho do test_*.py correspondente>` |
| `build.sh`, recursos ou empacotamento | `./build.sh` (gera `build/hexa.app`, fora do Git) |
| Qualquer arquivo, antes de commit | `git diff HEAD --check -- <arquivos da tarefa>` |

O filtro do `swift test` recebe o nome da classe, que em geral é o nome do arquivo em `Tests/hexaTests/`. O `swift test` já compila o app: não repetir `swift build --product Hexa` para o mesmo diff.

## Gate local automático

Além da validação de escopo fechado acima, o repositório executa dois gates
mecânicos via `core.hooksPath` em `.githooks/`:

| Hook | Alvo | Escopo | Custo | Bloqueia |
|------|------|--------|-------|----------|
| `pre-commit` | index staged | varredura de segredo nas linhas adicionadas | segundos | segredo no diff do commit |
| `pre-push` | commit enviado e range | `git diff --check` no range | leitura Git | whitespace/marcadores no range |

Nenhum dos dois roda `swift build`, `swift test` nem empacotamento: isso fica no
fluxo de escopo fechado desta regra. Instalação: `./scripts/install-git-hooks.sh`
(gesto manual; `core.hooksPath` não viaja no clone).

Index compartilhado no mesmo worktree:

```bash
HEXA_GATE_PATHS="Sources/Foo.swift" git commit -- Sources/Foo.swift
```

Emergência: `git commit --no-verify` ou `git push --no-verify`.

Manifesto: `scripts/gate-manifest.json` (schema `hexa-gate-manifest/1`).
Detalhes: `.githooks/README.md`.

## Critério

Fechar contra o critério definido na tarefa (o que prova a mudança), não contra impressão de pronto. Nem toda verificação é teste automatizado: sem pedido explícito de testes, o critério fecha em gate estático + evidência no código.

## Gate de arquitetura

Além da validação por escopo: nenhuma mudança introduz polling em fundo, timer automático ou amostragem fora da visibilidade do painel sem estar nas exceções nominadas de `on-demand-architecture.md`; órfão criado pela mudança (import, alvo, recurso) é removido na mesma mudança.

## Build para teste no app real

Todo build entregue ao operador para testar, inclusive melhoria pontual ou teste rápido, substitui o Hexa instalado mantendo as permissões já concedidas. Pedir as permissões de novo por causa do build é defeito do build.

1. Gerar com `./build.sh --release` sem `HEXA_CODESIGN_IDENTITY`. O script assina com o certificado que satisfaz o requisito designado de `/Applications/hexa.app`; se ele falhar por falta de certificado compatível, parar e informar, sem forçar outra identidade.
2. Entregar só `build/hexa.app`, com o nome `hexa.app`. Proibido entregar cópia em outra pasta ou com outro nome (`.app-work/private/tmp/`, sufixos como `-candidate`): o operador instala por substituição, e duas instâncias com o mesmo bundle ID travam o desktop (ISSUE-070).
3. Não abrir o build gerado. Quem instala e abre é o operador, salvo pedido explícito de instalação, que segue a seção abaixo.
4. Antes de entregar, conferir no bundle: `codesign --verify --deep --strict`, o requisito designado da cópia instalada satisfeito (`codesign --verify --test-requirement`) e `lipo -archs` igual a `arm64`.
5. Na entrega, informar o caminho, o commit carimbado (`HexaBuildCommit`) e que basta substituir `/Applications/hexa.app`.

Exceção: se a cópia instalada não for Developer ID (Team `TL39VUL8DC`, o das versões publicadas), avisar antes de gerar que o build compatível herda esse desvio e que voltar ao Developer ID pede as permissões uma vez. O operador decide.

## Atualização local do app instalado

Quando o objetivo inclui instalar um build local sobre uma cópia já instalada:

1. Identificar o caminho real da cópia usada e confirmar se há processo ativo e de onde ele executa. Não presumir que `build/hexa.app` é a instalação em uso.
2. Conferir a identidade de assinatura e o designated requirement do bundle instalado. Construir o novo bundle com a mesma identidade, bundle ID e requisito de código. Sem `HEXA_CODESIGN_IDENTITY`, o `build.sh` escolhe o certificado do Keychain que satisfaz o requisito de `/Applications/hexa.app` (outro caminho via `HEXA_INSTALLED_APP`) e falha se nenhum satisfizer, em vez de gerar um bundle que perde as permissões. No macOS 27, `MenuBarHiding` exige Developer ID.
3. Antes da substituição, guardar uma cópia recuperável do bundle em `.app-work/private/tmp/` e provar que o caminho está ignorado por Git. Preferências do usuário ficam fora do bundle e não devem ser apagadas.
4. Encerrar o app normalmente. Não substituir um bundle que ainda esteja em execução nem forçar o encerramento se houver operação ou documento com risco de perda.
5. Substituir o bundle instalado por inteiro no mesmo caminho, sem manter uma segunda instância e sem copiar por cima de modo que mescle arquivos antigos com novos. Não editar nem remover registros de privacidade e segurança do macOS como parte da instalação.
6. Antes de reabrir, verificar a assinatura e comparar o designated requirement com o bundle anterior. Depois de abrir, confirmar novamente o caminho e a versão do processo ativo e conferir o estado das permissões e do recurso testado.

Se a identidade ou o requisito de código mudar, não trate a instalação como atualização equivalente: o macOS pode exigir nova concessão de Acessibilidade ou de outra permissão. Preserve o backup e pare para explicar a diferença antes de pedir qualquer alteração em Ajustes do Sistema.
