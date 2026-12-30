# Manutenção da documentação

Procedimento para saber se a documentação versionada está atualizada, o que mudou desde a última revisão e como atualizar sem gerar drift. A fonte da data é o Git: nenhum documento carrega campo manual de atualização, porque campo manual fica velho (o `updated:` que o INDEX carregava já provou isso: commit em 2026-12-02, campo dizendo 2026-11-25).

---

## 1. Natureza de cada documento

Nem todo `.md` versionado pede o mesmo tratamento:

- **Vivos**: descrevem o estado vigente do app, do repositório ou das regras. Frescor importa. São eles: `README.md`, `AGENTS.md`, `_app-vault/INDEX.md`, `_app-vault/docs/guides/*`, `_app-vault/docs/decisions/*`, `_app-vault/specs/design-system.md`, `project-rules/**`, `scripts/release/BUILD_AND_RELEASE.md`, `Sources/Hexa/Resources/Icons/PROVENANCE.md`.
- **Registros**: escritos no evento e nunca revisados depois. `CHANGELOG.md` (um bloco por versão, consolidado na preparação da release; o histórico anterior ao marco zero de 2026-12-19 está no acervo interno e não volta ao arquivo ativo). Recibo de release é interno (`.app-work/releases/RELEASE_X.Y.Z.md`), sem cópia versionada. A data é o próprio conteúdo.
- **Templates**: `scripts/release/fixtures/RECORD_template.md`. Estático por natureza.
- **Processo**: `.app-work/` inteiro fica fora do Git e fora deste procedimento.

Detalhe por natureza viva:

- `docs/decisions/*` são a **fonte** das decisões de produto. Não se auditam contra o código: elas se alteram pelo fluxo de DEC (cláusula nova `max+1` ou nota `_Alterado_` na existente). Ficam "velhas" só se o código contrariar uma decisão vigente sem a decisão ter mudado, o que é defeito de processo, não de doc.
- `project-rules/**` e `AGENTS.md` são normas de engenharia: mudam quando a **norma** muda (como o preparo do OCR entrou em `on-demand-architecture.md`), não a cada feature.

## 2. Como medir a última atualização

```bash
scripts/docs-freshness.sh                  # tabela: documento, última atualização, commits posteriores
scripts/docs-freshness.sh --since AAAA-MM-DD   # commits do repositório desde uma data de corte
```

- **Última atualização** = data do último commit que tocou o arquivo. É a marca oficial; não existe outra.
- **Commits posteriores** = commits que o repositório ganhou depois daquele commit (`git rev-list --count <hash>..HEAD`). É triagem, não veredito: a maioria dos commits não toca documentação. O relatório existe para priorizar a revisão, não para provar erro.
- **Modificado sem commit**: o relatório marca arquivo alterado no working tree ainda não commitado.

## 3. Quando revisar (gatilho)

Revisão acontece por **área tocada**, não por calendário nem por contagem de commits:

- Mudança que altera comportamento, decisão, módulo, permissão, fluxo de build/release ou tokens visuais obriga a revisar os docs vivos que descrevem aquela área.
- Mapa rápido: módulo ou feature -> `guides/modules.md` e `README.md`; permissão do macOS -> `guides/permissions.md`; DEC-002, ciclo de vida, arquitetura -> `guides/architecture.md`; build, assinatura, release -> `guides/building.md`, `BUILD_AND_RELEASE.md` e `operational_rules.md`; tokens e primitives -> `specs/design-system.md` e `rules/design-system.md`; decisão de produto -> o arquivo da DEC em `docs/decisions/`.
- Auditoria ampla (como a de 2026-12-13) roda o script e revisa cada vivo com commits posteriores relevantes.

## 4. Como revisar sem drift

O critério é **divergência factual**, não completude:

- **Está errado (corrigir)**: o doc afirma algo que não é mais verdade (ex.: lista 5 exceções do DEC-002 e existem 6); omite uma feature ou módulo inteiro do escopo; aponta para API, alvo ou fluxo que mudou.
- **Está incompleto mas não errado (não tocar)**: o doc não menciona cada detalhe novo de uma feature já descrita; a tabela do README resume sem listar tudo. Guias descrevem o essencial, não o changelog.
- Procedimento: abra o diff dos commits posteriores à última atualização do doc (`git log --since=<data>` ou `git log <hash>..HEAD`, com o hash do último commit do arquivo; `git log -p -- <arquivo>` mostra o histórico do próprio doc), confronte cada afirmação do doc com a fonte vigente (DEC, CHANGELOG da versão, código) e corrija só o que diverge. Estilo, ordem e extensão fora do ponto divergente ficam como estão.
- Nenhuma data é escrita no documento: o commit da correção já marca a nova atualização.

## 5. O que não fazer

- Não criar campo `updated:` nem linha "última revisão" em documento: duplica o Git e fica velho.
- Não revisar doc porque "faz tempo": revise porque uma mudança o tornou errado.
- Não atualizar CHANGELOG ou templates retroativamente. O marco zero de 2026-12-19 arquivou o histórico sem editá-lo e reiniciou o arquivo ativo; isso não autoriza reescrever o passado.
- Não expandir um guia com o conteúdo de cada release: isso é trabalho do CHANGELOG.
- Não tratar o relatório do script como prova de desatualização.
