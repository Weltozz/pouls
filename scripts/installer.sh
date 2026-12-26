#!/bin/bash
# Remplace ~/Applications/Pouls.app par build/Pouls.app, après contrôle de la signature.
# Ne lance pas l'application : voir la commande affichée à la fin.
set -euo pipefail
export LC_ALL=C

RACINE="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$RACINE/build/Pouls.app"
CIBLE="$HOME/Applications/Pouls.app"
NOUVEAU="$HOME/Applications/.Pouls.app.nouveau"

"$RACINE/scripts/verifier.sh" "$SOURCE"

mkdir -p "$HOME/Applications"
rm -rf "$NOUVEAU"
ditto "$SOURCE" "$NOUVEAU"

# Seule l'instance installée est arrêtée, reconnue à son chemin complet.
for pid in $(pgrep -x -U "$(id -u)" Pouls || true); do
	if [ "$(ps -o comm= -p "$pid")" = "$CIBLE/Contents/MacOS/Pouls" ]; then
		echo "Arrêt de l'instance installée (pid $pid)"
		kill -TERM "$pid"
		for _ in 1 2 3 4 5 6 7 8 9 10; do
			kill -0 "$pid" 2>/dev/null || break
			sleep 0.5
		done
		if kill -0 "$pid" 2>/dev/null; then
			rm -rf "$NOUVEAU"
			echo "L'instance installée (pid $pid) ne s'est pas arrêtée : rien n'a été remplacé." >&2
			exit 1
		fi
	fi
done

# Une seule instance tourne à la fois : si une autre reste ouverte, la version installée se
# retirerait à son lancement.
RESTANTES="$(pgrep -x -U "$(id -u)" Pouls || true)"
if [ -n "$RESTANTES" ]; then
	echo "Attention : Pouls tourne encore depuis un autre emplacement, à quitter avant d'ouvrir la version installée :" >&2
	ps -o pid=,comm= -p "$(paste -sd, - <<< "$RESTANTES")" >&2
fi

rm -rf "$CIBLE"
mv "$NOUVEAU" "$CIBLE"
"$RACINE/scripts/verifier.sh" "$CIBLE"
echo "Installé : $CIBLE"
echo "Lancer : open \"$CIBLE\""
