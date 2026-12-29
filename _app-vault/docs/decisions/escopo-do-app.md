# escopo-do-app

Affects: [app-updates, monitor, uninstaller, cleaner, maintenance-tasks, media-tools, dynamic-island, mixer, keep-awake, keyboard-light, screen-brightness, kill-process, port-manager, screen-capture, dock-display-lock, menu-bar-hiding, window-manager, startup-manager]

### DEC-001 — Escopo fechado em módulos próprios

O hexa contém exatamente: App Updates, Monitor de sistema, Uninstaller, Cleaner + Tarefas de manutenção, Media tools, Dynamic Island, Mixer por app (com a troca da saída e da entrada de som do sistema), Keep Awake, Luz do teclado, Brilho de tela (com perfis de tela), Kill Process + Port Manager, Captura de tela + OCR de tela (com atalhos globais), Dock em uma tela, Ícones da barra de menus, Gerenciador de janelas, Gerenciador de Inicialização e Modo de limpeza.
_Alterado 2026-12-23 — era: escopo sem Modo de limpeza, sem perfis de tela e com troca só da saída de som. Motivo: o operador pediu as três capacidades (DEC-056, DEC-057 e DEC-058)._
_Alterado 2026-12-17 — era: escopo sem Gerenciador de Inicialização. Motivo: o operador incluiu o gerenciador de inicialização (inventário sob demanda de LaunchAgents/LaunchDaemons com liga/desliga reversível dos itens do usuário) no escopo._
_Alterado 2026-11-22 — era: escopo sem Gerenciador de janelas. Motivo: o operador incluiu o módulo de Gerenciador de janelas (posicionamento por atalhos, grid visual e arrasto magnético sob demanda) no escopo._
_Alterado 2026-11-08 — era: escopo sem Dock em uma tela nem Ícones da menu bar. Motivo: o operador confirmou os dois utilitários no escopo._
_Alterado 2026-10-22 — era: Cleaner, sem Tarefas de manutenção. Motivo: o operador criou as Tarefas de manutenção (flush DNS, purge de memória, snapshots locais, Launch Services, Spotlight e limpeza do Homebrew) e confirmou a inclusão no escopo, ao lado do Cleaner._
_Alterado 2026-10-06 — era: escopo fechado em 11 módulos. Motivo: o operador usa captura de tela e OCR (com atalhos) e pediu o módulo._

### DEC-002 — Tudo sob demanda

Painéis e scans só rodam quando abertos ou pedidos: sem polling em fundo, sem timers automáticos, sem alertas em fundo.

Exceção explícita para a Dynamic Island habilitada pelo usuário: as atividades compactas configuradas podem manter observadores, leituras e cadências próprias de acessórios, calendário, downloads, música/equalizador, inclusive os avisos dessas atividades. A infraestrutura de apresentação pode medir a barra e acompanhar Mission Control. A tela bloqueada só mantém atividades escolhidas para ela; tarefas iniciadas explicitamente, como timer, watch e conversão de arquivos, conservam seu ciclo de vida. Desativar a ilha encerra seus consumidores. A exceção não autoriza leitura geral de CPU, GPU, temperaturas, RPM ou rede com o painel fechado, nem scans de updates ou Cleaner em fundo.
_Alterado 2026-10-07 — era: proibição de polling, timers automáticos e alertas em fundo sem exceção para a ilha compacta. Motivo: o operador autorizou preservar as atividades compactas na preparação do smoke._
_Alterado 2026-10-08 — era: a infraestrutura de apresentação também agendava as visitas configuradas do mascote. Motivo: o Companheiro foi removido do app por decisão do operador._
_Alterado 2026-10-08 — era: as atividades compactas podiam manter observadores e avisos de agentes de IA. Motivo: o operador removeu o monitoramento de agentes de IA do app._

