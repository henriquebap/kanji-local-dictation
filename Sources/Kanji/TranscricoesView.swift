import SwiftUI

/// Linha da lista: o título (sem um, a data e o começo da fala), quanto tempo e quem falou.
struct LinhaDaTranscricao: View {
    let transcricao: Transcricao

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let titulo = transcricao.video {
                Text(titulo).lineLimit(2)
            } else {
                Text(Self.quando(transcricao))
                Text(transcricao.turnos().first?.texto ?? "")
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Image(systemName: "record.circle")
                Text(verbatim: Self.detalhes(transcricao)).lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    static func quando(_ t: Transcricao) -> String { t.inicio.formatted(date: .abbreviated, time: .shortened) }

    /// A data só entra quando não é ela o título.
    static func detalhes(_ t: Transcricao) -> String {
        ((t.video == nil ? [] : [quando(t)]) + [duracao(t.duracao), t.locutores.joined(separator: ", ")]).joined(separator: " · ")
    }

    static func duracao(_ segundos: Double) -> String {
        Duration.seconds(segundos).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}

/// ponytail: estado da tela numa classe @Observable em vez de @State (macro do SwiftUI só vem com o Xcode).
@MainActor @Observable
final class Renomeacao {
    static let shared = Renomeacao()
    var antigo: String?
    var novo = ""
    /// A transcrição que está ganhando outro título, e o texto do campo.
    var transcricao: Transcricao?
    var titulo = ""

    func pedirTitulo(_ t: Transcricao) { (transcricao, titulo) = (t, t.video ?? "") }
}

/// Uma sessão inteira: resumo (quando houver) e os turnos com a hora e quem falou.
struct DetalheDaTranscricao: View {
    @Environment(Historico.self) private var historico
    @Bindable private var arquivo = Transcricoes.shared
    @Bindable private var renomeacao = Renomeacao.shared
    let transcricao: Transcricao

    private var andamento: Bool { arquivo.emAndamento(transcricao) }
    private var resumindo: Bool { arquivo.resumindo[transcricao.id] != nil }
    private var analises: [Analise: String] { arquivo.resumos[transcricao.id] ?? [:] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(transcricao.video ?? transcricao.data).font(.title2.weight(.semibold))
                    Text(verbatim: LinhaDaTranscricao.detalhes(transcricao))
                        .foregroundStyle(.secondary)
                    if andamento { Label("Gravando: renomear e apagar ficam para depois de parar", systemImage: "record.circle") }
                }
                acoes
                if let erro = arquivo.erros[transcricao.id] {
                    Label(erro, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let salva = arquivo.salvas[transcricao.id] {
                    Label("Feedback salvo nas notas: \(salva)", systemImage: "checkmark.circle")
                }
                if let analise = arquivo.resumindo[transcricao.id] {
                    let com = Nuvem.pronto?.comArtigo ?? ""
                    ProgressView(analise == .entrevista ? String(localized: "Analisando a entrevista com \(com)…")
                                                        : String(localized: "Resumindo com \(com)…")).controlSize(.small)
                }
                ForEach(Analise.allCases.reversed(), id: \.self) { analise in  // o feedback, quando houver, vem primeiro
                    if let texto = analises[analise] {
                        GroupBox {
                            TextoMarkdown(texto: texto)
                        } label: {
                            HStack {
                                Text(analise == .entrevista ? String(localized: "Feedback da entrevista") : String(localized: "Resumo"))
                                Spacer()
                                if analise == .entrevista, UserDefaults.standard.string(forKey: Ajustes.pastaDasNotas) != nil {
                                    Button("Salvar nas notas", systemImage: "tray.and.arrow.down") {
                                        arquivo.confirmarNotas = transcricao.id
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Salva este feedback na sua pasta de notas, para o modo entrevista saber o que faltou da próxima vez")
                                }
                                Button("Copiar", systemImage: "doc.on.doc") { Area.copiar(texto, historico: historico) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                ForEach(Array(transcricao.turnos().enumerated()), id: \.offset) { _, turno in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(Transcricao.relogio(turno.inicio)) · \(turno.quem)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(turno.texto)
                    }
                }
                .textSelection(.enabled)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .alert(String(localized: "Renomear \(renomeacao.antigo ?? "")"),
               isPresented: Binding(get: { renomeacao.antigo != nil }, set: { if !$0 { renomeacao.antigo = nil } })) {
            TextField("Nome", text: $renomeacao.novo)
            Button("Renomear") {
                if let antigo = renomeacao.antigo { _ = arquivo.renomear(transcricao, antigo, para: renomeacao.novo) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Muda em todos os trechos e nos arquivos .md e .json.")
        }
        .confirmationDialog("Salvar o feedback nas suas notas?",
                            isPresented: Binding(get: { arquivo.confirmarNotas == transcricao.id },
                                                 set: { if !$0 { arquivo.confirmarNotas = nil } })) {
            Button("Salvar") { arquivo.salvarNasNotas(transcricao) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Vai para a pasta entrevistas dentro da sua pasta de notas, marcado como rascunho. O modo entrevista passa a usar esse feedback nas próximas perguntas.")
        }
    }

    /// Fora da barra da janela: com o seletor de seções nela, os botões iam parar escondidos no menu "»".
    private var acoes: some View {
        HStack {
            Button(analises[.resumo] == nil ? String(localized: "Resumir") : String(localized: "Resumir de novo"),
                   systemImage: "sparkles") {
                Task { await arquivo.resumir(transcricao) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(resumindo)
            Button("Feedback", systemImage: "person.fill.checkmark") {
                Task { await arquivo.resumir(transcricao, .entrevista) }
            }
            .help("Feedback de entrevista: pontos fortes e o que melhorar nas suas respostas (as do Você)")
            .disabled(resumindo)
            Button("Claude", systemImage: "bubble.left.and.text.bubble.right") { arquivo.abrirNoClaude(transcricao) }
                .help("Conversar sobre esta transcrição numa sessão nova do Claude Code (o pedido vem preenchido, você manda)")
            // Só o ícone, como o Finder: com o botão do Claude, os rótulos voltavam a não caber.
            Button("Copiar", systemImage: "doc.on.doc") { Area.copiar(transcricao.markdown(), historico: historico) }
                .labelStyle(.iconOnly)
                .help("Copiar")
            Menu("Renomear", systemImage: "person.text.rectangle") {
                Button("Título…") { renomeacao.pedirTitulo(transcricao) }
                Divider()
                ForEach(transcricao.locutores, id: \.self) { quem in
                    Button(quem) { (renomeacao.antigo, renomeacao.novo) = (quem, quem) }
                }
            }
            .labelStyle(.iconOnly)  // o menu era o mais largo da barra; com o botão do Claude, Resumir e Feedback saíam cortados
            .help("Renomear")
            .fixedSize()
            .disabled(andamento)
            // Só o ícone: com o botão do feedback, os rótulos não cabiam e todos saíam cortados ("Resumi…").
            Button("Mostrar no Finder", systemImage: "folder") { arquivo.mostrarNoFinder(transcricao) }
                .labelStyle(.iconOnly)
                .help("Mostrar no Finder")
            Button("Mover para o Lixo", systemImage: "trash") { arquivo.apagar(transcricao) }
                .labelStyle(.iconOnly)
                .help("Mover para o Lixo")
                .disabled(andamento || resumindo)
        }
    }
}

/// O resumo vem em Markdown simples (títulos, tópicos, negrito). O `Text` do SwiftUI só entende o que fica dentro
/// da linha, então cada linha vira um `Text`: título com fonte maior, tópico com "•".
struct TextoMarkdown: View {
    let texto: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(texto.split(separator: "\n").enumerated()), id: \.offset) { _, linha in
                if linha.hasPrefix("#") {
                    Text(linha.drop { $0 == "#" || $0 == " " })
                        .font(linha.hasPrefix("# ") ? .title3.weight(.semibold) : .headline)
                        .padding(.top, 4)
                } else {
                    Text(Self.linha(linha))
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func linha(_ linha: Substring) -> AttributedString {
        let texto = linha.hasPrefix("- ") || linha.hasPrefix("* ") ? "• " + linha.dropFirst(2) : String(linha)
        let opcoes = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: texto, options: opcoes)) ?? AttributedString(texto)
    }
}
