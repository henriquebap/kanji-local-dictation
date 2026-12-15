# Arquitetura do Kanji

[English](ARCHITECTURE.md) · Português (Brasil)

Como o áudio vira texto revisado no app em que você está. Os diagramas usam Mermaid, que o GitHub desenha sozinho.

## Em uma frase

O microfone alimenta o reconhecedor de fala da Apple, que roda no próprio Mac em português e em inglês ao mesmo tempo. Os dois resultados são fundidos palavra por palavra, regras determinísticas cuidam de listas e frases, e um modelo de linguagem revisa o texto (o do Mac, ou um da nuvem com a sua chave). O resultado é colado onde está o cursor.

## Visão geral

```mermaid
flowchart LR
    subgraph Mac["No Mac (sem internet)"]
        A[Atalho global ⌃⌥D] --> D[Ditado<br/>máquina de estados]
        M[Microfone<br/>AVAudioEngine] --> C[Captura]
        C --> SD[SpeechDetector<br/>só passa fala]
        SD --> PT[SpeechTranscriber pt-BR]
        SD --> EN[SpeechTranscriber en-US]
        PT --> F[Fusão PT+EN<br/>palavra por palavra]
        EN --> F
        F --> R[Regras<br/>listas, frases]
        R --> L[Modelo do Mac<br/>Foundation Models ~3B<br/>só no modo ao vivo]
        D --> P[Painel flutuante<br/>onda e estado]
    end
    subgraph Nuvem["Opcional, com a sua chave"]
        N[Claude / OpenAI / Gemini<br/>Groq / OpenRouter / outro]
    end
    F -- "ao parar: transcrição fundida inteira" --> N
    N -- "texto revisado" --> S
    L --> S[Saída<br/>⌘V ou Acessibilidade]
    R -- "sem nuvem ou se ela falhar" --> S
    N -. "trocas que ele fez" .-> G[Glossário que aprende]
    G -.-> F
    G -.-> L
    S --> H[Histórico<br/>ditados + clipboard]
```

## As camadas

| Camada | Arquivos | Tecnologia | O que faz |
|---|---|---|---|
| Entrada | `Atalho.swift` | Carbon `RegisterEventHotKey` | Atalhos globais: ditar, abrir, cancelar (esc) |
| Orquestração | `Ditado.swift` | `@Observable`, Swift Concurrency | Fases: preparando → gravando → ajustando → pronto. Fila de trechos em ordem |
| Áudio e fala | `Captura.swift` | `AVAudioEngine`, `SpeechAnalyzer` | Microfone → detector de voz → dois transcritores. Mede o volume para a onda e para achar pausas |
| Fusão | `Fusao.swift` | tempo das palavras, confiança, `NSSpellChecker`, `NLTagger` | Escolhe, palavra por palavra, entre o português e o inglês. Aplica o glossário e tira maiúscula no meio da frase |
| Regras | `Revisao.swift` | Swift puro (testado) | Listas ditadas, junção de frases cortadas por pausa |
| Modelo local | `Correcao.swift` | Foundation Models (Apple Intelligence) | Corrige um trecho por vez, com uma trava de fidelidade |
| Modelo da nuvem | `Nuvem.swift` | `URLSession` + Keychain | Revisa o ditado inteiro: formato Anthropic Messages ou OpenAI Chat Completions |
| Aprendizado | `Aprendizado.swift` | `CollectionDifference` | Compara o que entrou com o que a nuvem devolveu e aprende termos |
| Saída | `Saida.swift`, `Alvo.swift` | `CGEvent` (⌘V), API de Acessibilidade | Cola no app em foco ou escreve ao vivo no campo |
| Interface | `Painel.swift`, `AjustesView.swift`, `PrimeirosPassos.swift`, `HistoricoView.swift` | SwiftUI + `NSPanel` | Painel que não rouba o foco, Ajustes, onboarding, histórico |
| Dados | `Historico.swift` | JSON em Application Support | Ditados e clipboard (polling do `changeCount`); ignora senhas e chaves |
| Áudio do Mac | `AudioDoMac.swift` | Process tap do Core Audio (`AudioHardwareSystem`) | Tudo o que o Mac toca, menos o Kanji, em mono; acompanha a troca de taxa |
| Sessão do Mac | `SessaoDoMac.swift`, `Transcricao.swift` | `@Observable`, JSON + Markdown | Transcrição longa salva trecho a trecho; turnos; trechos só em inglês |
| Canal "Você" | `CanalDoMicrofone.swift` | `AudioHardwareProcess.isRunningInput`, voice processing | O microfone entra na sessão enquanto outro app (uma chamada) o usa |
| Locutores | `Vozes.swift`, `Locutores.swift` | Core ML (download opcional), Swift puro (testado) | Vetor de voz por janela de ~3 s, agrupamento ao vivo |
| Transcrições | `Transcricoes.swift`, `TranscricoesView.swift` | SwiftUI, arquivos em Application Support | Lê as sessões salvas; renomear a sessão e quem fala, resumir e feedback de entrevista (nuvem), Lixo |
| Notas da entrevista | `Notas.swift`, `EntrevistaView.swift` | Arquivos numa pasta que a pessoa escolhe, nuvem com cache de prompt | Monta o pacote de notas (sem ocultos, `_`, `arquivo`/`archive`, arquivos de agente, `status: obsoleto`) e responde a uma pergunta com tópicos que citam a nota |
| Detector de perguntas | `Pergunta.swift`, `PerguntaNoModelo.swift` | Regra pura, depois Foundation Models | Decide se o turno do entrevistador pede resposta: "?" na última frase, uma tag ("né", "right"), um pedido ("tell me", "me conta") ou uma palavra de pergunta que não abre uma afirmação ("o que a gente faz aqui é…"). O que a regra recusa vai ao modelo do Mac (perguntas de sim ou não ditas como afirmação). Precisão e recall impressos pelo `make teste`, e com o modelo pelo `./build/teste --modelo` |
| Modo entrevista ao vivo | `ModoEntrevista.swift` | Sessão do áudio do Mac, NSPanel com `sharingType = .none` | Guarda o turno do entrevistador (palavras PT e EN desde a última fala do candidato, fundidas por `Fusao.fundir`), roda o detector assim que a pessoa faz uma pausa e mostra os tópicos das notas aos poucos (streaming) num painel no canto que nunca pega o foco. Três gatilhos, o que vier primeiro: o inglês firmado (~1,2 s depois do fim da fala; em inglês quando esse reconhecedor está confiante, senão com o rascunho do português), 1,3 s sem rascunho novo do português e o português firmado (~2,2 s). O mesmo trecho de áudio nunca pergunta duas vezes. ⌃⌥P pede tópicos para o turno atual. Lê as notas e a chave uma vez por sessão. O feedback de uma entrevista pode ir para `entrevistas/` na pasta de notas, e as próximas perguntas sabem o que faltou |
| Notch | `Ilha.swift` | `DistributedNotificationCenter` | Estado da transcrição na ilha do Kizami; nunca o texto |