Exceção explícita para o FanControl autorizado pelo operador em 2026-10-07: sessão manual ou curva iniciada pelo usuário pode manter heartbeat e leituras necessárias à segurança e ao controle com o painel fechado. Recuperação de controle abandonado pode reativar o helper e repetir a devolução ao firmware até confirmação. Sem sessão ou recuperação, não há polling; telemetria de apresentação fica vinculada ao painel aberto ou à menu bar opt-in. Retomar após início/repouso exige opção explícita do usuário.
_Alterado 2026-10-07 — era: sem exceção nominada para o FanControl. Motivo: operador liberou o FanControl na preparação do smoke, incluindo sessão ativa e recuperação._

Exceção explícita para o Mixer habilitado: a observação de dispositivos e processos de áudio (CoreAudio, event-driven, sem polling) permanece ativa com painel fechado para re-aplicar volumes guardados. Enquanto um app com volume ajustado estiver tocando, uma conferência a cada 1,5 s verifica se o áudio dele travou (caso típico depois do sono) e o reconstrói; ela para quando todos os apps ajustados ficam em silêncio. Desativar o módulo encerra os observadores e a conferência.
_Alterado 2026-10-22 — era: observação event-driven, sem polling nem timer. Motivo: a auditoria fina (ISSUE-302) encontrou a conferência de áudio travado; o operador decidiu nomeá-la na exceção._
_Alterado 2026-10-09 — era: sem exceção nominada para o Mixer. Motivo: auditoria técnica apontou os listeners permanentes do AppVolumeMixer; operador registrou a isenção (ISSUE-060)._

Exceção explícita para o agendamento do Cleaner habilitado pelo operador: com frequência configurada explicitamente (padrão "off"), o CleanerScheduler mantém o timer do agendamento, executa scan e limpeza selecionada no máximo uma vez por dia e pode avisar em fundo, apenas com uma superfície do hexa visível. Sem agendamento configurado, nada roda.
_Alterado 2026-10-11 — era: sem exceção nominada para o agendamento do Cleaner. Motivo: a regra de engenharia (`project-rules/rules/on-demand-architecture.md`) já normatiza o scheduler com opt-in explícito; operador registrou a isenção._

Exceção explícita para o OCR da tela instalado: o hexa prepara o modelo de reconhecimento de texto do macOS com uma única leitura de uma imagem mínima ao abrir o app e sempre que o usuário ativa o OCR. É uma preparação pontual, sem repetição, timer ou observação; com o OCR desativado, nada roda.
_Alterado 2026-12-02 — era: sem exceção nominada para o OCR da tela. Motivo: o macOS compila o modelo na primeira leitura de cada build (20 a 110 s) e bloqueia o OCR nesse intervalo; o operador autorizou preparar na abertura e na ativação (ISSUE-068)._

### DEC-003 — Menu bar configurável

O usuário escolhe o que ocupa a menu bar: leituras de monitor (temperaturas e uso, limitadas ao escopo do DEC-001) ou o ícone do app. Leituras na menu bar são opt-in e a única amostragem geral de monitor em fundo permitida. As atividades compactas da Dynamic Island seguem a exceção delimitada em DEC-002. Ajuste do operador à proposta original de "ícone único".
_Alterado 2026-11-07 — era: limitadas ao escopo dos 12 módulos. Motivo: a contagem deixou de ser repetida em texto publicado e o escopo aponta para o DEC-001 (DEC-040)._
_Alterado 2026-10-07 — era: leituras na menu bar como única amostragem em fundo permitida. Motivo: reconciliar a exceção da ilha compacta autorizada em DEC-002, mantendo restrita a amostragem geral de monitor._
_Alterado 2026-10-06 — era: leituras limitadas ao escopo dos 11 módulos. Motivo: DEC-001 passou a 12 módulos (captura de tela + OCR) em 2026-10-06._

### DEC-004 — Homebrew por baixo

Atualização de apps e CLIs usa a CLI do brew (casks + fórmulas), com execução de processo limitada e ambiente controlado. Sem brew instalado, as seções de pacote simplesmente não aparecem.

### DEC-005 — Sem telemetria

Local-first, sem conta, sem análise e sem rastreamento.

### DEC-012 — Auto-update do próprio app

