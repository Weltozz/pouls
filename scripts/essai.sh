#!/bin/bash
# Essai accéléré : rejoue le chemin de mise à jour et de dessin de la production et
# relève la mémoire de l'extérieur, au début, au milieu et à la fin.
#
#   scripts/essai.sh                          500 000 passages sur build/Pouls.app
#   PASSAGES=20000 scripts/essai.sh           essai court
#   PAQUET=build/Autre.app scripts/essai.sh   autre paquet
#   BINAIRE=.build/debug/Pouls TRACES=1 PASSAGES=6000 scripts/essai.sh
#       version de débogage avec les piles d'allocation : leaks peut alors dire d'où
#       vient chaque bloc (impossible sur la version signée « hardened runtime »).
#
# Les résultats sont écrits dans build/essai/ (ou dans $SORTIE). Outils utilisés, en
# lecture seule sur le processus d'essai : footprint et leaks. Pendant l'essai, une
# autre instance du même paquet ne peut pas démarrer (une seule instance à la fois).
set -euo pipefail
export LC_ALL=C

RACINE="$(cd "$(dirname "$0")/.." && pwd)"
PASSAGES="${PASSAGES:-500000}"
PAQUET="${PAQUET:-$RACINE/build/Pouls.app}"
BINAIRE="${BINAIRE:-$PAQUET/Contents/MacOS/Pouls}"
SORTIE="${SORTIE:-$RACINE/build/essai}"
JOURNAL="$SORTIE/essai.txt"

echec() {
	echo "$1" >&2
	exit 1
}

case "$PASSAGES" in
	*[!0-9]*|""|?????????*) echec "PASSAGES doit être un entier entre 1000 et 50000000" ;;
esac
[ "$PASSAGES" -ge 1000 ] && [ "$PASSAGES" -le 50000000 ] || echec "PASSAGES doit être entre 1000 et 50000000"
[ -x "$BINAIRE" ] || echec "Exécutable introuvable : $BINAIRE (lancer « make app »)"
mkdir -p "$SORTIE"
rm -f "$SORTIE"/footprint-*.txt "$SORTIE"/leaks-*.txt "$SORTIE/resume.txt"
: > "$JOURNAL"

if [ "${TRACES:-0}" = "1" ]; then
	export MallocStackLogging=lite
fi
DEBUT=$(date +%s)
"$BINAIRE" --essai "$PASSAGES" --jalons > "$JOURNAL" 2>&1 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true' EXIT
echo "Essai lancé : pid $PID, $PASSAGES passages, journal $JOURNAL"

attendre() {
	until grep -q "^$1" "$JOURNAL"; do
		if ! kill -0 "$PID" 2>/dev/null && ! grep -q "^$1" "$JOURNAL"; then
			cat "$JOURNAL" >&2
			echec "Le processus s'est arrêté avant « $1 »"
		fi
		sleep 1
	done
}

octets() {
	awk '/Footprint:/ { for (i = 1; i < NF; i++) if ($i == "Footprint:") { print $(i + 1); exit } }' "$1"
}

enMo() {
	awk -v o="$1" 'BEGIN { printf "%.2f Mo", o / 1048576 }'
}

nombreDeFuites() {
	sed -nE 's/^Process [0-9]+: ([0-9]+) leaks? for .*/\1/p' "$1" | head -1
}

# Relevés d'un jalon. Le processus est en pause : il ne fait rien pendant qu'on l'observe.
relever() {
	attendre "JALON $1 "
	sleep 3
	footprint -p "$PID" > "$SORTIE/footprint-$1.txt" 2>&1 || true
	footprint -f bytes -p "$PID" > "$SORTIE/footprint-$1-octets.txt" 2>&1 || true
	[ -n "$(octets "$SORTIE/footprint-$1-octets.txt")" ] || echec "footprint n'a rien rendu au jalon $1"
	leaks "$PID" > "$SORTIE/leaks-$1.txt" 2>&1 || true
	[ -n "$(nombreDeFuites "$SORTIE/leaks-$1.txt")" ] || echec "leaks n'a rien rendu au jalon $1"
	echo "$1 : $(enMo "$(octets "$SORTIE/footprint-$1-octets.txt")") (footprint), $(nombreDeFuites "$SORTIE/leaks-$1.txt") blocs signalés par leaks"
}

