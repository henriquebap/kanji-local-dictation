# Kanji architecture

English · [Português (Brasil)](ARCHITECTURE.pt-BR.md)

How audio becomes polished text in the app you're using. The diagrams use Mermaid, which GitHub renders on its own.

## In one sentence

The microphone feeds Apple's speech recognizer, which runs on the Mac in Portuguese and English at the same time. The two results are merged word by word, deterministic rules handle lists and sentences, and a language model revises the text (the on-Mac one, or a cloud one with your key). The result is pasted where the cursor is.

## Overview

```mermaid
flowchart LR
    subgraph Mac["On the Mac (offline)"]
        A[Global shortcut ⌃⌥D] --> D[Dictation<br/>state machine]
        M[Microphone<br/>AVAudioEngine] --> C[Capture]
        C --> SD[SpeechDetector<br/>passes speech only]
        SD --> PT[SpeechTranscriber pt-BR]
        SD --> EN[SpeechTranscriber en-US]
        PT --> F[PT+EN merge<br/>word by word]
        EN --> F
        F --> R[Rules<br/>lists, sentences]
        R --> L[On-Mac model<br/>Foundation Models ~3B<br/>live mode only]
        D --> P[Floating panel<br/>waveform and state]
    end
    subgraph Nuvem["Optional, with your key"]
        N[Claude / OpenAI / Gemini<br/>Groq / OpenRouter / other]
    end
    F -- "on stop: full merged transcript" --> N
    N -- "revised text" --> S
    L --> S[Output<br/>⌘V or Accessibility]
    R -- "no cloud, or if it fails" --> S
    N -. "replacements it made" .-> G[Learning glossary]
    G -.-> F
    G -.-> L
    S --> H[History<br/>dictations + clipboard]
```

## The layers

| Layer | Files | Technology | What it does |
|---|---|---|---|
| Input | `Atalho.swift` | Carbon `RegisterEventHotKey` | Global shortcuts: dictate, open, cancel (esc) |
| Orchestration | `Ditado.swift` | `@Observable`, Swift Concurrency | Phases: preparing → recording → adjusting → done. Ordered chunk queue |
| Audio and speech | `Captura.swift` | `AVAudioEngine`, `SpeechAnalyzer` | Microphone → voice detector → two transcribers. Measures volume for the waveform and to find pauses |
| Merge | `Fusao.swift` | word timing, confidence, `NSSpellChecker`, `NLTagger` | Picks, word by word, between Portuguese and English. Applies the glossary and removes mid-sentence capitals |
| Rules | `Revisao.swift` | Plain Swift (tested) | Dictated lists, joining sentences split by a pause |
| Local model | `Correcao.swift` | Foundation Models (Apple Intelligence) | Corrects one chunk at a time, with a faithfulness guard |
| Cloud model | `Nuvem.swift` | `URLSession` + Keychain | Revises the whole dictation: Anthropic Messages or OpenAI Chat Completions format |
| Learning | `Aprendizado.swift` | `CollectionDifference` | Compares what went in with what the cloud returned and learns terms |
| Output | `Saida.swift`, `Alvo.swift` | `CGEvent` (⌘V), Accessibility API | Pastes into the focused app or types live into the field |
| Interface | `Painel.swift`, `AjustesView.swift`, `PrimeirosPassos.swift`, `HistoricoView.swift` | SwiftUI + `NSPanel` | Panel that doesn't steal focus, Settings, onboarding, history |
| Data | `Historico.swift` | JSON in Application Support | Dictations and clipboard (polling `changeCount`); ignores passwords and keys |
| Mac audio | `AudioDoMac.swift` | Core Audio process tap (`AudioHardwareSystem`) | Everything the Mac plays, minus Kanji, as mono buffers; follows sample-rate changes |
| Mac session | `SessaoDoMac.swift`, `Transcricao.swift` | `@Observable`, JSON + Markdown | Long transcription saved segment by segment; turns; English-only segments |
| "You" channel | `CanalDoMicrofone.swift` | `AudioHardwareProcess.isRunningInput`, voice processing | Microphone joins the session while another app (a call) holds it |
| Speakers | `Vozes.swift`, `Locutores.swift` | Core ML (optional download), plain Swift (tested) | Voice embedding per ~3 s window, online clustering |
| Transcripts | `Transcricoes.swift`, `TranscricoesView.swift` | SwiftUI, files in Application Support | Reads the saved sessions; rename the session and its speakers, summarize and interview feedback (cloud), Trash |
| Interview notes | `Notas.swift`, `EntrevistaView.swift` | Files in a folder the user picks, cloud with prompt caching | Builds the notes pack (skips hidden, `_`, `arquivo`/`archive`, agent files, `status: obsoleto`) and answers a question with bullets that cite the note |
| Question detector | `Pergunta.swift`, `PerguntaNoModelo.swift` | Pure rule, then Foundation Models | Decides whether the interviewer's turn asks for an answer: a "?" on the last sentence, a tag ("né", "right"), a request ("tell me", "me conta"), or a question word that isn't opening a statement ("what we do here is…"). What the rule rejects goes to the Mac's model (yes/no questions spoken as statements). Precision and recall printed by `make teste`, and with the model by `./build/teste --modelo` |
| Interview mode, live | `ModoEntrevista.swift` | Mac-audio session, NSPanel with `sharingType = .none` | Keeps the interviewer's turn (PT and EN words since the candidate last spoke, fused by `Fusao.fundir`), runs the detector as soon as the speaker pauses, and streams bullets from the notes into a corner panel that never takes focus. Three triggers, whichever comes first: English firming (~1.2 s after speech ends; in English when that recognizer is confident, otherwise with the Portuguese draft), 1.3 s without a new Portuguese draft, and Portuguese firming (~2.2 s). The same stretch of audio never asks twice. ⌃⌥P asks for bullets on the current turn. Reads the notes and the key once per session. The feedback of an interview can be saved to `entrevistas/` in the notes folder, so the next questions know what was missing |
| Notch | `Ilha.swift` | `DistributedNotificationCenter` | Transcription state on the Kizami island; never the text |