O Hexa oferece atualização do próprio app pela interface. A busca acontece somente quando o usuário solicita “Verificar atualizações”; se houver uma versão nova, o usuário confirma a instalação. Não há busca em segundo plano, instalação sem confirmação nem busca de versões beta. A distribuição por DMG e a substituição manual continuam disponíveis.
_Alterado 2026-10-11 — era: auto-update in-app consumindo feed de releases do repositório. Motivo: operador determinou simplificação do fluxo para distribuição direta e manual via DMG pelo usuário._
_Alterado 2026-11-10 — era: somente distribuição manual por DMG, sem auto-update in-app nem busca automatizada. Motivo: operador aprovou o updater in-app com busca iniciada pelo usuário e confirmação antes de instalar, mantendo o comportamento sob demanda._

### DEC-013 — Brilho sem XDR e sem dimming de tampa

O módulo de brilho cobre DDC onde suportado, "Escurecimento extra" por software e fallback por software. Fora do escopo: brilho acima do máximo (headroom HDR/XDR) e dimming da tela integrada com a tampa fechada. No Keep Awake com tampa fechada, a tela segue no brilho atual, sem escurecer.

"Escurecimento extra" é uma escolha única por monitor externo e conexão, igual para monitor que responde ou não à leitura DDC. Desligado, o controle ajusta o brilho do monitor. Ligado, o monitor fica no nível em que estava e o controle ajusta só a imagem. Os dois níveis ficam salvos separadamente: desligar volta ao nível do monitor; religar volta ao último escurecimento, com mínimo visível de 10%. Ao aplicar perfis, o mínimo também é 10%. Ao reconectar o monitor, o escurecimento extra volta com no mínimo 20%, mesmo quando a conexão DDC é reconhecida depois da tela.
_Alterado 2026-12-27 — era: mínimo de 10% também na reconexão. Motivo: manter a tela legível ao reconectar o monitor._
_Alterado 2026-12-23 — era: dimming por software abaixo do mínimo, em dois modos conforme a resposta do monitor ("Escurecer a imagem" e "Escurecimento extra" na faixa inferior do mesmo controle), sem nível salvo. Motivo: operador aprovou modo único com níveis separados e acesso pela central de comando._

### DEC-014 — Janela e tela unificadas por módulo

O hexa opera em janela única com sidebar unificada. Cada módulo reúne a utilização/operação e suas respectivas configurações na mesma tela de forma integrada: no cabeçalho do módulo, a alternância Operação/Ajustes troca a visão dentro da própria tela, sem janela nem sidebar separadas. A menu bar configurável (DEC-003) e a barra de atalhos do notch (DEC-008) são configuradas diretamente no contexto dos seus respectivos módulos ou nas opções gerais.
_Alterado 2026-10-14 — era: sem separação entre modos de funcionalidades e ajustes. Motivo: operador confirmou manter a alternância Operação/Ajustes no cabeçalho do módulo (plano semantica-segmentos-densidade-ui, ARCH-02)._
_Alterado 2026-10-10 — era: as configurações viviam em janela própria, com a infraestrutura compartilhada de settings e páginas dos 12 módulos. Motivo: unificação de janela e sidebar únicas com uso e configuração integrados na mesma tela por módulo._
_Alterado 2026-10-06 — era: páginas apenas dos 11 módulos. Motivo: DEC-001 passou a 12 módulos (captura de tela + OCR) em 2026-10-06._

### DEC-016 — Idiomas do app

O hexa se localiza em 15 idiomas. Textos novos, em qualquer módulo ou superfície, são localizados nos mesmos 15 idiomas.

### DEC-020 — Conversas antigas do Claude Code como categoria manual de limpeza

O Cleaner oferece as conversas antigas do Claude Code, em `~/.claude/projects`, como categoria de limpeza manual. Cada conversa é o par `<projeto>/<uuid>.jsonl` mais a pasta `<projeto>/<uuid>/`, apagados definitivamente na mesma ação. A idade é a última atividade do par. O padrão é 30 dias, com as opções de 7, 14, 30, 60 e 90 dias, ou desligado com zero. Os itens nascem desmarcados, nunca entram no passe automático do agendamento e não são pré-selecionados. Conversas referenciadas pelo app desktop do Claude ficam de fora, para não quebrar a sessão dele. A memória do projeto e qualquer outro arquivo ficam fora da categoria.
_Alterado 2026-12-27 — era: conversa e pasta movidas juntas para a Lixeira. Motivo: excluir diretamente os itens selecionados sem exigir o esvaziamento posterior._

