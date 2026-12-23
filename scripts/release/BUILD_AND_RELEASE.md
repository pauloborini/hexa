# Contrato de build e release do Hexa

## Versão e alvos

- Fonte canônica da versão: `Sources/Hexa/Resources/ReleaseVersion.txt`.
- Sincronizar a versão com `CHANGELOG.md`, `release.json`, tag e Homebrew Cask.
- `release.json` é gerado dentro da pasta do artefato, não é um arquivo-fonte na raiz.
- O build inteiro avança a partir do último build público. Exemplo: v0.2.0 build 2, v0.3.0 build 3.
- A nova seção do `CHANGELOG.md` é escrita somente na preparação da release, por comparação com a última versão efetivamente distribuída ao público do canal (na primeira distribuição, as capacidades entregues). Deve cobrir todos os idiomas de `AppLanguage.allCases`, agrupar por resultado percebido pelo usuário e comunicar capacidade nova, incompatibilidade, correção de defeito que o usuário podia encontrar e aviso de segurança apropriado. Omitir IDs internos, manutenção de testes, detalhes de implementação e erros intermediários da entrega. Issue não obriga nota pública e mudança pública não exige issue; erro de desenvolvimento normal não vira entrada só por ter existido.
- Alvo público: app macOS arm64 em DMG assinado com Developer ID e notarizado pela Apple.
- Destino: GitHub Releases em `pauloborini/hexa`; o mesmo DMG serve para instalação manual e Sparkle.
- O asset `appcast.xml` usa o enclosure versionado do DMG e a assinatura EdDSA.
- `Casks/hexa.rb` aponta para o DMG da tag pública e é atualizado depois da publicação.

## Branches, revisão e tags

- O repositório usa Gitflow: `develop` é a integração e `main` recebe releases públicas.
- Integrar mudanças de funcionalidade em `develop`. Depois de fechar o escopo, cortar `release/vX.Y.Z` da ponta validada de `develop` somente com pedido explícito do usuário e abrir a PR de release para `main`.
- Usar merge commit (`--no-ff`) para preservar o histórico de release.
- PRs de outros colaboradores precisam das aprovações configuradas no GitHub; não usar bypass administrativo para eles.
- PRs do proprietário podem usar bypass administrativo somente com autorização explícita. A autorização pode cobrir PRs equivalentes e sucessivas da mesma release quando o escopo estiver claro. Registrar cada PR afetada no runbook; nunca alterar a proteção global.
- Criar a tag anotada `vX.Y.Z` somente depois do PR para `main`, no SHA final validado.
- Depois da publicação, atualizar o Cask por PR para `main`. Em seguida, sincronizar `main` para `develop` por PR para levar versão, recibo e Cask.
- Depois da sincronização, conferir se as branches de feature, release, Cask e sync foram integradas e se há PRs que dependem delas. Somente com pedido explícito do usuário, remover apenas as branches já integradas e sem dependências. Manter `main`, `develop` e as tags de versão.
- O bootstrap v0.2.0 é a primeira release com updater; não criar release de teste pública para validar Sparkle.
- Rodar análise, testes e build local antes dos PRs. Gerar o pacote oficial no SHA validado de `main` depois da integração, pois `prepare_dmg.py` exige que a branch atual seja `main`.

## Teste depois da publicação

- A release não tem smoke manual nem registro de smoke (DEC-043). O gate são as verificações automáticas desta página.
- Depois de publicar, o mantenedor parte da versão pública anterior instalada pelo DMG oficial e atualiza pelo próprio app. Um bundle criado por `./build.sh` pode ter `CFBundleVersion` com timestamp maior que o build inteiro novo, e então o atualizador diz que o app já está atualizado.
- Não criar release pública de teste.

## Gates

