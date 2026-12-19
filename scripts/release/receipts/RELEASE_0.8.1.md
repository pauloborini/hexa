# Hexa 0.8.1

## O que há de novo

### Limpador
- Os ajustes agora têm um botão Adicionar itens na lista de ignorados: escolha arquivos ou pastas no seletor e eles ficam fora das próximas varreduras.
- Os caches de sessão da conta Apple (akd, appleaccountd e amsaccountsd) não são mais oferecidos na limpeza, porque removê-los podia desconectar suas contas do Xcode.
- A tela de ajustes do Limpador passou a usar o indicador de rolagem padrão, na borda da tela.

### Interface
- Os painéis de ferramentas e os rodapés de resultados agora usam padding horizontal consistente.

## Notas públicas

### pt-BR

O Hexa 0.8.1 corrige a limpeza para nunca mais apagar os caches de sessão da conta Apple, cuja remoção podia desconectar as contas do Xcode. A lista de ignorados nas configurações ganhou o botão Adicionar itens por seletor de arquivos, a rolagem da tela de ajustes foi alinhada ao indicador padrão e os painéis de ferramentas tiveram o padding horizontal padronizado.

### en-US

Hexa 0.8.1 fixes the Cleaner so it never removes the Apple account session caches again, whose removal could sign you out of your Xcode accounts. The ignore list in settings gained an Add items button with a file chooser, the settings screen scroll now uses the standard edge indicator, and tool panels got consistent horizontal padding.

## Artefato

- `hexa-0.8.1-arm64.dmg`, build 10, commit 9e284a8 (`main`), Developer ID TL39VUL8DC, notarizado e grampeado.
- SHA-256 do DMG: `4aaa2877439f2fad43b665cb9852186c2577eb9ee842ffe0bb8bff93ecd0a613`
- Appcast: `.app-work/releases/0.8.1/feed/appcast.xml` (`sparkle:version` 10, `shortVersionString` 0.8.1), assinado com EdDSA a partir do DMG final.
- Pasta de produtos: `.app-work/releases/release-products-0.8.1-9e284a8` (`build.json`: sha 9e284a8793a2bf5693f3b47faf7125ee88bf0092, `dirty: false`).