### DEC-060 — Exclusão definitiva no Cleaner

A limpeza manual, incluindo arquivos grandes e modelos locais, exige confirmação explícita da exclusão definitiva sem passar pela Lixeira. A categoria Lixeira continua limitada às entradas revisadas. A limpeza agendada só pode executar após aceite local específico para exclusão definitiva, inclusive em agendamentos anteriores. Sem aceite, o horário é preservado e a execução fica pausada. O Desinstalador mantém seu comportamento.

### DEC-021 — Piso de segurança e sem corte térmico no FanControl

No modo manual, o FanControl mantém um piso de 1200 RPM enquanto alguma leitura térmica válida passar de 50°C, enquanto a amostra não tiver leitura válida ou enquanto o Mac expuser sensores dos núcleos da CPU e a amostra não tiver nenhuma leitura de CPU. O piso fica limitado ao mínimo e ao máximo de RPM informados pelo SMC para cada ventoinha, e só eleva o alvo. Curva e demais modos não mudam.

_Alterado 2026-10-15 — era: No modo manual, o FanControl mantém um piso de 1200 RPM enquanto alguma leitura térmica válida passar de 50°C ou enquanto a amostra não tiver leitura válida. Motivo: em Mac com sensores dos núcleos da CPU, uma amostra sem nenhuma leitura de CPU não ativava o piso. O piso passa a cobrir esse caso._

Com sessão manual ativa, a temperatura é lida em cada tick do watchdog, dentro da exceção do FanControl em DEC-002. Três ticks seguidos sem leitura térmica válida devolvem o controle ao automático, com o motivo de temperatura indisponível.

Com sessão manual ativa, o estado térmico do sistema é avaliado no mesmo tick do watchdog. A partir de `serious` (sério ou crítico), o controle volta ao firmware com motivo térmico visível no painel do Fan Control e fica com o firmware até o usuário reativar o modo manual; não há retorno automático quando o estado normaliza. Não há corte por graus.

_Alterado 2026-10-28 — era: Não há corte térmico por graus nem pelo estado térmico do sistema (`serious` ou `critical`). A proteção contra superaquecimento que resta é a do próprio chip, não medida nesta decisão. Motivo: reativação do corte térmico por estado térmico do sistema (ROADMAP D18, Q-RM-10)._

Decisão do operador em 2026-10-15.

### DEC-022 — Sessão do FanControl exige aviso de sono armado

O FanControl só inicia uma sessão de resfriamento se o aviso de sono do sistema estiver armado. Se o registro falhar, a sessão não começa e nenhuma ventoinha é alterada. Quando há sessão ativa ou recuperação pendente, o aviso de sono devolve as ventoinhas ao automático antes da confirmação ao sistema. O registro existe enquanto houver sessão ou recuperação pendente e é desfeito quando o helper fica ocioso.

Decisão do operador em 2026-10-15.

### DEC-024 — Prévia de captura de tela é opt-in

Ao realizar uma captura de tela, a exibição de prévia pós-captura (seja na Dynamic Island/notch ou no flutuante na tela) é opt-in e vem desativada por padrão. O usuário pode ativar a prévia nos ajustes de Captura de tela e escolher o destino da apresentação: na Dynamic Island (notch) ou na tela (painel flutuante). Com a prévia desativada, a captura é salva ou copiada diretamente conforme a ação configurada, sem abrir janelas flutuantes nem ocupar a Dynamic Island.

Decisão do operador em 2026-10-18.

### DEC-027 — Só Apple Silicon

O hexa roda só em Macs com Apple Silicon. A distribuição gera DMG arm64, sem fatia Intel. Leituras e controles que dependem de hardware (temperaturas, DDC, FanControl) não precisam de caminho para Intel.