1. Ler o estado de `main`, `develop`, tags, proteções, PRs e branches `release/*` antes de qualquer mudança remota. Aguardar o fechamento de qualquer corte de release ativo antes de iniciar outro.
2. Rodar `scripts/release/check-secrets.sh` e as classes A e B do gate anti-vazamento antes do build. Classe B de Flutter não se aplica a este app Swift.
3. Rodar `swift build`, `swift test`, `./build.sh --release` e os testes dos scripts de release afetados.
4. Cortar `release/vX.Y.Z` da ponta validada de `develop` somente com pedido explícito do usuário, preparar versão, changelog e recibos, validar gates locais e abrir PR para `main`. Consultar `gh pr checks` e reviews; se não houver checks, registrar isso no runbook sem marcar CI como aprovado. Bypass somente conforme a regra de branches acima.
5. Depois da integração, somente com pedido explícito do usuário, atualizar o checkout para `main` limpo no SHA do merge. Refazer o bundle Release e `build-release.sh` nesse SHA. Os binários de `build.json` precisam mostrar o mesmo SHA e `dirty: false`.
6. Gerar o DMG em `.app-work/releases/X.Y.Z/` com os produtos do mesmo SHA de `main`. Confirmar arm64, identidade Developer ID compatível com a instalação, assinatura e checksum.
7. Criar ou validar o backup EdDSA AES-256 fora do repositório antes de assinar o appcast. Conferir a evidência de recuperação da chave em um Chaveiro isolado. Notarizar o app e o DMG, validar os tickets e então gerar o appcast assinado a partir do DMG final.
8. Rodar a classe C no app e no DMG e conferir `codesign`, Gatekeeper e o requisito designado contra a versão pública anterior antes do publisher.
9. Criar a tag anotada no SHA final de `main`, enviar a tag e publicar apenas pelo publisher do repositório. Confirmar tag, estado da release, lista de assets e o feed `releases/latest` público.
10. Depois da publicação, gerar e testar o Homebrew Cask, integrar o Cask por PR para `main`, e sincronizar `main` para `develop` por PR.

## Comandos de distribuição

O perfil local usa o ambiente Python em `.app-work/releases/.venv` para instalar os requisitos declarados:

```bash
python3 -m venv .app-work/releases/.venv
RELEASE_PYTHON=.app-work/releases/.venv/bin/python
"$RELEASE_PYTHON" -m pip install -r scripts/release/requirements.txt
./build.sh --release
PRODUCTS=.app-work/releases/release-products-X.Y.Z-SHA
scripts/release/build-release.sh "$PRODUCTS"
"$RELEASE_PYTHON" scripts/release/prepare_dmg.py --app build/hexa.app --products "$PRODUCTS" --build N --identity SHA1_FINGERPRINT --output .app-work/releases/X.Y.Z
"$RELEASE_PYTHON" scripts/release/notarize.py .app-work/releases/X.Y.Z --keychain-profile hexa-notary --identity SHA1_FINGERPRINT
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin "$RELEASE_PYTHON" scripts/release/feed_prepare.py .app-work/releases/X.Y.Z/hexa-X.Y.Z-arm64.dmg X.Y.Z --workdir .app-work/releases/X.Y.Z/feed
git tag -a vX.Y.Z -m "Release X.Y.Z"
git push origin vX.Y.Z
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin "$RELEASE_PYTHON" scripts/release/publish.py .app-work/releases/X.Y.Z --repo pauloborini/hexa --notes .app-work/releases/RELEASE_X.Y.Z.md --appcast .app-work/releases/X.Y.Z/feed/appcast.xml --publish
"$RELEASE_PYTHON" scripts/release/write_cask.py .app-work/releases/X.Y.Z
"$RELEASE_PYTHON" scripts/release/test_write_cask.py
```

`N` é o número de build inteiro da versão e `X.Y.Z` é a versão canônica. Antes de `publish.py`, confirmar que `main`, tag e `release.json` apontam para o mesmo SHA. O publisher cria o rascunho, anexa o feed e só remove o rascunho quando os dois assets exigidos estão presentes.
Substituir `SHA` pelo prefixo do commit validado em `main`, `N` pelo próximo build público e `SHA1_FINGERPRINT` pela impressão digital exata do certificado selecionado.

