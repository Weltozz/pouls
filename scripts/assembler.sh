#!/bin/bash
# Compile Pouls en mode optimisé, assemble le paquet d'application et le signe.
#
#   scripts/assembler.sh                     -> build/Pouls.app, bac à sable actif
#   NOM=PoulsDev IDENTIFIANT=local.pouls.dev BAC_A_SABLE=0 scripts/assembler.sh
#                                            -> variante de développement, sans bac à sable
#
# Signature ad hoc uniquement (`codesign -s -`) : aucune identité du trousseau n'est utilisée.
# Elle change à chaque compilation, et macOS lie le conteneur du bac à sable à la signature :
# les variantes de développement prennent donc un autre identifiant et se passent de bac à sable.
set -euo pipefail

RACINE="$(cd "$(dirname "$0")/.." && pwd)"
NOM="${NOM:-Pouls}"
IDENTIFIANT="${IDENTIFIANT:-local.pouls.Pouls}"
BAC_A_SABLE="${BAC_A_SABLE:-1}"
VERSION="1.0.0"
# Numéro de compilation : le nombre de commits. Il dit quel code tourne (menu Diagnostic).
COMPILATION="$(git -C "$RACINE" rev-list --count HEAD 2>/dev/null || echo 0)"
# Commit exact, signalé s'il ne contient pas tout ce qui est compilé.
REVISION="$(git -C "$RACINE" rev-parse --short HEAD 2>/dev/null || echo inconnue)"
if [ -n "$(git -C "$RACINE" status --porcelain -- Package.swift Sources Resources 2>/dev/null)" ]; then
	REVISION="$REVISION modifiée"
	echo "Attention : des sources modifiées ne sont pas dans le commit." >&2
fi

echec() {
	echo "$1" >&2
	exit 2
}

case "$NOM" in
	*[!A-Za-z0-9]*|"") echec "NOM invalide : lettres et chiffres seulement" ;;
esac
case "$IDENTIFIANT" in
	*[!A-Za-z0-9.-]*|"") echec "IDENTIFIANT invalide" ;;
esac
# Toute autre valeur est refusée : une faute de frappe ne doit pas retirer la protection.
case "$BAC_A_SABLE" in
	1) HABILITATIONS="$RACINE/Resources/Pouls.entitlements" ;;
	0) HABILITATIONS="$RACINE/Resources/SansBacASable.entitlements" ;;
	*) echec "BAC_A_SABLE vaut 0 ou 1" ;;
esac
if [ "$BAC_A_SABLE" = "0" ] && [ "$IDENTIFIANT" = "local.pouls.Pouls" ]; then
	echec "Sans bac à sable, choisir un autre IDENTIFIANT que celui de la version finale"
fi

PAQUET="$RACINE/build/$NOM.app"
EXECUTABLE="$PAQUET/Contents/MacOS/Pouls"

swift build --package-path "$RACINE" -c release
BINAIRE="$(swift build --package-path "$RACINE" -c release --show-bin-path)/Pouls"

rm -rf "$PAQUET"
mkdir -p "$PAQUET/Contents/MacOS"
cp "$BINAIRE" "$EXECUTABLE"

# Retire la table de débogage (elle contient les chemins des sources) et les chemins de
# recherche de bibliothèques ajoutés par le compilateur, dont rien ne se sert.
strip -S "$EXECUTABLE" 2>/dev/null
otool -l "$EXECUTABLE" | awk '/LC_RPATH/ { suivant = 1 } suivant && $1 == "path" { print $2; suivant = 0 }' |
	while read -r chemin; do
		install_name_tool -delete_rpath "$chemin" "$EXECUTABLE" 2>/dev/null
	done
ETRANGERES="$(otool -L "$EXECUTABLE" | awk 'NR > 1 { print $1 }' | grep -vE '^(/System/Library/|/usr/lib/)' || true)"
[ -z "$ETRANGERES" ] || echec "Bibliothèque hors du système : $ETRANGERES"

sed -e "s/__IDENTIFIANT__/$IDENTIFIANT/" -e "s/__VERSION__/$VERSION/" -e "s/__COMPILATION__/$COMPILATION/" -e "s/__REVISION__/$REVISION/" \
	"$RACINE/Resources/Info.plist" > "$PAQUET/Contents/Info.plist"
plutil -lint "$PAQUET/Contents/Info.plist" > /dev/null

# « runtime » active le « hardened runtime ». Pas d'horodatage : il demanderait le réseau.
codesign --force --sign - --options runtime --timestamp=none \
	--identifier "$IDENTIFIANT" --entitlements "$HABILITATIONS" "$PAQUET"
"$RACINE/scripts/verifier.sh" "$PAQUET" "$IDENTIFIANT" "$BAC_A_SABLE"
echo "Paquet : $PAQUET ($VERSION, compilation $COMPILATION, $REVISION)"
