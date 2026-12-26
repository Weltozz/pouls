#!/bin/bash
# Mesure de Pouls. Comparaison facultative avec le processus nommé par AUTRE.
#
#   scripts/mesure.sh              moyenne sur 300 secondes
#   DUREE=60 scripts/mesure.sh     mesure plus courte
#   PID=1234 scripts/mesure.sh     si plusieurs Pouls tournent
#
# Le pourcentage vient du temps de calcul cumulé des processus (ps), lu au début et à la
# fin : `top` tronque au dixième de pour cent, trop grossier pour un objectif de 0,3 %.
# Pouls reçoit deux fois le signal SIGUSR1, qui lui fait écrire ses compteurs dans le
# journal : ils prouvent qu'il a travaillé pendant toute la mesure. Aucun signal n'est
# envoyé à l'autre application. Résultats dans build/mesure/ (ou dans $SORTIE).
set -euo pipefail

# Décimales avec un point : dans une langue à virgule, awk lirait « 01.55 » comme 1.
export LC_ALL=C

RACINE="$(cd "$(dirname "$0")/.." && pwd)"
DUREE="${DUREE:-300}"
AUTRE="${AUTRE:-}"
SORTIE="${SORTIE:-$RACINE/build/mesure}"

echec() {
	echo "$1" >&2
	exit 1
}

if [ -z "${PID:-}" ]; then
	CANDIDATS="$(pgrep -x -U "$(id -u)" Pouls || true)"
	[ -n "$CANDIDATS" ] || echec "Pouls ne tourne pas."
	[ "$(wc -l <<< "$CANDIDATS")" -eq 1 ] || echec "Plusieurs Pouls tournent, choisir avec PID= : $(tr '\n' ' ' <<< "$CANDIDATS")"
	PID="$CANDIDATS"
fi
EXECUTABLE="$(ps -o comm= -p "$PID" || true)"
case "$EXECUTABLE" in
	*/Contents/MacOS/Pouls) ;;
	*) echec "Le processus $PID n'est pas Pouls : ${EXECUTABLE:-absent}" ;;
esac
PID_AUTRE=""
if [ -n "$AUTRE" ]; then
	PID_AUTRE="$(pgrep -x "$AUTRE" | head -1 || true)"
	[ -n "$PID_AUTRE" ] || echo "« $AUTRE » ne tourne pas : mesure de Pouls seul." >&2
fi
mkdir -p "$SORTIE"
rm -f "$SORTIE/resume.txt"

# Temps de calcul cumulé d'un processus, en secondes (« minutes:secondes » ou « heures:… »).
calcul() {
	ps -o time= -p "$1" | awk '{ n = split($1, c, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + c[i]; printf "%.2f", s }'
}

alimentation() {
	pmset -g batt | awk -F"'" 'NR == 1 { source = $2 } match($0, /[0-9]+%/) { niveau = substr($0, RSTART, RLENGTH) } END { print source, niveau }'
}

compteurs() {
	/usr/bin/log show --last 2m --style compact --predicate "processIdentifier == $PID AND category == \"diagnostic\"" 2>/dev/null |
		grep "Relevés du processeur" | tail -1
}

# Extrait le nombre écrit après un libellé. Pouls sépare les milliers par une espace fine
# insécable (U+202F), retirée d'abord : sinon « 1 352 » serait lu 1.
ESPACE_FINE=$'\xe2\x80\xaf'
nombre() {
	sed -nE "s/.*$1 : ([0-9]+).*/\1/p" <<< "${2//$ESPACE_FINE/}"
}

kill -USR1 "$PID"; sleep 2; AVANT="$(compteurs || true)"
[ -n "$AVANT" ] || echec "Pouls n'a pas répondu à SIGUSR1."
SECTEUR="$(alimentation)"
echo "Mesure sur $DUREE s : Pouls (pid $PID)${PID_AUTRE:+, $AUTRE (pid $PID_AUTRE)}"