## Um ditado, passo a passo

```mermaid
sequenceDiagram
    actor Você
    participant K as Kanji (Ditado)
    participant SA as SpeechAnalyzer (Mac)
    participant LLM as Revisor (Mac ou nuvem)
    participant App as App em foco

    Você->>K: ⌃⌥D
    K->>SA: liga microfone, detector, transcritores PT e EN
    loop enquanto você fala
        SA-->>K: rascunho (volátil) e trechos firmes a cada pausa
        K->>K: fusão PT+EN, glossário, regras de lista
    end
    Você->>K: ⌃⌥D de novo
    K->>SA: finaliza o áudio
    alt provedor da nuvem configurado
        K->>LLM: transcrição crua inteira (só texto)
        LLM-->>K: texto revisado (~1,5 s)
        K->>K: aprende os termos trocados
    else modelo do Mac
        Note over K,LLM: os trechos já foram revisados durante a fala
    end
    K->>App: ⌘V, e o texto também fica no clipboard (no modo ao vivo, troca pela Acessibilidade o que já foi escrito)
    K->>K: salva no histórico (cru + revisado)
```

## Os dois modos de escrita

| | Só no fim (padrão com nuvem) | Enquanto fala (padrão sem nuvem) |
|---|---|---|
| Durante a fala | O painel mostra só a onda | Cada trecho revisado entra no campo pela Acessibilidade |
| Quem revisa | O modelo da nuvem, com o texto inteiro | O modelo do Mac, trecho a trecho |
| Ao parar | Cola o texto final | Troca só o pedaço que mudou |
| Por que existe | Melhor qualidade, ~2 s depois de parar | Resposta imediata, sem internet |

A colagem com ⌘V funciona em qualquer app. A escrita pela Acessibilidade não: editores web e Electron (o chat do Claude, por exemplo) respondem "ok" e ignoram o texto. Por isso o modo "só no fim" sempre cola.

## Transcrever o áudio do Mac

Um segundo caminho, separado do ditado, para áudio longo: um vídeo, um podcast, uma reunião.