## One dictation, step by step

```mermaid
sequenceDiagram
    actor You
    participant K as Kanji (Ditado)
    participant SA as SpeechAnalyzer (Mac)
    participant LLM as Reviser (Mac or cloud)
    participant App as Focused app

    You->>K: ⌃⌥D
    K->>SA: starts microphone, detector, PT and EN transcribers
    loop while you speak
        SA-->>K: draft (volatile) and finalized chunks at each pause
        K->>K: PT+EN merge, glossary, list rules
    end
    You->>K: ⌃⌥D again
    K->>SA: finalizes the audio
    alt cloud provider configured
        K->>LLM: full raw transcript (text only)
        LLM-->>K: revised text (~1.5 s)
        K->>K: learns the replaced terms
    else on-Mac model
        Note over K,LLM: chunks were already revised while you spoke
    end
    K->>App: ⌘V, and the text also stays in the clipboard (in live mode, replaces what was already typed via Accessibility)
    K->>K: saves to history (raw + revised)
```

## The two typing modes

| | Only at the end (default with cloud) | While you speak (default without cloud) |
|---|---|---|
| While speaking | The panel only shows the waveform | Each revised chunk goes into the field via Accessibility |
| Who revises | The cloud model, with the whole text | The on-Mac model, chunk by chunk |
| On stop | Pastes the final text | Replaces only the part that changed |
| Why it exists | Better quality, ~2 s after stopping | Instant response, offline |

Pasting with ⌘V works in any app. Typing via Accessibility doesn't: web and Electron editors (the Claude chat, for example) answer "ok" and ignore the text. That's why "only at the end" mode always pastes.

## Transcribing the Mac's audio

A second path, separate from dictation, for long audio: a video, a podcast, a meeting.