Decisão do operador em 2026-10-22.

### DEC-030 — Captura salva por padrão

Numa instalação nova, a ação padrão depois de uma captura é salvar o arquivo na pasta de capturas. Salvar e copiar, copiar e abrir no editor são escolhas do usuário (opt-in) nos ajustes de Captura. Complementa DEC-024: com a prévia desligada, a captura nunca se perde.

Decisão do operador em 2026-10-22.

### DEC-031 — Desinstalar o hexa pelo app

Avançado, no grupo Preferências da barra lateral, oferece "Desinstalar o Hexa completamente", com confirmação. A ação devolve as ventoinhas ao sistema, remove o helper do FanControl, o item de login e a regra `sudoers` da tampa fechada, devolve os atalhos do macOS assumidos, apaga ajustes e caches do hexa e move o app para a Lixeira.

_Alterado 2026-11-09 — era: Ajustes > Avançado oferece "Desinstalar o hexa". Motivo: alinhar ao caminho e ao rótulo reais da janela única._

Decisão do operador em 2026-10-22.

### DEC-033 — Desligar a Captura com anotações abertas

Desinstalar a Captura de tela no hub com um editor aberto e anotações não exportadas mostra o mesmo aviso de descarte do botão de fechar e do encerramento do app. "Cancelar" mantém a Captura instalada e o editor aberto.

Decisão do operador em 2026-10-22.

### DEC-034 — Limite de bateria do Keep Awake ajustável

Os ajustes do Keep Awake oferecem o limite de bateria que encerra a sessão e bloqueia as automações: Nunca, 5%, 10% (padrão) e 20%.

Decisão do operador em 2026-10-22.

### DEC-035 — Liberar DNS completo com senha

"Liberar DNS" limpa o cache do Directory Services e reinicia o cache do `mDNSResponder`. A tarefa pede a senha de administrador pelo próprio macOS, só quando o usuário a executa.

Decisão do operador em 2026-10-22.

### DEC-037 — Primeira execução com tela de boas-vindas própria

Na primeira execução, o hexa mostra uma tela de boas-vindas própria, uma vez só: apresenta o app e os módulos do escopo (DEC-001), agrupados nas linhas que a tela mostra, com o estado real de instalação, guia a concessão das permissões que os módulos marcados exigem, e termina com o app na menu bar. Desligar um módulo na tela tem o mesmo efeito de desligá-lo na central de Ajustes: o módulo é desinstalado do app. Recusar uma permissão não impede a conclusão. A tela é uma superfície de primeira execução, com janela própria, e não altera a janela única com sidebar unificada dos módulos (DEC-014). Ela segue o design system e a paleta próprios (DEC-017), nos 15 idiomas da base (DEC-016), e não traz bloco de novidades: as notas da versão ficam na tela Sobre e no aviso posterior à atualização.
_Alterado 2026-11-07 — era: apresenta o app e os 12 módulos do escopo (DEC-001) com o estado real de instalação. Motivo: a tela agrupa os módulos em linhas e não repete a contagem; o escopo segue no DEC-001 (DEC-040)._

Decisão do operador em 2026-10-28 (Q-RM-40 a Q-RM-47, slice M13).

### DEC-038 — Refazer o onboarding pela tela Sobre

A tela Sobre tem um botão que refaz o onboarding. A reexecução abre o mesmo roteiro com o estado real de instalação de cada módulo: o que já ficou desligado continua desligado e o que foi concedido continua concedido. Não existe onboarding automático, por evento ou por versão.

Decisão do operador em 2026-10-28 (Q-RM-48, slice M13).

### DEC-040 — A contagem de módulos não se repete

O escopo do DEC-001 é a única fonte da quantidade de módulos. Texto do app, documentação, site e material de divulgação nomeiam os módulos ou apontam para o DEC-001, sem repetir o número: acrescentar ou remover um módulo atualiza o DEC-001, não contagens espalhadas. A quantidade de linhas de uma tela também não é dado de produto; a tela descreve o que mostra.

Decisão do operador em 2026-11-07.

