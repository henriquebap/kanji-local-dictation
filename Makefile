# Build sem SwiftPM: só precisa das Command Line Tools (xcode-select --install).
APP := build/Kanji.app
# Identidade estável mantém as permissões entre builds (scripts/dev-certificate.sh); sem ela, ad-hoc.
IDENTIDADE := $(shell security find-certificate -c "Kanji Dev" >/dev/null 2>&1 && echo "Kanji Dev" || echo -)
SRC := $(wildcard Sources/Kanji/*.swift)
# Interface em pt-BR (chaves no código) e en; sem pt-BR.lproj o macOS mostraria inglês para todo mundo.
TEXTOS := $(wildcard Resources/*.lproj/*.strings)

app: $(APP)

$(APP): $(SRC) $(TEXTOS) Resources/Info.plist Resources/AppIcon.icns
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp Resources/AppIcon.icns "$(APP)/Contents/Resources/"
	cp -R Resources/en.lproj Resources/pt-BR.lproj "$(APP)/Contents/Resources/"
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macosx27.0 $(SRC) -o "$(APP)/Contents/MacOS/Kanji"
	codesign --force --sign "$(IDENTIDADE)" "$(APP)"

run: app
	-pkill -x Kanji
	open "$(APP)"

install: app
	-pkill -x Kanji
	rm -rf /Applications/Kanji.app
	cp -R "$(APP)" /Applications/
	open /Applications/Kanji.app

# Servidor MCP para o Claude Code ler as transcrições (Sources/KanjiMCP). Fora do .app: instalar não reinicia o
# Kanji, então dá para instalar no meio de uma gravação. Registro: README, "Transcripts in Claude Code".
MCP_DESTINO := $(HOME)/Library/Application Support/Kanji/kanji-mcp

build/kanji-mcp: Sources/KanjiMCP/main.swift Sources/Kanji/Transcricao.swift
	mkdir -p build
	swiftc -O -swift-version 6 -target arm64-apple-macosx27.0 $^ -o $@

mcp: build/kanji-mcp
	install -m 755 build/kanji-mcp "$(MCP_DESTINO)"

teste:
	mkdir -p build
	swiftc -parse-as-library -swift-version 6 -target arm64-apple-macosx27.0 Tests/*.swift Sources/Kanji/Correcao.swift Sources/Kanji/Revisao.swift Sources/Kanji/Fusao.swift Sources/Kanji/Historico.swift Sources/Kanji/Aprendizado.swift Sources/Kanji/Transcricao.swift Sources/Kanji/Locutores.swift Sources/Kanji/Notas.swift Sources/Kanji/Pergunta.swift Sources/Kanji/PerguntaNoModelo.swift Sources/Kanji/Streaming.swift Sources/Kanji/Link.swift -o build/teste
	./build/teste

# Release para distribuir fora da App Store: Developer ID + Hardened Runtime + notarização (docs/DISTRIBUTION.md).
DEV_ID ?= Developer ID Application
VERSAO := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
ZIP := build/Kanji-$(VERSAO).zip

dist: $(APP)
	codesign --force --options runtime --timestamp --entitlements Resources/Kanji.entitlements --sign "$(DEV_ID)" "$(APP)"
	ditto -c -k --keepParent "$(APP)" "$(ZIP)"
	xcrun notarytool submit "$(ZIP)" --keychain-profile kanji --wait
	xcrun stapler staple "$(APP)"
	ditto -c -k --keepParent "$(APP)" "$(ZIP)"  # de novo, agora com o ticket grampeado
	shasum -a 256 "$(ZIP)"

# Release gratuito, sem Apple Developer Program: o zip sai assinado com o certificado "Kanji Dev"
# (scripts/dev-certificate.sh). Com a mesma assinatura em todas as versões, quem atualiza mantém as permissões.
zip: $(APP)
	@[ "$(IDENTIDADE)" != "-" ] || echo "aviso: sem o certificado Kanji Dev o zip sai com assinatura ad-hoc e quem atualizar terá de liberar Microfone e Acessibilidade de novo"
	ditto -c -k --keepParent "$(APP)" "$(ZIP)"
	shasum -a 256 "$(ZIP)"

clean:
	rm -rf build

.PHONY: app run install mcp teste zip dist clean