T0="$(perl -MTime::HiRes=time -e 'printf "%.2f", time')"
P0="$(calcul "$PID" || true)"; A0="$([ -z "$PID_AUTRE" ] || calcul "$PID_AUTRE" || true)"
sleep "$DUREE"
P1="$(calcul "$PID" || true)"; A1="$([ -z "$PID_AUTRE" ] || calcul "$PID_AUTRE" || true)"
T1="$(perl -MTime::HiRes=time -e 'printf "%.2f", time')"
[ "$(ps -o comm= -p "$PID" || true)" = "$EXECUTABLE" ] || echec "Pouls s'est arrêté pendant la mesure."
if [ -n "$PID_AUTRE" ] && { [ -z "$A0" ] || [ -z "$A1" ]; }; then
	echo "« $AUTRE » s'est arrêté pendant la mesure : résultat de Pouls seul." >&2
	PID_AUTRE=""
fi

kill -USR1 "$PID"; sleep 2; APRES="$(compteurs || true)"
[ -n "$APRES" ] && [ "$APRES" != "$AVANT" ] || echec "Pouls n'a pas répondu à SIGUSR1 à la fin de la mesure."

part() {
	awk -v a="$1" -v b="$2" -v d="$(echo "$T1 - $T0" | bc)" 'BEGIN { printf "%.2f %% d'"'"'un cœur (%.2f s de calcul en %.0f s)", (b - a) / d * 100, b - a, d }'
}

empreinte() {
	footprint -f bytes -p "$1" 2>/dev/null |
		awk '/Footprint:/ { for (i = 1; i < NF; i++) if ($i == "Footprint:") { printf "%.1f Mo", $(i + 1) / 1048576; exit } }'
}

RELEVES=$(($(nombre "Relevés du processeur" "$APRES") - $(nombre "Relevés du processeur" "$AVANT")))
SUSPENSIONS=$(($(nombre "Suspensions" "$APRES") - $(nombre "Suspensions" "$AVANT")))
DIRECTS=$(($(nombre "Mises à jour directes" "$APRES") - $(nombre "Mises à jour directes" "$AVANT")))
COMPLETS=$(($(nombre "passages complets" "$APRES") - $(nombre "passages complets" "$AVANT")))
INTERVALLE="$(nombre "Réglages : intervalle" "${APRES//intervalle /intervalle : }")"
STYLE="$(sed -nE 's/.*, style ([a-z]+).*/\1/p' <<< "$APRES")"

{
	echo "Mesure du $(date '+%Y-%m-%d %H:%M:%S'), moyenne sur $DUREE s, alimentation : $SECTEUR"
	echo "$EXECUTABLE (pid $PID), $(sed -nE 's/.*(Pouls [0-9.]+ \([^)]*\)).*/\1/p' <<< "$APRES")"
	echo
	printf '%-22s %s, empreinte %s\n' "Pouls" "$(part "$P0" "$P1")" "$(empreinte "$PID")"
	if [ -n "$PID_AUTRE" ]; then
		printf '%-22s %s, empreinte %s\n' "$AUTRE" "$(part "$A0" "$A1")" "$(empreinte "$PID_AUTRE")"
	fi
	echo
	echo "Pouls pendant la mesure : style $STYLE, intervalle $INTERVALLE s, $RELEVES relevés, $DIRECTS mises à jour directes, $COMPLETS passages complets, $SUSPENSIONS suspension(s)"
	ATTENDUS=$((DUREE / ${INTERVALLE:-2}))
	if [ "$SUSPENSIONS" -ne 0 ] || [ $((RELEVES * 10)) -lt $((ATTENDUS * 9)) ]; then
		echo "MESURE NON VALABLE : $ATTENDUS relevés attendus. Pouls a été suspendu (écran éteint, session verrouillée ou élément caché)."
	fi
} | tee "$SORTIE/resume.txt"