### DEC-041 — Fronteira dos ícones ocultos na menu bar

Com "Ícones da barra de menus" ligado, o chevron fica visível e acionável como fronteira: itens de outros apps à esquerda pertencem à seção oculta; itens à direita ficam sempre visíveis. Os itens do próprio macOS (Central de Controle, Tocando Agora, relógio e demais itens do sistema) ficam sempre visíveis, de qualquer lado do chevron. O módulo inicia recolhido. Um clique no chevron revela temporariamente os itens ocultos; outro clique recolhe imediatamente. O prazo de recolhimento é configurável como Instantâneo, 5 segundos (padrão) ou 10 segundos. Em todos os modos, clique fora da menu bar ou Escape recolhe imediatamente. Nos modos de 5 ou 10 segundos, o prazo é máximo desde a última interação na menu bar; clicar na barra reinicia a contagem. Instantâneo não mantém contagem e recolhe ao terminar a interação. Desligar o módulo libera todos os itens. Itens de apps cuja leitura falhou permanecem visíveis para evitar ocultar algo que o usuário não classificou. Um app que inicia com a seção recolhida entra na seção oculta por padrão, mesmo antes de a posição do seu item ser lida; a promoção para a seção visível é manual.

_Alterado 2026-11-09 — era: seção sempre oculta separada, com prazo temporário genérico. Motivo: remover “Sempre invisível” da v1, preservar seus itens na seção oculta comum e oferecer prazos de recolhimento explícitos._

_Alterado 2026-11-09 — era: só os itens à direita do chevron ficavam sempre visíveis, sem exceção para os itens do macOS. Motivo: a restrição do macOS 27 escondia o Tocando Agora da Central de Controle junto com os ícones ocultos (ISSUE-936)._

_Alterado 2026-11-17 — era: itens cuja identidade ou posição não puder ser lida permanecem visíveis, sem cláusula para o app recém-iniciado. Motivo: o operador confirmou que app novo lançado com a seção recolhida nasce oculto por padrão e só passa à seção visível por ação manual._

_Alterado 2026-11-17 — era: clique fora encerrava somente o modo Instantâneo; os modos de 5 ou 10 segundos aguardavam o prazo. Motivo: o operador confirmou o recolhimento por clique fora também nos modos temporizados, com prazo máximo reiniciado pela interação na barra._

Decisão do operador em 2026-11-08.

### DEC-044 — Ciclo de posições com o mesmo atalho

O Gerenciador de janelas oferece quatro colunas de 25% da área útil do monitor. Com a opção de ciclo habilitada, o primeiro toque aplica a posição configurada e os próximos toques no mesmo atalho percorrem as posições da mesma largura, da direita para a esquerda, com retorno à posição mais à direita. O ciclo se aplica a metades laterais, terços, dois terços e colunas de um quarto. A opção começa desligada e, quando ligada, tem prioridade sobre o ciclo de larguras das metades laterais. A grade continua aplicando a posição selecionada diretamente.

Decisão do operador em 2026-11-22.

### DEC-049 — Sobre é a superfície do atualizador do próprio Hexa

A verificação e a instalação de atualizações do próprio Hexa ficam na tela Sobre, com o botão Verificar atualizações, o estado da busca e o download manual da versão mais recente. O módulo App Updates não atualiza o Hexa: ele segue exclusivo de apps de terceiros. A separação evita confundir a atualização do próprio app com a de outros apps.

Decisão do operador em 2026-11-10.

### DEC-050 — Módulo novo não entra sozinho na instalação de quem já usa o Hexa

Um módulo novo não entra sozinho na instalação de quem já usa o Hexa. Atualizar o app não instala módulo novo nem acrescenta itens ao painel e aos Ajustes sem escolha do usuário. A lista de módulos instalados por padrão é fixada por teste e só muda por decisão explícita. O módulo novo é oferecido na central de Recursos e nas notas da versão.

Decisão do operador em 2026-11-25, por delegação ao agente.

### DEC-051 — Backup de ajustes leva só preferências portáveis