```mermaid
flowchart LR
    T[Core Audio tap<br/>everything the Mac plays] --> C[Captura<br/>PT + EN transcribers]
    M[Microphone<br/>only during a call] --> C2[Captura<br/>'Você']
    C --> S[SessaoDoMac]
    C2 --> S
    T -. 16 kHz copy .-> V[Voice embeddings<br/>Core ML, optional]
    V --> S
    S --> F[.md + .json<br/>per segment]
    S -. state only .-> K[Kizami island]
```

Decisions and why:
- **Process tap, not ScreenCaptureKit.** It asks only for *System Audio Recording* and excludes Kanji by bundle ID. Without `NSAudioCaptureUsageDescription` the tap records silence with no error.
- **The session never forces `finalize`.** After `finalize`, the tap's digital silence made the result streams end with `RecogRejected`, and nothing was transcribed after the first pause. The recognizer closes segments on its own, 30 s to 1 min later; for a file that's fine.
- **English-only segments wait.** The Portuguese recognizer drops a sentence said entirely in English; the English one returns noise for Portuguese. An English segment waits until Portuguese has finalized past its end, and then only its words where Portuguese finalized no word of its own go in. Coverage is per word, not per segment: on an English sentence right next to a Portuguese one, the Portuguese recognizer writes a few words, skips others and sometimes stretches one "word" over 2–6 s; with the English recognizer on, such a stretched word is cut out and the English takes its place, in order. Words of an English sentence that the Portuguese recognizer did write (badly) stay as it wrote them.
- **Sample-rate changes.** AirPods drop from 48 to 24 kHz while a call holds the microphone. The aggregate device holds only the tap (no output device as clock), a listener updates the format, and every buffer is resampled to the first format: `AnalyzerInputConverter` stays on the format it started with and silently returns nothing for another one.
- **"You".** A call is detected as another process with input running (`isRunningInput`), minus macOS speech services. Voice processing cancels the speaker echo.
- **Speakers.** No native diarization exists. Each segment is split into ~1.5–3 s word windows (a 1 s pause always closes one). Each window becomes a WeSpeaker ResNet34 embedding taken inside 10 s of real audio context with a mask: padded with zeros, different voices looked alike (0.65–0.80 vs 0.01–0.20). Online greedy clustering, cosine ≥ 0.5; a window under 1 s never creates a speaker, and a short window between two of the same speaker is smoothed.
- **The files are the source.** The Transcripts section reads the `.json` files and rewrites them when the session or a speaker is renamed, so the Finder and the app never disagree. The summary and the interview feedback are separate files (`… resumo.md`, `… entrevista.md`; the suffix is `Analise.rawValue`), leaving the transcript untouched.
- **Kizami.** The state (transcribing, on a call, saved, error) goes to the sibling notch app as a distributed notification. Any process can read those, so the text never goes there.

## The models

### Speech recognition: `SpeechAnalyzer` (Apple)
- Runs on the Mac. Each language's models are downloaded by the system (`AssetInventory`) and shared across apps: Kanji doesn't bundle any model.
- **`SpeechDetector`:** voice detector. Without it, silence and noise turned into words ("Não.", "Oh.").
- **Two `SpeechTranscriber`s on the same audio.** The Portuguese one sends volatile results (the gray draft in the panel) and finalized ones. The English one sends only finalized results, with each word's timing, for the merge. Both use `.fastResults`: without it the English one finalized 6.4 s after the end of speech on Mac audio, against ~1 s with it (measured with `say`), late for the merge and for interview mode.
- **Pauses:** when volume drops for 0.35 s after speech, Kanji asks the recognizer to finalize the chunk. That way text isn't held back for 10 s.

### On-Mac model: Foundation Models (Apple Intelligence)
- A ~3B-parameter language model that ships with the system. Free, offline, 8,192-token context.
- **What it receives:**
  - instructions = fixed rules + the person's style + the glossary;
  - prompt = the last 300 characters already typed (context only) + the new chunk.
