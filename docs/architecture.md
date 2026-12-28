# Arquitetura

Jullia.md é um pacote Swift com um executável (`Jullia`) e um módulo de suporte (`JulliaCore`). A persistência usa SQLite do macOS; a única dependência direta externa é `swift-markdown`.

## Do arquivo à tela

1. `JulliaApp` executa a migração legada e injeta `AppModel` e `AppSettings` na janela.
2. `AppModel` mantém as pastas, os arquivos recentes, as abas e os contadores da sidebar. `Workspace` guarda as abas (`DocumentTab`) e os painéis que as mostram; um arquivo fica em no máximo uma aba, e uma aba em no máximo um painel. O documento da aba só é criado quando ela aparece. `AppModel.document` é o documento do painel focado. A sessão (abas, prévia, painéis, layout) é salva em UserDefaults como JSON. `FileTree` monta, ordena e busca na árvore. `FileBrowser` guarda a navegação da sidebar: a pasta mostrada, as subpastas abertas e a ordenação. A pasta mostrada é uma subárvore de uma raiz já varrida; fora das raízes, `AppModel` varre a pasta sozinha, até quatro níveis, e a observa.
3. `DocumentModel` lê o arquivo e chama `MarkdownRenderer` com tema, tamanho de fonte e diretório-base para links e imagens.
4. O parser produz a árvore Markdown; o renderer a converte em `NSAttributedString`. `TextBlocks` desenha blocos de código, citações e separadores.
5. `DocumentTextView` integra um `NSTextView` de TextKit 1 ao SwiftUI. O texto é selecionável e não editável. Destaques e sublinhados usam atributos temporários do layout, separados do texto renderizado.

O texto produzido pelo renderer deve ser o mesmo em todos os temas e tamanhos de fonte. As âncoras dependem dessa propriedade; há testes para protegê-la.

## PDF

`DocumentModel` distingue PDF de Markdown antes de ler o conteúdo. PDFs usam `PDFDocument` e `PDFTextIndex`; `PDFReader` integra `AnnotatedPDFView` à coluna de leitura. Não há conversão de PDF em Markdown.

`PDFTextIndex` reúne o texto das páginas em coordenadas UTF-16 e traduz as seleções do PDFKit para âncoras. Cada `PDFAnchorFragment` guarda índice da página e uma âncora local com texto, offsets e contexto. Isso preserva seleções entre páginas e seleções descontínuas. Ao recarregar, todas as partes precisam ser reencontradas; uma seleção parcialmente perdida torna-se órfã.

A seleção nativa alimenta as mesmas ações e a mesma sidebar usadas no Markdown. Destaques e sublinhados são `PDFAnnotation` temporários, removidos quando a view é desmontada. Somente objetos criados pelo Jullia são removidos; o app nunca escreve o `PDFDocument` no disco.

Nos temas escuros, `PDFPaperOverlay` recolore por cima as páginas na tela, com um `backgroundFilters` numa view só, ao lado da clip view do PDFKit e fora do zoom: dentro dela, o filtro lê a página no tamanho sem zoom e o texto borra, tanto mais quanto maior o zoom. Uma máscara deixa o filtro passar só nas páginas e acompanha cada scroll e zoom no mesmo quadro. As páginas na tela vêm da geometria, porque `visiblePages` atrasa em relação ao scroll e deixaria a página seguinte branca. O filtro fica acima do que o PDFKit pinta porque seleção e destaques vêm depois de `PDFPage.draw(with:to:)`, em multiply, e sumiriam numa página já escura; assim eles mudam de cor junto com ela, e o `PDFDocument` segue intacto para imprimir. Enquanto o papel escuro está ligado, as marcações usam as cores do Snow, feitas para uma página clara, e a sombra da página sai. `PDFRecolor` faz a conta em OKLab: branco vira o papel, preto vira a tinta, a matiz fica, o croma é limitado e os tons médios sobem, senão o vermelho afundaria no papel. A tabela de cor tem 17 pontos: 33 davam a mesma cor com um terço a menos de quadros por segundo. Sem o espaço de cor nomeado, o papel sai cinza. `PDFPageSurvey` decide por página: lê a página em tamanho pequeno, deixa como está a que já é escura ou tomada por imagens, e acha as imagens no conteúdo da página, com `CGPDFScanner`. Uma imagem clara e chapada, como um screenshot de tabela, escurece com a página; as outras abrem um furo na máscara. Ligar, desligar e trocar de tom mudam o filtro do overlay, sem animação: o Core Animation não anima `backgroundFilters`. As miniaturas usam o mesmo filtro e o mesmo exame, com Core Image. A prévia de `PDFToneSection` desenha uma amostra com `PDFRecolor.map`, e a aba Aparência tem altura fixa e rola, porque suas seções passam da altura de um notebook.

O esquema SQLite v2 acrescenta a coluna opcional `pdf_anchor` às tabelas de destaques e comentários. A migração é aditiva e transacional, e preserva registros Markdown; os metadados PDF são JSON. A senha de PDFs protegidos é usada apenas para desbloquear o documento em memória. OCR e exportação de anotações não fazem parte desta implementação.