A exportação de ajustes grava só preferências que fazem sentido em outro Mac. Não viajam a opção de iniciar com o Mac, as pastas escolhidas, o estado das telas desligadas, a capacidade DDC dos monitores e o ajuste de encaixe no entalhe, que são dados de cada máquina. A importação substitui os ajustes atuais, guarda uma cópia restaurável e devolve ao macOS os atalhos que o Hexa assumiu. Se o arquivo não trouxer configurações da Dynamic Island, as desta máquina são mantidas.

Decisão do operador em 2026-11-25, por delegação ao agente.

### DEC-053 — Relógio expande os ícones ocultos enquanto a Central está aberta

No macOS 27, com "Ícones da barra de menus" ligado e a seção oculta recolhida, um clique no relógio da menu bar abre a Central de Notificações e revela os ícones ocultos, que ficam visíveis enquanto a Central estiver aberta e recolhem quando ela fecha. Se a Central fechar por um clique na menu bar fora do relógio, como num ícone que acabou de aparecer, os ícones continuam visíveis e passam a seguir o prazo de DEC-041. O recolhimento pelo fechamento da Central vale só para a revelação causada pelo clique no relógio: a revelação pelo chevron ou pelo atalho segue o prazo de DEC-041, e fechar a Central não a recolhe. Recolher pelo chevron antes de a Central fechar encerra a revelação, e o fechamento posterior não muda nada. Se a Central não abrir, a seção volta a recolher. O motivo é a restrição de visibilidade do macOS 27: ela bloqueia a Central e não há como abri-la sem liberar os ícones por um momento, então a revelação passa a ser deliberada em vez de um piscar.

Decisão do operador em 2026-12-06.

### DEC-054 — Gerenciador de Inicialização sob demanda

O Gerenciador de Inicialização inventaria, sob demanda e sem polling, os LaunchAgents e LaunchDaemons em `~/Library/LaunchAgents`, `/Library/LaunchAgents` e `/Library/LaunchDaemons`, tratando como órfão apenas o item com dois sinais independentes (todos os executáveis ausentes e nenhum dono vivo) e mantendo os casos indecidíveis explícitos. Itens do usuário podem ser desligados e restaurados com reversão (bootout verificado por `launchctl print` e renomear o plist para `.plist.disabled`, com `bootstrap` ao restaurar); itens de sistema são somente leitura na v1 e os itens de login de outros apps seguem gerenciados em Ajustes do Sistema, pois não há API pública para alterná-los. O módulo é opt-in e não entra sozinho na instalação de quem já usa o Hexa (DEC-050), sob o comportamento sob demanda de DEC-002.

Decisão do operador em 2026-12-17.

### DEC-056 — Perfis de tela são opt-in e guardam só níveis

Um perfil guarda, para cada tela ajustável conectada, o nível do monitor, o nível da imagem e se o escurecimento extra está ligado. São até 4 perfis, criados, editados e excluídos na tela Telas; a edição reúne nome, troca dos níveis salvos e exclusão, e só vale ao salvar. Aplicar um perfil muda só as telas que ele conhece e que estão conectadas; as outras ficam como estão, e nenhum perfil liga, desliga ou reposiciona telas. Um nível de imagem abaixo do piso de escurecimento sobe até ele, para que um perfil nunca deixe a tela ilegível. Enquanto um perfil é aplicado, os controles de brilho ficam bloqueados e mostram carregamento. Perfis na central de comando e atalhos por perfil nascem desligados. Os perfis pertencem às telas de uma mesa e não viajam no backup de ajustes (DEC-051). Nada roda entre um clique e outro (DEC-002).

Decisão do operador em 2026-12-23.

### DEC-057 — Bloco de som na central de comando

A central de comando pode mostrar um bloco próprio de som, com volume geral, mudo, saída e entrada do sistema. O bloco nasce desligado e pertence ao Mixer. A saída e a entrada são menus, e o usuário escolhe quais dispositivos aparecem neles; o dispositivo em uso aparece sempre. Sem nenhum escolhido, ou com todos desconectados, os menus listam todos. A saída e a entrada são sempre trocadas em separado: o Hexa nunca muda a entrada por causa de uma troca de saída, porque o microfone de um fone Bluetooth piora o som do próprio fone. O Hexa só escolhe a entrada e nunca lê o áudio dela, por isso não pede acesso ao microfone.

