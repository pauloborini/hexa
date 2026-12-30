# Githooks

Hooks locais do hexa (`git config core.hooksPath .githooks`, instalado por
`./scripts/install-git-hooks.sh`).

Estágios por chamador: `scripts/gate-manifest.json`, executados por
`scripts/run-gate.mjs --caller=<id>`. O shell do hook só resolve entradas do
Git (index, stdin do push) e repassa o exit do runner.

## pre-commit

`node scripts/run-gate.mjs --caller=pre-commit [--paths=<recorte>]`

1. `secret-scan` — linhas adicionadas do diff staged. Respeita `HEXA_GATE_PATHS`.

Commit local em segundos. Build e testes seguem a validação de escopo fechado
(`project-rules/rules/operational_rules.md`).

## pre-push

`node scripts/run-gate.mjs --caller=pre-push --from=<local_sha> --base=<remote_sha>`

1. `diff-check` — `git diff --check` no range do push (sem executar suíte).

## Allowlist (`secret-scan-allowlist.json`)

```json
[
  {
    "path": "caminho/relativo",
    "valueHash": "sha256 hex do valor casado (64 chars)",
    "motivo": "justificativa específica"
  }
]
```

`motivo` vazio invalida a allowlist. O scan imprime o prefixo do sha256 do valor
recusado.