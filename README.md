# Copiloto de Calls

App para Mac que ouve a sua call e mostra na tela o que falar. A fala do cliente aparece em inglês com o português embaixo, e a sugestão sai pronta para você ler. Ele também treina com você: a IA faz o lead ou o recrutador com voz no fone, e o app corrige o seu inglês a cada resposta.

Feito pela Livzat. Código aberto, licença MIT. O app é grátis: você usa a sua própria chave da Anthropic e paga só o que a IA gastar.

## O que ele faz

**Calls de verdade**
- **Venda:** ouve o lead e sugere a próxima fala com base na sua oferta. Não inventa preço, case nem promessa.
- **Reunião com cliente:** sugere como conduzir a pauta, alinhar prazo e fechar o próximo passo.
- **Bate-papo:** conversa em grupo com assunto livre, bom para clube de conversação em inglês.
- **Gravar conteúdo:** teleprompter que rola o roteiro na tela.

**Treino com a IA**
- **Lead cético, entrevista de emprego** ou qualquer cenário que você escrever: a IA faz a outra pessoa com voz no seu fone, você responde em voz alta e recebe a correção do seu inglês.
- **Treino técnico (Google e Meta):** para quem é media buyer. A IA monta uma conta de anúncios com um problema escondido, mostra as telas e dá nota ao seu diagnóstico.

**Em tudo**
- Transcrição e tradução no próprio Mac, de graça e sem mandar o áudio para fora.
- Respostas prontas (Q&A) por agente: se a pergunta bate com uma cadastrada, a resposta aparece na hora.
- Mais de uma pessoa do outro lado (sócios, casal, painel): você marca quem fala e a sugestão responde para a pessoa certa.
- **Encerrar e resumir:** gera um resumo da call em Markdown, com a análise pergunta a pergunta.
- **Gasto visível:** o canto da tela mostra quanto a IA gastou na conversa e no dia.

## Do que você precisa

- Mac com **macOS 26** ou mais novo.
- **Fone de ouvido.** Sem fone, o microfone pega a voz da outra pessoa e mistura as falas.
- Uma **chave da Anthropic** com crédito. Crie em [platform.claude.com](https://platform.claude.com/keys/api-keys). O crédito mínimo é US$ 5, e uma call costuma custar alguns centavos de dólar.

## Como instalar

1. Baixe o `Copiloto-de-Calls.zip` em [Releases](../../releases) e abra o zip.
2. Arraste o **Copiloto de Calls** para a pasta Aplicativos.
3. Abra o app. Na primeira vez o Mac avisa que não consegue verificar o desenvolvedor, porque o app não passa pela loja da Apple. Para liberar:
   - Abra **Ajustes do Sistema > Privacidade e Segurança**, role até o aviso do Copiloto de Calls e clique em **Abrir Mesmo Assim**.
   - Ou, no Terminal:
     ```bash
     xattr -dr com.apple.quarantine "/Applications/Copiloto de Calls.app"
     ```
4. Siga a apresentação: cole a chave, conte o que você faz e libere o microfone.

## Primeiros passos

1. Escolha um agente no seletor (ou crie um com o **+**).
2. Clique no lápis e preencha **Sua oferta e o seu negócio**: o que você vende, preço, garantia, para quem é. A IA só usa o que estiver ali ou nos documentos do agente.
3. Para uma call de verdade, escolha de onde vem a voz da outra pessoa (o app da call, como Chrome, Zoom ou Meet) e aperte **Iniciar**.
4. Para treinar, escolha um agente de treino e aperte **Treinar**.

Atalhos: **⌥⌘R** inicia ou para, **⌥⌘S** pede uma sugestão nova, **⌥⌘H** mostra ou esconde a janela, **⌥⌘N** chama a próxima pergunta no treino.

## Ajustes (⌘,)

- **Estou aprendendo inglês:** fala em inglês sem contrações (I do not, it is), todo número por extenso com o algarismo do lado e palavras fáceis de pronunciar. Desligado, o inglês sai como o de um nativo.
- **Modo econômico:** por padrão o app adianta a sugestão a cada frase da outra pessoa, para ela aparecer na hora. No modo econômico ela só começa quando a pessoa termina de falar: gasta menos e aparece cerca de 1 segundo depois.

## Privacidade e segurança

- **Sua chave** fica no Chaveiro do Mac. Ela não fica em arquivo, não vai para nenhum servidor da Livzat e só é usada para falar com a Anthropic.
- **O áudio não sai do Mac.** A transcrição e a tradução rodam no próprio Mac.
- **O que vai para a Anthropic:** o texto da conversa, as instruções e os documentos do agente, para gerar a sugestão e o resumo. Veja a [política de dados da Anthropic](https://www.anthropic.com/legal/privacy).
- **O que fica no seu Mac:** agentes, documentos e conversas em `~/Library/Application Support/Copiloto de Calls`, e os resumos em `Documentos/Copiloto de Calls`.
- Não tem servidor, conta, login nem coleta de uso.

## Quanto custa

| Uso | Modelo | Preço por milhão de tokens (entrada / saída) |
|---|---|---|
| Sugestão, treino e correção | Claude Haiku 5.5 | US$ 0,10 / US$ 0,50 |
| Treino técnico | Claude Sonnet 5.5 | US$ 2 / US$ 10 |
| Resumo da call | Claude Opus 5.5 | US$ 4 / US$ 20 |

Preços da [tabela pública da Anthropic](https://platform.claude.com/docs/en/about-claude/pricing) em dezembro de 2026. O contador do app é uma estimativa; o valor exato fica em platform.claude.com, em Usage.

## Uso responsável

Avise as pessoas quando for transcrever uma call, como você faria ao gravar. Em entrevista de emprego, use o treino para se preparar: muitas empresas não aceitam ajuda de IA durante a entrevista.

## Limites conhecidos

- O app não separa vozes sozinho. Com várias pessoas do outro lado, você marca quem está falando (⌥⌘1 a ⌥⌘4) ou a IA deduz pelo conteúdo.
- Microfone de câmera ou de notebook sem fone pega o alto-falante e confunde as falas. Use fone.
- A resposta pronta do Q&A funciona melhor em inglês.

## Compilar a partir do código

Precisa das ferramentas de linha de comando do Xcode (`xcode-select --install`).

```bash
./build.sh
```

O app sai em `dist/Copiloto de Calls.app` e o zip em `dist/Copiloto-de-Calls.zip`. Para copiar direto para Aplicativos: `./build.sh instalar`.

Para testar sem salvar a chave no Chaveiro, rode o binário com a variável `ANTHROPIC_API_KEY`.

## Licença

MIT. Use, mude e distribua à vontade, mantendo o aviso de licença.
