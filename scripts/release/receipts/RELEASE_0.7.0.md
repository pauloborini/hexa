# Hexa 0.7.0

## O que há de novo

### App Updates
- Versões beta, alpha e release candidate agora seguem a ordem certa: a versão final é oferecida sobre as betas, e uma beta nunca é oferecida sobre a versão final.
- Versões com código de commit ou marcação de build não mostram mais atualizações que não existem.
- Apps cuja versão não pode ser conferida com segurança, como duas cópias do mesmo app, agora aparecem como não verificados, em vez de mostrar uma resposta errada.

### Cleaner
- Caches e logs de plug-ins e drivers de áudio instalados não são mais oferecidos como lixo.
- O DerivedData do Xcode começa desmarcado enquanto o Xcode estiver aberto.

### Monitor
- A pressão de memória agora mostra a porcentagem de memória livre ao lado do nível, por exemplo "Normal · 42%".
- A potência da bateria em Macs com Apple silicon é lida direto da bateria, com um valor mais preciso.

### Ajustes
- O arquivo de ajustes exportado só pode ser lido pela sua conta de usuário.

## Notas públicas

### pt-BR

O Hexa 0.7.0 deixa o App Updates mais confiável: versões beta seguem a ordem certa, códigos de commit não geram atualizações falsas e apps sem resposta segura aparecem como não verificados. O Cleaner deixa de oferecer caches de plug-ins de áudio instalados, o Monitor mostra a porcentagem de memória livre e lê a bateria com mais precisão, e o backup de ajustes exportado fica privado.

### en-US

Hexa 0.7.0 makes App Updates more reliable: beta versions follow the right order, commit codes no longer create false updates, and apps without a reliable answer show as not checked. The Cleaner stops offering caches of installed audio plug-ins, the Monitor shows the free memory percentage and reads the battery more accurately, and the exported settings backup is private.

## Artefato

- `hexa-0.7.0-arm64.dmg`, build 8, commit dfe88b2 (`main`), Developer ID TL39VUL8DC, notarizado e grampeado.
- SHA-256 do DMG: `514a338e6dd66fbe145f1536824d157c1424a4e3dad43f9688526e1ab3cf99be`
- Appcast: `.app-work/releases/0.7.0/feed/appcast.xml` (`sparkle:version` 8, `shortVersionString` 0.7.0), assinado com EdDSA a partir do DMG final.
- Pasta de produtos: `.app-work/releases/release-products-0.7.0-dfe88b2` (`build.json`: sha dfe88b2, `dirty: false`).
