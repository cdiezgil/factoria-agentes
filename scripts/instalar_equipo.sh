#!/bin/bash
# Instala el equipo de agentes en un Mac (portátil de empresa incluido: sin brew ni sudo).
#
# Requisitos: tener en ~/Projects las carpetas "factoria-agentes" (esta) y "pi-equipo",
# y Node.js 22.19+ instalado con nvm. Se puede ejecutar varias veces sin duplicar nada.
#
# Uso: bash ~/Projects/factoria-agentes/scripts/instalar_equipo.sh [--perfil jira-bitbucket|github]
set -u
FACTORIA="$(cd "$(dirname "$0")/.." && pwd)"
PI_EQUIPO="$(cd "$FACTORIA/.." && pwd)/pi-equipo"
PERFIL="jira-bitbucket"
[ "${1:-}" = "--perfil" ] && PERFIL="${2:-jira-bitbucket}"
ZSHENV="$HOME/.zshenv"
ok()  { echo "  [ok] $*"; }
mal() { echo "  [!!] $*"; }
pregunta() { local v; read -r -p "  $1 [$2]: " v; echo "${v:-$2}"; }

echo "== 1. Node.js"
if ! command -v node >/dev/null; then
  mal "Falta Node.js. Instálalo con nvm (https://github.com/nvm-sh/nvm) y 'nvm install 24', y repite."; exit 1
fi
NODE_MAJOR=$(node -p 'process.versions.node.split(".")[0]')
[ "$NODE_MAJOR" -ge 22 ] && ok "node $(node -v)" || { mal "Node $(node -v) es antiguo: 'nvm install 24'"; exit 1; }
PREFIX=$(npm config get prefix)
case "$PREFIX" in "$HOME"*) ok "npm instala en tu usuario ($PREFIX)" ;; *) mal "npm instala en $PREFIX (necesitaría sudo): usa Node de nvm"; exit 1 ;; esac

echo "== 2. Certificados de la empresa (inspección SSL)"
CERT_LINEA=""
# Se prueba contra el registro de npm: algunos dominios (p. ej. pi.dev) los bloquea la red de la empresa
prueba() { node "$@" -e "fetch('https://registry.npmjs.org/').then(()=>process.exit(0)).catch(e=>{console.error('    ('+(e.cause&&e.cause.code||e.message)+')');process.exit(1)})"; }
if prueba 2>/dev/null; then ok "Node ya confía en los certificados"
elif prueba --use-system-ca 2>/dev/null; then CERT_LINEA='export NODE_OPTIONS="--use-system-ca"'; export NODE_OPTIONS="--use-system-ca"; ok "con --use-system-ca"
else
  B="$HOME/.corp-ca-bundle.pem"
  security find-certificate -a -p /Library/Keychains/System.keychain /System/Library/Keychains/SystemRootCertificates.keychain > "$B" 2>/dev/null
  if NODE_EXTRA_CA_CERTS="$B" prueba; then CERT_LINEA="export NODE_EXTRA_CA_CERTS=\"$B\""; export NODE_EXTRA_CA_CERTS="$B"; ok "con el llavero exportado a $B"
  else mal "Node no consigue conectar por HTTPS: revisa proxy/certificados con IT"; exit 1; fi
fi

echo "== 3. Pi"
if command -v pi >/dev/null; then ok "pi $(pi --version 2>/dev/null)"
else npm install -g --ignore-scripts @earendil-works/pi-coding-agent >/dev/null 2>&1 && ok "pi instalado" || { mal "no pude instalar pi con npm"; exit 1; }; fi

echo "== 4. pi-equipo"
[ -d "$PI_EQUIPO/src" ] || { mal "No encuentro $PI_EQUIPO (clónalo o descomprímelo junto a factoria-agentes)"; exit 1; }
if pi list 2>/dev/null | grep -q "pi-equipo"; then ok "ya instalado"; else pi install "$PI_EQUIPO" >/dev/null && ok "instalado"; fi

