import Foundation

/// O áudio de um link (YouTube, ou outro site que o yt-dlp aceite), baixado para uma pasta temporária e transcrito no
/// Mac, sem precisar tocar o vídeo. O yt-dlp é da pessoa (Homebrew), não do Kanji: nada é embutido nem baixado por nós.
/// Só o áudio é baixado, e ele é apagado quando a transcrição termina.
enum Link {
    struct Audio: Sendable {
        let arquivo: URL
        let pasta: URL  // temporária: apagar ao terminar
        let titulo: String?
        let idioma: String?  // como o site informa ("en", "pt-BR"), ou nil
    }

    struct Falha: LocalizedError { let errorDescription: String? }

    /// O botão "Transcrever link" da ilha do Kizami posta isto com o link em `object`. O Kizami só mostra o botão
    /// quando o Info.plist do Kanji tem `KanjiRecebeLink`.
    static let pedidoDoKizami = Notification.Name("io.github.henriquebap.kanji.transcreverLink")

    // Um app aberto pelo Finder não tem o PATH do terminal: os lugares do Homebrew, por extenso.
    static let candidatos = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"]

    static var ytdlp: URL? {
        candidatos.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }

    /// Só http(s) com host. O resto (se é vídeo, se existe) o yt-dlp decide.
    static func validar(_ texto: String) -> URL? {
        guard let url = URL(string: texto.trimmingCharacters(in: .whitespacesAndNewlines)),
              let esquema = url.scheme?.lowercased(), ["http", "https"].contains(esquema),
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// O reconhecedor principal pelo idioma que o site informa. Vídeo em inglês com o reconhecedor de português dava
    /// só os trechos que o inglês cobria depois; com o certo desde o início, sai inteiro. Outro idioma ou nenhum: nil,
    /// e vale o dos Ajustes.
    static func reconhecedor(_ idioma: String?) -> String? {
        guard let idioma = idioma?.lowercased() else { return nil }
        if idioma.hasPrefix("pt") { return "pt_BR" }
        if idioma.hasPrefix("en") { return "en_US" }
        return nil
    }

    /// Marca das linhas de progresso no stdout do yt-dlp, que chegam misturadas com as do `--print`.
    static let marca = "kanji-progresso "

    /// "kanji-progresso 1024 309288 NA" (baixado, total, total estimado) → 0,0033. Sem total nem estimativa: nil.
    static func fracao(_ linha: String) -> Double? {
        let campos = linha.dropFirst(marca.count).split(separator: " ").map { Double($0) }
        guard campos.count == 3, let baixado = campos[0], let total = campos[1] ?? campos[2], total > 0 else { return nil }
        return min(1, baixado / total)
    }

    /// A linha de erro do yt-dlp → uma mensagem fixa, sem o link. A ilha é lida por qualquer processo e o `falhar` da
    /// sessão registra a mensagem como pública.
    static func motivo(_ linha: String) -> String {
        if linha.contains("HTTP Error 403") {
            return String(localized: "O site recusou o download. Atualize o yt-dlp no Terminal: brew upgrade yt-dlp")
        }
        if linha.contains("Unsupported URL") { return String(localized: "O yt-dlp não reconhece esse link como um vídeo.") }
        if ["Private video", "unavailable", "removed"].contains(where: { linha.localizedCaseInsensitiveContains($0) }) {
            return String(localized: "O vídeo está indisponível ou é privado.")
        }
        return String(localized: "Não consegui baixar o áudio do link.")
    }

    static func baixar(_ link: URL, aoProgresso: @escaping @Sendable (Double) -> Void) async throws -> Audio {
        guard let ytdlp else {
            throw Falha(errorDescription: String(localized: "Para transcrever um link, instale o yt-dlp no Terminal: brew install yt-dlp"))
        }
        let pasta = FileManager.default.temporaryDirectory.appending(path: "Kanji-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let processo = Process()
        processo.executableURL = ytdlp
        // m4a (AAC): o AVFoundation lê direto, sem ffmpeg. Cada --print sai numa linha: título, idioma, caminho final.
        // "--" antes do link: um link que comece com "-" não vira opção.
        processo.arguments = ["--quiet", "--no-warnings", "--no-playlist", "--no-simulate", "-f", "bestaudio[ext=m4a]",
                              "-o", pasta.appending(path: "audio.%(ext)s").path(percentEncoded: false),
                              "--newline", "--progress", "--progress-template",
                              "download:\(marca)%(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
                              "--print", "title", "--print", "language", "--print", "after_move:filepath",
                              "--", link.absoluteString]
        var ambiente = ProcessInfo.processInfo.environment
        ambiente["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"  // o yt-dlp procura deno e ffmpeg no PATH
        processo.environment = ambiente
        let (saida, erros) = (Pipe(), Pipe())
        processo.standardOutput = saida
        processo.standardError = erros
        let (fim, avisarFim) = AsyncStream.makeStream(of: Int32.self)
        processo.terminationHandler = { avisarFim.yield($0.terminationStatus); avisarFim.finish() }
        // Cancelar (a pessoa parou, ou o app está fechando) encerra o yt-dlp: sem isso ele seguiria baixando órfão.
        return try await withTaskCancellationHandler {
            do {
                try processo.run()
                // Lido enquanto baixa: o progresso vai para a ilha; o resto são as três linhas do --print.
                var linhas: [String] = []
                for try await linha in saida.fileHandleForReading.bytes.lines {
                    if linha.hasPrefix(marca) {
                        if let fracao = fracao(linha) { aoProgresso(fracao) }
                    } else {
                        linhas.append(linha)
                    }
                }
                try Task.checkCancellation()
                var status: Int32 = -1
                for await codigo in fim { status = codigo }
                guard status == 0, linhas.count >= 3, FileManager.default.fileExists(atPath: linhas[2]) else {
                    // A última linha do yt-dlp diz o motivo e costuma citar o link ou o id do vídeo ("Unsupported URL:
                    // https://…", "[youtube] <id>: Private video"): só no log privado. Para a tela e a ilha, mensagem fixa.
                    let linha = String(decoding: erros.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .split(separator: "\n").last.map(String.init) ?? "status \(status)"
                    registro.error("yt-dlp falhou: \(linha, privacy: .private)")
                    throw Falha(errorDescription: motivo(linha))
                }
                registro.notice("áudio do link baixado")
                return Audio(arquivo: URL(filePath: linhas[2]), pasta: pasta, titulo: linhas[0] == "NA" ? nil : linhas[0],
                             idioma: linhas[1] == "NA" ? nil : linhas[1])
            } catch {
                // O yt-dlp sai antes de a pasta sumir: apagada com ele ainda escrevendo, o .part reapareceria.
                if processo.isRunning { processo.terminate(); processo.waitUntilExit() }
                try? FileManager.default.removeItem(at: pasta)
                throw Task.isCancelled ? CancellationError() : error
            }
        } onCancel: {
            processo.terminate()
        }
    }
}