Use uma pasta de produtos única por versão e SHA, fora da pasta final do DMG, para não sobrescrever artefatos anteriores. Passe o mesmo caminho a `build-release.sh` e `prepare_dmg.py --products`. A pasta `.app-work/releases/X.Y.Z` precisa estar livre antes de `prepare_dmg.py`.

Se houver vários certificados Developer ID, passe em `SHA1_FINGERPRINT` a impressão digital do certificado que corresponde ao Team ID e ao requisito designado da instalação atual. O seletor atual aceita a impressão digital ou o nome completo do certificado; o Team ID sozinho não corresponde.

O appcast de produção deve ser gerado depois de `notarize.py`. O script stapla o app e recria o DMG, alterando os bytes e o checksum. Um feed gerado antes da notarização fica assinado para o arquivo antigo.

## Ignorados e artefatos locais

A raiz já ignora `.app-work/`, `.build/` e `build/`. Os recibos locais, appcast, DMGs, bundles de trabalho e backups temporários do app devem ficar nesses caminhos e ser verificados com `git check-ignore -v`. O backup privado da chave EdDSA fica fora do repositório. Não adicionar regras redundantes ao `.gitignore` para esses caminhos.

## Backup da chave EdDSA

- Gerar o backup com `scripts/release/sparkle_keys.py export --image <caminho-fora-do-repo>` e digitar uma senha no prompt. Para automação, a senha pode entrar por stdin com `--password-file -`. O comando recusa sobrescrever uma imagem existente.
- Se a senha aleatória já estiver no Chaveiro, passe-a por stdin com `--password-file -` tanto em `export` quanto em `verify`. O valor não deve aparecer em argumentos, arquivos temporários ou saída do terminal.
- O fluxo local armazena uma senha aleatória no Chaveiro do macOS, serviço `com.pauloborini.hexa.sparkle.backup`, conta `eddsa-encryption-passphrase`. A senha nunca vai para argumento de processo, terminal ou arquivo temporário.
- A senha da imagem é um item separado. Não alterar a ACL do item `Private key for signing Sparkle updates` para exportar ou verificar o backup.
- Manter o acesso da chave restrito às ferramentas Sparkle já autorizadas no Chaveiro. Não selecionar acesso por todos os aplicativos.
- Recuperar a senha para validação por pipe: `/usr/bin/security find-generic-password -s com.pauloborini.hexa.sparkle.backup -a eddsa-encryption-passphrase -w | SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin .app-work/releases/.venv/bin/python scripts/release/sparkle_keys.py verify --image <imagem-fora-do-repo> --password-file -`.
- A verificação exige `encrypted: YES`, abre o DMG em modo somente leitura e compara a chave interna com uma exportação atual do Chaveiro.
- Para comprovar a recuperação, restaurar a imagem em um Chaveiro isolado e vazio. Conferir a chave pública contra `scripts/release/sparkle_ed_public.txt`, assinar um arquivo de teste com a chave restaurada e validar a assinatura com a chave pública registrada. Guardar somente a evidência sem credenciais.
- Para recuperar uma chave ausente, usar `sparkle_keys.py restore` com a senha do Chaveiro em pipe e `--password-file -`. Não tentar restaurar por cima de uma chave já existente.

## Recibos

- Runbook operacional: `.app-work/releases/RUNBOOK_X.Y.Z.md`.
- Recibo local: `.app-work/releases/RELEASE_X.Y.Z.md`.
- O publisher usa o recibo local em `--notes`. Finalizá-lo com SHA, checksum e notarização antes da publicação. Ele é a evidência interna da release e a fonte das notas públicas dela; não há cópia versionada.
- Histórico anterior ao marco zero de 2026-12-19 (CHANGELOG, recibos versionados e issues): acervo interno em `.app-work/private/legado-issues-changelog-2026-12-19/`; não reimportar para as superfícies ativas.
- Não guardar backups ou recibos de release em `_app-vault/`.