```mermaid
flowchart LR
    T[Tap do Core Audio<br/>tudo o que o Mac toca] --> C[Captura<br/>transcritores PT + EN]
    M[Microfone<br/>só numa chamada] --> C2[Captura<br/>'Você']
    C --> S[SessaoDoMac]
    C2 --> S
    T -. cópia a 16 kHz .-> V[Vetores de voz<br/>Core ML, opcional]
    V --> S
    S --> F[.md + .json<br/>a cada trecho]
    S -. só o estado .-> K[Ilha do Kizami]
```

Decisões e por quê:
- **Process tap, e não ScreenCaptureKit.** Pede só a *Gravação de Áudio do Sistema* e exclui o Kanji pelo bundle ID. Sem `NSAudioCaptureUsageDescription` o tap grava silêncio, sem erro.
- **A sessão nunca força o `finalize`.** Depois de um `finalize`, o silêncio digital do tap fazia os resultados terminarem com `RecogRejected`, e nada mais era transcrito depois da primeira pausa. O reconhecedor fecha os trechos sozinho, 30 s a 1 min depois; num arquivo, tanto faz.
- **Trechos só em inglês esperam.** O reconhecedor de português perde uma frase toda em inglês; o de inglês devolve ruído para português. O trecho em inglês espera o português firmar além do fim dele, e aí entram só as palavras dele onde o português não firmou palavra nenhuma. A cobertura é por palavra, não por trecho: numa frase em inglês colada numa em português, o reconhecedor de português escreve algumas palavras, pula outras e às vezes estica uma "palavra" por 2 a 6 s; com o inglês ligado, essa palavra esticada sai e o inglês entra no lugar dela, na ordem. As palavras da frase em inglês que o português escreveu (mal) ficam como ele escreveu.
- **Troca de taxa.** O AirPods cai de 48 para 24 kHz enquanto uma chamada usa o microfone. O dispositivo agregado tem só o tap (nenhuma saída como relógio), um aviso atualiza o formato, e todo buffer é reamostrado para o primeiro formato: o `AnalyzerInputConverter` fica no formato com que começou e não devolve nada, sem erro, para outro.
- **"Você".** A chamada é outro processo com a entrada ligada (`isRunningInput`), fora os serviços de fala do macOS. O voice processing cancela o eco da caixa de som.
- **Locutores.** Não há diarização nativa. Cada trecho vira janelas de ~1,5–3 s de palavras (uma pausa de 1 s sempre fecha a janela). Cada janela vira um vetor do WeSpeaker ResNet34, tirado dentro de 10 s de áudio de verdade com uma máscara: completada com zeros, vozes diferentes pareciam iguais (0,65–0,80 contra 0,01–0,20). Agrupamento guloso ao vivo, cosseno ≥ 0,5; janela com menos de 1 s nunca cria locutor, e uma janela curta entre duas do mesmo locutor fica com ele.
- **Os arquivos são a fonte.** A seção Transcrições lê os `.json` e os reescreve ao renomear a sessão ou quem fala, então o Finder e o app nunca discordam. O resumo e o feedback de entrevista são arquivos à parte (`… resumo.md`, `… entrevista.md`; o sufixo é `Analise.rawValue`), e a transcrição fica intacta.
- **Kizami.** O estado (transcrevendo, numa chamada, salva, erro) vai para o app irmão do notch por notificação distribuída. Qualquer processo lê essas notificações, então o texto nunca vai.

## Os modelos

### Reconhecimento de fala: `SpeechAnalyzer` (Apple)
- Roda no Mac. Os modelos de cada idioma são baixados pelo sistema (`AssetInventory`) e compartilhados entre apps: o Kanji não empacota nenhum modelo.
- **`SpeechDetector`:** detector de voz. Sem ele, silêncio e ruído viravam palavras ("Não.", "Oh.").
- **Dois `SpeechTranscriber` no mesmo áudio.** O de português manda resultados voláteis (o rascunho cinza do painel) e firmes. O de inglês só manda os firmes, com o tempo de cada palavra, para a fusão. Os dois usam `.fastResults`: sem ele, o de inglês firmava 6,4 s depois do fim da fala no áudio do Mac, contra ~1 s com ele (medido com `say`), tarde para a fusão e para o modo entrevista.
- **Pausas:** quando o volume cai por 0,35 s depois de fala, o Kanji pede ao reconhecedor para firmar o trecho. Assim o texto não fica preso por 10 s.

### Modelo do Mac: Foundation Models (Apple Intelligence)
- Um modelo de linguagem de ~3B parâmetros, que vem com o sistema. Grátis, sem internet, contexto de 8.192 tokens.
- **O que recebe:**
  - instruções = regras fixas + o estilo da pessoa + o glossário;
  - prompt = os últimos 300 caracteres já escritos (só contexto) + o trecho novo.
