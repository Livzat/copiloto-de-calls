#!/bin/bash
# Compila o Copiloto de Calls e monta o app em dist/.
#
#   ./build.sh            monta dist/Copiloto de Calls.app e dist/Copiloto-de-Calls.zip
#   ./build.sh instalar   monta e copia para a pasta Aplicativos
#
# Precisa de: macOS 26+ e as ferramentas de linha de comando do Xcode (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

NOME="Copiloto de Calls"
SCRATCH="$HOME/Library/Caches/copiloto-de-calls-build"   # arquivos de compilação fora da pasta do projeto
swift build -c release --scratch-path "$SCRATCH"

APP="dist/$NOME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$SCRATCH/release/CopilotoDeCalls" "$APP/Contents/MacOS/CopilotoDeCalls"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Tira atributos extras do Mac (senão a assinatura quebra fora do Finder).
xattr -cr "$APP"
# Assinatura simples (sem conta paga da Apple). Na 1ª abertura o Mac avisa: ver o README.
codesign --force --sign - "$APP"

(cd dist && rm -f Copiloto-de-Calls.zip && ditto -c -k --norsrc --noextattr --keepParent "$NOME.app" Copiloto-de-Calls.zip)
echo "Pronto: $APP"
echo "Zip para distribuir: dist/Copiloto-de-Calls.zip"

if [ "${1:-}" = "instalar" ]; then
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  osascript -e "quit app \"$NOME\"" 2>/dev/null || true
  sleep 1
  rm -rf "$DEST/$NOME.app"
  cp -R "$APP" "$DEST/"
  echo "Instalado em $DEST/$NOME.app"
  open "$DEST/$NOME.app"
fi
