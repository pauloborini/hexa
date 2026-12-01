# Release v0.5.0 - 2026-12-01

## Metadados

- Versão: 0.5.0 (build 5)
- Tag: v0.5.0, anotada no SHA final de main e publicada
- Branch de release: release/v0.5.0
- SHA-base da release: 4dc641e646de69ed7054135f878fbe0b1babe027 (develop após a PR #21)
- SHA final em main: c6e933344829f089b7d218ad807e737638b41670
- Plataforma: macOS 14 ou posterior, arm64
- GitHub Release: https://github.com/pauloborini/hexa/releases/tag/v0.5.0, publicada
- Feed Sparkle: https://github.com/pauloborini/hexa/releases/latest/download/appcast.xml, HTTP 200 com enclosure versionado e assinatura EdDSA
- Homebrew Cask: 0.5.0 com sha256 do DMG publicado
- DMG: hexa-0.5.0-arm64.dmg, gerado, assinado e notarizado
- SHA-256 do DMG: 984c9b5c665c9115c1cb8b02ccda1c1720f46882ed1b3ce028497f528ed41c0c
- Notarização do app e do DMG: aceita pela Apple, staple validado
- Smoke arm64 R1-R3: aprovado em máquina arm64 macOS 27.2, registro validado por smoke_record.py
- Backup EdDSA: verificado com a chave do Chaveiro antes da publicação

## O que há de novo

- Cleaner com histórico de operações, lista de ignorados, filtros em Arquivos Grandes, mapa de espaço com exploração sob demanda e revisão de modelos locais antes da remoção.
- Tarefas de manutenção com última execução, resultado medido e selos de administrador e longa duração.
- Desinstalação com motivo por sobra, motivo das falhas e histórico recente.

## Estado da release

- PR #21 integrou pre-0.5 em develop (merge commit 4dc641e), com bypass administrativo autorizado pelo proprietário.
- PR #22 integrou release/v0.5.0 em main (merge commit c6e9333), com bypass administrativo autorizado pelo proprietário.
- Gates no SHA c6e9333: check-secrets, swift build, swift test com 801 testes e zero falhas, ./build.sh --release.
- Notarização e staple aprovados; appcast EdDSA gerado a partir do DMG final.
- Smoke R2 e R3 executados pelo operador na máquina de smoke, com registros em .app-work/smoke/0.5.0.
- Issue conhecida: ISSUE-037 (botões de Sobre e da barra lateral sem nome de acessibilidade), herdada da 0.4.0 e aberta.