- **How it responds:** *guided generation*, a schema with a single field, `trecho`, which stops the model from commenting or repeating the context. *Greedy* decoding, so the same input always gives the same output, and a token cap, because *greedy* sometimes loops.
- **Faithfulness guard:** if the model translated, cut or invented words, the revision is discarded and the chunk stays as it came in. A 3B model does this often, especially with English.

### Cloud model (optional)
- **What it receives:**
  - *system* = correction rules (never translate, lists in the requested order, don't answer the content) + style + glossary;
  - *user* = `<transcricao>…</transcricao>`.
  
  The transcript goes **as data, never as a request**: a dictation that says "revise this for me" doesn't turn into a conversation with the model.
- **Formats:** Anthropic Messages for Claude (`claude-haiku-5-5`, reasoning off, low effort) and Chat Completions for the others. "OpenAI-compatible" became the industry standard: a single client covers OpenAI, Gemini, Groq and OpenRouter.
- **Safeguards:**
  - the timeout grows with the dictation's length (15 s minimum), because dictation has no length limit;
  - HTTPS only (HTTP only for localhost), so the key and text don't travel in the clear;
  - a response much shorter or longer than the dictation is discarded.
- **If it fails,** the panel shows an orange warning and the local text is used: in live mode, revised by the on-Mac model; in "only at the end" mode, the merged transcript with the local rules (lists, glossary).
- **The key** belongs to the user, stored in the Keychain, one per provider. Kanji has no server and no key of its own.

### Learning glossary
At the end of each cloud revision, Kanji compares the raw transcript with the returned text:
1. A sequence diff (`CollectionDifference`) finds the replaced spans.
2. Only short replacements count, where the new term is not a Portuguese word (jargon, brand) or is a capitalized name mid-sentence.
3. Accent, capitalization or punctuation fixes don't count.

The second time the same term shows up, it goes into the glossary. From then on it applies in the merge, the rules and the on-Mac model, offline. The list lives in *Ajustes › Correção* (Settings › Correction), where you can forget a term.

## Security and privacy

- Audio never leaves the Mac. Only text goes to the cloud, and only with the key the person set up.
- API keys are stored in the Keychain, never in code or in `UserDefaults`.
- Clipboard history ignores:
  - items flagged as passwords by password managers (nspasteboard.org convention);
  - any text that looks like a key or token.
- Logs (`os.Logger`) don't record dictation content.
- Mac audio is never saved: only the text, in `Application Support/Kanji/Transcricoes`. The Kizami island gets only the state and counts.
- The optional voice model is data, not code: downloaded at a pinned revision, each file checked by SHA-256 at download and again before loading.

## Open tools used

Apple frameworks only:
- `SpeechAnalyzer` / `Speech`, `FoundationModels`, `AVFoundation`, `NaturalLanguage`, `AppKit` / `SwiftUI`, `Security` (Keychain), `ApplicationServices` (Accessibility);
- `Accelerate` (audio volume);
- `Carbon` (global shortcuts);
- `CoreAudio` (process tap), `CoreML` (voice embeddings).

No third-party dependencies. The only download is optional: the speaker-separation weights (pyannote community-1 / WeSpeaker ResNet34, converted to Core ML by FluidInference, CC BY 4.0, credited in `NOTICE`).

## Known limitations

- Requires macOS 27 and Apple Silicon; local correction requires Apple Intelligence.
- The on-Mac model doesn't understand the whole text: lists in the requested order and terms that are wrong in context need a cloud model.
- Typing live via Accessibility doesn't work in web and Electron editors. In those apps, the text is pasted at the end.
- Speakers: similar voices may merge, overlapping speech gets one label, and a speaker born from a noisy window stays (no end-of-session re-clustering yet).
- Mac audio during a call on AirPods is transcribed a little worse: Bluetooth call mode carries only 24 kHz.
- In dictation, English words the Portuguese recognizer swallowed can't be recovered by the merge (Mac-audio sessions recover them, since they can wait for the English recognizer).
