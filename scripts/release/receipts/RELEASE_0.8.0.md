# Hexa 0.8.0

## O que há de novo

### Gerenciador de Inicialização
- Um novo Gerenciador de Inicialização lista os LaunchAgents e LaunchDaemons deste Mac quando você executa uma varredura.
- Você pode filtrar itens por nome ou rótulo e por escopo (Todos, Usuário, Sistema, Órfãos, Desativados) e ver se cada item está em execução, carregado ou não carregado.
- Os seus itens podem ser desligados e religados: desligar interrompe o item e renomeia o plist dele para .disabled. Nada é apagado, e restaurar devolve o nome original.
- Itens cujo app não existe mais são marcados como Órfão. Quando o Hexa não tem certeza, o item é marcado como Indecidível ou Protegido e não é tratado como removível.
- Itens de início de outros apps continuam nos Ajustes do Sistema. O Hexa não liga nem desliga esses itens aqui.

## Notas públicas

### pt-BR

O Hexa 0.8.0 traz o Gerenciador de Inicialização: uma varredura sob demanda lista os LaunchAgents e LaunchDaemons do Mac, mostra o estado de cada item e permite desligar e restaurar os seus itens sem apagar nada. Itens órfãos são marcados, e o que não dá para confirmar fica como indecidível ou protegido.

### en-US

Hexa 0.8.0 adds the Startup Manager: an on-demand scan lists the LaunchAgents and LaunchDaemons on this Mac, shows the state of each item, and lets you turn your own items off and back on without deleting anything. Orphan items are marked, and anything that cannot be verified stays undecidable or protected.

## Artefato

- `hexa-0.8.0-arm64.dmg`, build 9, commit 258c9df (`main`), Developer ID TL39VUL8DC, notarizado e grampeado.
- SHA-256 do DMG: `7171a9b308257e14c799771c5f8f63b13263154d0acfc289d2d34c08079f9de7`
- Appcast: `.app-work/releases/0.8.0/feed/appcast.xml` (`sparkle:version` 9, `shortVersionString` 0.8.0), assinado com EdDSA a partir do DMG final.
- Pasta de produtos: `.app-work/releases/release-products-0.8.0-258c9df` (`build.json`: sha 258c9df, `dirty: false`).