## Sumário

O renderer marca o texto de cada título com o atributo `MarkdownRenderer.headingLevel`; `MarkdownRenderer.headings` os lê de volta com nível e posição, sem mudar o texto, então as âncoras não são afetadas. `DocumentModel.outline` reúne esses títulos, ou o índice (`outlineRoot`) do PDF percorrido em profundidade, cada item com o destino da página. Um título vai ao alto do texto por um `ScrollRequest` com `atTop`; uma página vai ao PDF por `PDFPageRequest`, com token, que um leitor recriado não repete. `OutlineSidebar` é a terceira aba do inspector; as miniaturas são desenhadas por `PDFPage.thumbnail` quando entram na grade preguiçosa. O PDFKit não grava um índice montado em memória; os testes geram o PDF com índice pelo Core Graphics (`CGPDFContextSetOutline`).

## Busca

Os comandos de busca (`FindAction`) vão ao documento do painel focado. No Markdown, `DocumentModel.findRequest` leva cada comando, com um token, ao `NSTextView`, que o executa com `performTextFinderAction` na barra de busca do AppKit; um leitor recriado não repete o último comando. A busca incremental fica desligada: com ela, Return e ⌘G não moviam a seleção, e destacar ou comentar um resultado depende dela. O PDFKit não tem barra de busca; `PDFFind` guarda o termo, os resultados de `PDFDocument.findString` sem distinção de maiúsculas e acentos e o resultado atual, e é reapontado para o novo `PDFDocument` a cada recarga. `AnnotatedPDFView` marca os resultados com `highlightedSelections` e seleciona o atual sem abrir a barra de marcação, que ficaria sobre ele. Os dois usam a área de busca compartilhada do macOS. No modo zen, o monitor de Esc deixa a tecla para um campo em edição, como a barra de busca.

## Impressão

`DocumentPrinter` monta a operação de impressão do documento focado, apresentada como sheet pelo painel nativo. O PDF usa `PDFDocument.printOperation`; os destaques temporários do Jullia nas páginas são impressos. O Markdown é renderizado de novo num `NSTextView` TextKit 1 fora da tela, no tema claro equivalente, com margens próprias e a largura da página dividida por 0,75, ajustada ao papel pela paginação. Destaques, sublinhados e cores de links viram atributos do texto (`DocumentModel.printableText`), porque os atributos temporários do layout só aparecem na tela. Os itens ficam no grupo `.saveItem` do menu Arquivo: a cena `Window` não tem grupo de impressão para substituir.

## Anotações e persistência

`AnnotationStore` guarda destaques e comentários em tabelas separadas, com índices por caminho de documento. Respostas referenciam o comentário pai; sua exclusão usa uma foreign key com `ON DELETE CASCADE`. Contadores incluem destaques e comentários principais abertos, excluindo respostas e conversas resolvidas.

Uma `TextAnchor` contém offsets UTF-16, a citação e contexto anterior e posterior. `Anchoring.resolve` tenta a posição original e, depois, procura a citação usando o contexto para escolher entre ocorrências. Quando encontra o trecho em outra posição, `DocumentModel` atualiza os offsets. Se não o encontra, mantém a anotação como órfã.

Cada mudança de `DocumentModel` nas anotações registra a sua inversa no undo manager da janela, que `MainView` passa ao `AppModel`; a inversa também é uma mudança, então registra o refazer, com o mesmo nome. O NSWindow trata `undo:` com o próprio undo manager, não com o do primeiro respondedor, por isso a pilha é uma só por janela, junto com a digitação dos campos. Itens restaurados voltam com o mesmo identificador; um comentário apagado volta com as respostas. Antes de desfazer, o documento chama `onUndo`, que traz a aba dele para a frente. Ao descarregar uma aba, `AppModel` retira da pilha as ações daquele documento.

O banco não escreve nos documentos. A chave de um documento é seu caminho padronizado com symlinks resolvidos, não um identificador que acompanhe mudanças de nome.

## Estado e observação

`InspectorSidebar` alterna entre comentários e **Chat com IA**. `DocumentModel` possui um `PassageChat` com uma cópia da `TextAnchor` selecionada, independente das seleções seguintes. Os dois leitores acionam `startChat` pela barra flutuante e pelos menus. `AppModel` revela a aba do chat; a geração continua se a aba do documento sair da tela e é cancelada ao fechar a aba ou encerrar o app.

`ApplePassageChat` é a integração exclusiva com `SystemLanguageModel` de Foundation Models. A cada pergunta, reconstrói uma `LanguageModelSession` com instruções, o trecho e pares completos de perguntas/respostas. Usa a contagem de tokens e o limite do modelo para remover turnos antigos inteiros, reservando espaço para a resposta. Nunca corta o trecho silenciosamente. Uma geração cancelada ou malsucedida não entra no contexto seguinte; identificadores por requisição rejeitam atualizações atrasadas. O limite da integração é o protocolo `PassageChatGenerating`, usado pelos testes para exercitar falhas e concorrência sem depender do modelo instalado.