attendre "JALON debut "
# Les frameworks d'Apple finissent de s'initialiser dans les vingt premières secondes.
while [ $(($(date +%s) - DEBUT)) -lt 30 ]; do sleep 1; done
relever debut
kill -USR2 "$PID"
relever milieu
kill -USR2 "$PID"
relever fin
kill -USR2 "$PID"
attendre "RESULTAT "
wait "$PID" 2>/dev/null || true
trap - EXIT

# Pente d'une grandeur en fonction du nombre de passages, par les moindres carrés, sur les
# relevés pris après le premier quart de l'essai. Tous tombent sur les mêmes réglages.
pente() {
	awk -v champ="$1" -v passages="$PASSAGES" -v unite="$2" '
		$1 == "PROGRES" {
			split("", v)
			for (i = 2; i <= NF; i++) { split($i, c, "="); v[c[1]] = c[2] }
			# Une grandeur absente vaudrait 0 partout : la pente paraîtrait parfaite.
			if (v[champ] + 0 <= 0) { absent = 1; next }
			if (v["passages"] * 4 >= passages) { n++; x[n] = v["passages"]; y[n] = v[champ]; sx += x[n]; sy += y[n] }
		}
		END {
			if (absent) { print "NON MESURÉE : grandeur absente ou illisible dans le journal"; exit }
			if (n < 4) { print "trop peu de relevés"; exit }
			mx = sx / n; my = sy / n
			for (i = 1; i <= n; i++) { sxx += (x[i] - mx) ^ 2; sxy += (x[i] - mx) * (y[i] - my) }
			a = sxy / sxx
			for (i = 1; i <= n; i++) r += (y[i] - my - a * (x[i] - mx)) ^ 2
			e = sqrt(r / (n - 2) / sxx)
			# 90 jours à un relevé toutes les 2 secondes : 3 888 000 passages.
			printf "%+.4f ± %.4f %s par passage (%d relevés) ; borne haute sur 90 jours : %+.2f %s\n", a, 2 * e, unite, n, \
				(a + 2 * e) * 3888000 / (unite == "octet" ? 1048576 : 1), (unite == "octet" ? "Mo" : unite "s")
		}' "$JOURNAL"
}

{
	echo "Essai accéléré de Pouls : $PASSAGES passages"
	echo "$BINAIRE"
	echo "Alimentation : $(pmset -g batt | sed -nE "1s/.*'(.*)'.*/\1/p")"
	echo
	grep -E "^(ESSAI|ATTENTION|RESULTAT)" "$JOURNAL"
	echo
	echo "Relevés de l'extérieur (footprint et leaks) :"
	for jalon in debut milieu fin; do
		printf '  %-7s %s, %s blocs signalés par leaks\n' "$jalon" \
			"$(enMo "$(octets "$SORTIE/footprint-$jalon-octets.txt")")" "$(nombreDeFuites "$SORTIE/leaks-$jalon.txt")"
	done
	echo
	echo "Relevés internes, à la fin de chaque vingtième de l'essai :"
	grep -E "^(DEPART|PROGRES)" "$JOURNAL" | sed 's/^/  /'
	echo
	echo "Pentes après le premier quart de l'essai (± deux erreurs types) :"
	echo "  empreinte   $(pente empreinte_octets octet)"
	echo "  tas         $(pente tas_octets octet)"
	echo "  blocs       $(pente tas_blocs bloc)"
	echo "  ports Mach  $(pente ports port)"
	echo
	echo "Racines des blocs signalés par leaks à la fin :"
	# Aucun filtre par type : un cycle venu du code de Pouls doit apparaître ici.
	RACINES="$(grep -E '^ {6}[0-9]+ \([^)]*\) ROOT (CYCLE|LEAK)' "$SORTIE/leaks-fin.txt" || true)"
	sed -E 's/^ */  /' <<< "${RACINES:-      aucune}" | cut -c1-150
	SOMME="$(awk '{ s += $1 } END { print s + 0 }' <<< "$RACINES")"
	TOTAL="$(nombreDeFuites "$SORTIE/leaks-fin.txt")"
	[ "$SOMME" = "$TOTAL" ] || echo "  ATTENTION : ces racines totalisent $SOMME blocs, leaks en annonce $TOTAL (voir leaks-fin.txt)"
} | tee "$SORTIE/resume.txt"
