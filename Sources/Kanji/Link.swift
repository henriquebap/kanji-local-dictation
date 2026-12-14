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

    static func baixar(_ link: URL) async throws -> Audio {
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
                              "--print", "title", "--print", "language", "--print", "after_move:filepath",
                              "--", link.absoluteString]
        var ambiente = ProcessInfo.processInfo.environment
        ambiente["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"  // o yt-dlp procura deno e ffmpeg no PATH
        processo.environment = ambiente
        let (saida, erros) = (Pipe(), Pipe())
        processo.standardOutput = saida
        processo.standardError = erros
        let status: Int32 = try await withCheckedThrowingContinuation { continuacao in
            processo.terminationHandler = { continuacao.resume(returning: $0.terminationStatus) }
            do { try processo.run() } catch { continuacao.resume(throwing: error) }
        }
        let linhas = String(decoding: saida.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n").map(String.init)
        guard status == 0, linhas.count >= 3, FileManager.default.fileExists(atPath: linhas[2]) else {
            try? FileManager.default.removeItem(at: pasta)
            // A última linha do yt-dlp diz o motivo ("Video unavailable", "Private video"). Pode citar o link: privado no log.
            let motivo = String(decoding: erros.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .split(separator: "\n").last.map(String.init) ?? "status \(status)"
            registro.error("yt-dlp falhou: \(motivo, privacy: .private)")
            throw Falha(errorDescription: String(localized: "Não consegui baixar o áudio do link: \(motivo)"))
        }
        registro.notice("áudio do link baixado")
        return Audio(arquivo: URL(filePath: linhas[2]), pasta: pasta, titulo: linhas[0] == "NA" ? nil : linhas[0],
                     idioma: linhas[1] == "NA" ? nil : linhas[1])
    }
}