- **Como responde:** *guided generation*, um esquema com um campo só, `trecho`, que impede o modelo de comentar ou repetir o contexto. Decodificação *greedy*, para a mesma entrada dar sempre a mesma saída, e teto de tokens, porque o *greedy* às vezes entra em loop.
- **Trava de fidelidade:** se o modelo traduziu, cortou ou inventou palavras, a revisão é descartada e fica o trecho como veio. Um modelo de 3B faz isso com frequência, principalmente com inglês.

### Modelo da nuvem (opcional)
- **O que recebe:**
  - *system* = regras de revisão (nunca traduzir, listas na ordem pedida, não responder ao conteúdo) + estilo + glossário;
  - *user* = `<transcricao>…</transcricao>`.
  
  A transcrição vai **como dado, nunca como pedido**: um ditado que diz "revisa isso pra mim" não vira uma conversa com o modelo.
- **Formatos:** Anthropic Messages para o Claude (`claude-haiku-5-5`, raciocínio desligado, esforço baixo) e Chat Completions para os outros. "Compatível com OpenAI" virou o padrão da indústria: um cliente só cobre OpenAI, Gemini, Groq e OpenRouter.
- **Proteções:**
  - o tempo de espera cresce com o tamanho do ditado (mínimo de 15 s), porque o ditado não tem limite de duração;
  - só HTTPS (HTTP apenas para localhost), para a chave e o texto não viajarem abertos;
  - resposta muito menor ou maior que o ditado é descartada.
- **Se falhar,** o painel avisa em laranja e entra o texto local: no modo ao vivo, revisado pelo modelo do Mac; no modo "só no fim", a transcrição fundida com as regras locais (listas, glossário).
- **A chave** é do usuário, guardada no Keychain, uma por provedor. O Kanji não tem servidor nem chave própria.

### Glossário que aprende
Ao final de cada revisão da nuvem, o Kanji compara a transcrição crua com o texto devolvido:
1. Uma diferença de sequência (`CollectionDifference`) acha os trechos trocados.
2. Contam só as trocas curtas por um termo que não é palavra do português (jargão, marca) ou por um nome com maiúscula no meio da frase.
3. Correção de acento, maiúscula ou pontuação não conta.

Na segunda vez que o mesmo termo aparece, ele entra no glossário. A partir daí vale na fusão, nas regras e no modelo do Mac, sem internet. A lista fica em Ajustes › Correção, onde dá para esquecer um termo.

## Segurança e privacidade

- O áudio nunca sai do Mac. Para a nuvem vai só o texto, e só com a chave que a pessoa configurou.
- Chaves de API ficam no Keychain e nunca no código ou no `UserDefaults`.
- O histórico do clipboard ignora:
  - itens marcados como senha pelos gerenciadores (convenção nspasteboard.org);
  - qualquer texto com cara de chave ou token.
- Os logs (`os.Logger`) não registram o conteúdo dos ditados.
- O áudio do Mac nunca é salvo: só o texto, em `Application Support/Kanji/Transcricoes`. A ilha do Kizami recebe só o estado e contagens.
- O modelo de voz opcional é dado, não código: baixado numa revisão fixa, cada arquivo conferido por SHA-256 no download e de novo antes de carregar.

## Ferramentas abertas usadas

Só frameworks da Apple:
- `SpeechAnalyzer` / `Speech`, `FoundationModels`, `AVFoundation`, `NaturalLanguage`, `AppKit` / `SwiftUI`, `Security` (Keychain), `ApplicationServices` (Acessibilidade);
- `Accelerate` (volume do áudio);
- `Carbon` (atalhos globais);
- `CoreAudio` (process tap), `CoreML` (vetores de voz).

Nenhuma dependência de terceiros. O único download é opcional: os pesos da separação de locutores (pyannote community-1 / WeSpeaker ResNet34, convertidos para Core ML pela FluidInference, CC BY 4.0, creditados no `NOTICE`).

## Limites conhecidos

- Exige macOS 27 e Apple Silicon; a revisão local exige Apple Intelligence.
- O modelo do Mac não entende o texto inteiro: listas na ordem pedida e termos errados pelo contexto pedem um modelo da nuvem.
- Escrever ao vivo pela Acessibilidade não funciona em editores web e Electron. Nesses apps, o texto entra colado no fim.
- Locutores: vozes parecidas podem se juntar, fala sobreposta fica com um rótulo só, e um locutor que nasce de uma janela com ruído fica (ainda sem reagrupar no fim da sessão).
- O áudio do Mac numa chamada com AirPods sai um pouco pior: o modo de chamada do Bluetooth leva só 24 kHz.
- No ditado, palavras em inglês que o reconhecedor de português engoliu não voltam pela fusão (na sessão do áudio do Mac voltam, porque ela pode esperar o reconhecedor de inglês).