Decisão do operador em 2026-12-23.

### DEC-058 — Modo de limpeza sempre tem saída

O Modo de limpeza bloqueia teclado, trackpad e mouse e deixa todas as telas pretas, com a instrução de saída visível, para o usuário limpar o Mac sem acionar nada. O módulo é opt-in (DEC-050) e exige Acessibilidade. A sessão só começa por ação do usuário e só escurece as telas depois que o bloqueio foi confirmado; se ele falhar, ou se um campo de senha protegido impedir a leitura do teclado, nada muda e o app explica o motivo. A sessão termina ao segurar Esc e Return por 3 segundos, sozinha depois de 3 minutos, ou quando o Mac repousa, bloqueia a tela, troca de usuário, perde a permissão ou o módulo é desinstalado. O botão de ligar e o Touch ID não podem ser bloqueados por um app, e a tela do módulo diz isso. O bloqueio, as janelas e os prazos só existem durante a sessão (DEC-002).

Decisão do operador em 2026-12-23.

### DEC-059 — Um nome só para cada coisa

Estes nomes são únicos e valem no app e nos guias: **Central de comando** é a janela que abre no ícone da barra de menus; **Painel da ilha** é o painel dentro da Dynamic Island; **Limpeza** é o módulo que remove arquivos, e **Modo de limpeza** é o bloqueio da entrada para limpar o Mac; **Ajustes** são as opções do Hexa; **Recursos** é a página que ativa e desativa módulos ("Features" em inglês); **Energia e tela** é o grupo de Manter acordado e Telas. Em português se escreve "barra de menus" e "a Dynamic Island". Texto novo usa esses nomes, com o equivalente já adotado em cada idioma.

Decisão do operador em 2026-12-23.

### DEC-061 — Atividades de Manutenção

A janela do hexa mostra Atividades no canto superior direito enquanto houver operações de Manutenção em andamento, aguardando ação ou com resultados recentes. As operações iniciadas pelo usuário continuam ao trocar de tela ou de modo. Cada item leva à operação ou ao resultado correspondente. A central oferece cancelamento onde o serviço permite, mantém a última execução de cada ação na sessão e permite dispensar resultados. O agendamento da Limpeza conserva as condições de visibilidade da DEC-002.

### DEC-062 — Continuidade de operações sob demanda

O teste de velocidade solicitado em Rede continua ao mudar de painel, com cancelamento explícito e encerramento ao desativar o módulo. A medição usa as transferências do próprio teste. A amostragem de tráfego do Monitor continua vinculada à visibilidade. Mídia conserva a seleção e o destino na sessão e permite voltar à exportação em curso. O Gerenciador de Inicialização conserva o inventário ao navegar e oferece nova varredura sob demanda.

### DEC-063 — Atividades de Mídia, Rede e Inicialização

A central acompanha a conversão de mídia e a extração de texto, com entradas independentes para a janela e a Dynamic Island. A retomada abre a ferramenta original ou a sessão de Arquivos da ilha. O teste de velocidade informa a etapa e volta à aba Rede. O Gerenciador de Inicialização publica a varredura solicitada e as mudanças confirmadas de itens do usuário. A central mostra progresso numérico quando medido e permite cancelar conversões e o teste de velocidade. A retomada não repete a operação.

### DEC-064 — Reinício de aplicativos e ejeção de discos

A Central de Atividades acompanha o reinício solicitado em Processos desde a espera pelo fechamento do aplicativo até a reabertura, falha ou expiração do prazo de 120 segundos. Um novo pedido substitui a espera anterior e registra seu cancelamento. A ejeção individual ou em lote apresenta o resultado por disco físico, inclusive depois que o volume sai da lista. A retomada abre Processos ou Discos e mostra os resultados da operação sem repeti-la. A desativação de um módulo preserva o acesso às atividades em curso e aos controles ainda disponíveis.
