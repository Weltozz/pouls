#!/bin/bash
# Contrôle la signature d'un paquet, dans le paquet lui-même et non d'après la commande
# qui l'a construit : intégrité, identifiant, « hardened runtime », habilitations.
#
#   scripts/verifier.sh PAQUET [IDENTIFIANT] [BAC_A_SABLE]
set -euo pipefail
export LC_ALL=C

PAQUET="$1"
IDENTIFIANT="${2:-local.pouls.Pouls}"
BAC_A_SABLE="${3:-1}"

echec() {
	echo "$PAQUET : $1" >&2
	exit 1
}

codesign --verify --strict "$PAQUET" || echec "signature invalide"
DETAILS="$(codesign -dvv "$PAQUET" 2>&1)"
grep -qx "Identifier=$IDENTIFIANT" <<< "$DETAILS" || echec "identifiant inattendu"
grep -qE '^CodeDirectory .*flags=.*\(adhoc,runtime\)' <<< "$DETAILS" || echec "signature ad hoc ou « hardened runtime » absents"

HABILITATIONS="$(codesign -d --entitlements - --xml "$PAQUET" 2>/dev/null || true)"
CLES="$(grep -oE '<key>[^<]*</key>' <<< "$HABILITATIONS" | sed -E 's/<\/?key>//g' || true)"
if [ "$BAC_A_SABLE" = "1" ]; then
	[ "$CLES" = "com.apple.security.app-sandbox" ] || echec "habilitations inattendues : ${CLES:-aucune}"
	# La valeur compte autant que la clé : à « false », l'application tourne sans protection.
	grep -qF '<key>com.apple.security.app-sandbox</key><true/>' <<< "$(tr -d '[:space:]' <<< "$HABILITATIONS")" ||
		echec "le bac à sable est déclaré mais désactivé"
	echo "Signature vérifiée : $IDENTIFIANT, ad hoc, hardened runtime, bac à sable actif, aucune autre habilitation"
else
	[ -z "$CLES" ] || echec "habilitations inattendues : $CLES"
	echo "Signature vérifiée : $IDENTIFIANT, ad hoc, hardened runtime, SANS bac à sable"
fi