O histórico é persistido por documento na tabela `chat_conversations`, acrescentada pela migração SQLite v4. Cada registro contém a âncora, mensagens com IDs estáveis, estado do contexto e data da última atividade. A primeira pergunta cria o registro; o app salva no início e fim de cada geração, em checkpoints durante o streaming e ao cancelar, trocar de conversa ou encerrar. Respostas que estavam em streaming na reabertura são tratadas como interrompidas. Excluir a conversa ativa cancela a geração e invalida seus callbacks antes de limpar o estado, sem recriar o registro apagado. O histórico permite reabrir e continuar uma conversa com os pares completos de perguntas e respostas.

Conversas e anotações têm persistências independentes: somente respostas completas salvas explicitamente viram comentários; excluir uma conversa preserva essas anotações. A migração SQLite v3 acrescenta `ai_generated`, com padrão falso para comentários existentes. O identificador da mensagem evita duplicação no salvamento, inclusive após reabrir o histórico; a âncora capturada é resolvida contra o documento atual, ou preservada como órfã se o trecho desapareceu. A origem da IA permanece após edições. Não há tráfego de texto para serviços externos, ferramentas de acesso ao documento ou fallback para nuvem.

Os modelos da interface usam `@Observable` e executam no `MainActor`. `AppSettings` persiste preferências em UserDefaults e observa mudanças do modo claro/escuro do sistema. Os construtores aceitam defaults e localização do banco para que testes usem sessões isoladas; a execução normal usa os valores compartilhados do app.

`FileWatcher` usa um dispatch source para observar o documento e reabre a observação quando um editor substitui o arquivo em um salvamento atômico. `FolderWatcher` usa FSEvents para atualizar a árvore. Mudanças de tema ou fonte renderizam novamente o documento; mudanças do texto também resolvem suas âncoras.

## Organização visual

`MainView` dispõe a sidebar de arquivos, a coluna de leitura (cujos painéis vão até o topo da janela, com as abas na faixa superior) e a sidebar de comentários. Cada leitor salva sua posição no `DocumentModel` ao sair da tela e a restaura quando volta; sair da posição de abertura chama `onNavigated`, que fixa a aba de prévia.

`PaneGrid` divide a coluna de leitura segundo o `PaneLayout` do `Workspace` (uma a quatro colunas ou grade 2×2), com divisórias arrastáveis cujas frações ficam na sessão. Cada `PaneView` mostra o `DocumentReader` da sua aba sob a sua própria `TabBar`. `TabDrag`, compartilhado pelas barras, guarda a aba arrastada, o painel sob ela (`TabDragOverlay` o acende) e o que segura a janela parada: abas e divisórias ficam na barra de título. O seletor de layout e o botão zen são um overlay de `MainView` no canto; com os comentários recolhidos, a barra do painel de cima à direita reserva o espaço deles. Um monitor local de eventos por painel foca o painel no clique sem consumir o evento. Sobre cada painel fica um `DropTargetView` (AppKit, para ficar acima do PDF e do texto, que também aceitam arrastos; o `hitTest` devolve nil, então os cliques passam e só os arrastos de arquivo chegam a ele), que mostra o destino de um arquivo vindo da sidebar ou do Finder e chama `Workspace.drop`; `AppModel.draggedFile` só evita que um arquivo arrastado da sidebar e solto nela de novo seja aberto; o inspector e os comandos seguem o painel focado. No modo zen (`AppModel.zen`, não persistido), as sidebars encolhem até largura zero sem sair da hierarquia, para que rascunhos e rolagens sobrevivam; as abas e a barra do PDF saem, e `WindowConfigurator` esconde os botões da janela; a transparência segue os Ajustes. Fica só um botão discreto de saída. O Esc é capturado por um monitor local de teclado presente só no zen e restrito à janela principal, porque um atalho de menu não aceita Esc sem modificador e o PDF ou o texto, como primeiro respondedor, ficariam com a tecla. Definir `minScaleFactor` desliga o `autoScales` do PDFKit, então `AnnotatedPDFView` ajusta a escala à largura do painel por conta própria, limitada a 100%, até o leitor usar o zoom. Cada painel pode se reduzir a uma barra de ícones. `Glass` reúne o desfoque da janela e os preenchimentos de cada painel, respeitando a preferência de acessibilidade para reduzir transparência.

Os cards de comentários ficam em `CommentCards`, a barra de seleção em `SelectionPill` e os menus em `JulliaCommands`. Essa divisão permite revisar componentes sem misturar desenho, menus e adaptação do TextKit.

## Compatibilidade

O nome atual dos módulos é Jullia. As referências a Marknord em `LegacyMigration` são intencionais: identificam preferências e dados de instalações até a versão 0.2.0. O bundle continua usando `dev.rheav.jullia`, e o banco continua em `Application Support/Jullia`.

A [especificação original](superpowers/specs/2026-10-08-marknord-v1-design.md) é um registro histórico do desenho inicial. O README descreve o comportamento da implementação atual.
