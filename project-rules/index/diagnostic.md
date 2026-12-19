# INDEX: DIAGNOSTIC

Investigação e correção de bug: o critério é o que reproduz o defeito e o que prova a correção.

## Required

1. `project-rules/rules/operational_rules.md` — gates de build/teste de cada mudança

## On trigger

- `on-demand-architecture.md`: diagnóstico não autoriza polling em fundo para "observar melhor".
- `index/shared.md`: quando o defeito atravessa Core, Support ou plumbing.
- Registro: só acompanhamento independente (defeito em versão distribuída, relato que precise de investigação, preexistente fora do escopo, pendência que sobrevive à entrega ou risco crítico) entra em `.app-work/issues/` (`ISSUE-NNN`); correção da própria entrega se resolve na tarefa, sem issue nem nota pública.

Load every triggered rule before the first edit, in batches of up to two.