echo "== 5. Tu identidad para los agentes"
USUARIO="${EQUIPO_USUARIO:-$(pregunta "Usuario (para tu etiqueta agentes-<usuario>)" "$(id -un)")}"
EMAIL="${EQUIPO_EMAIL:-$(pregunta "Email corporativo (para asignarte tareas en Jira)" "$(git config --global user.email 2>/dev/null)")}"
ok "etiqueta: agentes-$USUARIO · email: $EMAIL"

echo "== 6. Entorno (~/.zshenv)"
touch "$ZSHENV"
if grep -q "# >>> equipo de agentes" "$ZSHENV"; then
  # Sustituye el bloque anterior
  awk '/# >>> equipo de agentes/{s=1} !s{print} /# <<< equipo de agentes/{s=0}' "$ZSHENV" > "$ZSHENV.tmp" && mv "$ZSHENV.tmp" "$ZSHENV"
fi
{
  echo "# >>> equipo de agentes (instalar_equipo.sh)"
  echo "export PATH=\"\$HOME/.azure-cli-env/bin:\$HOME/.local/bin:$FACTORIA/$PERFIL:\$PATH\""
  echo "export PI_EQUIPO_DIR=\"$FACTORIA\""
  echo "export EQUIPO_PERFIL=\"$PERFIL\""
  echo "export EQUIPO_USUARIO=\"$USUARIO\""
  echo "export EQUIPO_EMAIL=\"$EMAIL\""
  [ -n "$CERT_LINEA" ] && echo "$CERT_LINEA"
  echo "# <<< equipo de agentes"
} >> "$ZSHENV"
ok "bloque actualizado en $ZSHENV"

echo "== 7. Comandos 'equipo' y 'nuevo-proyecto'"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/bash\nexec "%s/scripts/start_t3.sh" "$@"\n' "$FACTORIA" > "$HOME/.local/bin/equipo"
printf '#!/bin/bash\nexec "%s/scripts/nuevo-proyecto.sh" "$@"\n' "$FACTORIA" > "$HOME/.local/bin/nuevo-proyecto"
chmod +x "$HOME/.local/bin/equipo" "$HOME/.local/bin/nuevo-proyecto"
ok "~/.local/bin/equipo y ~/.local/bin/nuevo-proyecto"

echo "== 8. T3 Code"
if command -v t3 >/dev/null || [ -x "$HOME/.local/bin/t3" ]; then ok "t3 instalado"
elif curl -fsSL https://t3.codes/install.sh | sh >/dev/null 2>&1; then ok "t3 instalado"
else mal "no pude instalar t3: 'equipo' usará npx t3@latest"; fi

echo "== 9. Herramientas del perfil $PERFIL"
if [ "$PERFIL" = "jira-bitbucket" ]; then
  command -v acli >/dev/null && { acli jira auth status >/dev/null 2>&1 && ok "acli autenticado" || mal "acli sin sesión: 'acli jira auth login'"; } \
    || mal "Falta acli (Atlassian CLI): descárgalo de developer.atlassian.com/cloud/acli y déjalo en ~/.local/bin"
  [ -s "$HOME/.bitbucket_token" ] && ok "~/.bitbucket_token" || mal "Falta ~/.bitbucket_token (token de Bitbucket con permisos repository + pullrequest; chmod 600)"
else
  command -v gh >/dev/null && { gh auth status >/dev/null 2>&1 && ok "gh autenticado" || mal "gh sin sesión: 'gh auth login'"; } || mal "Falta gh (GitHub CLI)"
fi

echo "== 10. Azure AI Foundry"
bash "$FACTORIA/scripts/instalar_foundry.sh" | sed 's/^/  /'

echo
echo "Listo. Abre una Terminal NUEVA y, en la carpeta de tu proyecto:"
echo "  nuevo-proyecto <carpeta> --perfil $PERFIL ...   (una vez por proyecto)"
echo "  equipo                                          (arranca T3)"
