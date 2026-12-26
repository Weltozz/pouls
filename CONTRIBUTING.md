# Contribuer à Pouls

Les contributions en français et en anglais sont bienvenues.

## Signaler un problème

Indique la version de macOS, la version de Pouls, le type de Mac (portable ou bureau), les réglages concernés et les étapes pour reproduire le problème. Précise ce que tu attendais et ce que tu as observé.

Pour un problème visuel, utilise si possible un rendu hors écran avec des valeurs fictives. Évite les captures de tout le bureau. Retire les chemins personnels, noms de compte, numéros de série et autres identifiants. Ne joins pas de journal brut, de rapport mémoire complet ni de fichier de préférences.

## Proposer une modification

1. Crée une branche pour un changement ciblé. Garde le calcul dans `PoulsCore` et le rendu dans `PoulsUI`.
2. Ajoute un test reproductible. Pour les vues, les helpers de [RenderingSupport.swift](Tests/PoulsUITests/RenderingSupport.swift) dessinent en mémoire.
3. Lance `make test` et `make app`. Le script de construction vérifie la signature et les habilitations du paquet. Sur un Mac sans batterie, certains tests matériels sont ignorés.
4. Décris le changement et les vérifications dans la pull request. Ne joins ni paquet compilé ni données de mesure locales.

## Mesurer un changement

- `make essai` utilise le paquet déjà construit. Quitte Pouls avant cet essai accéléré. Pour une passe courte, utilise `PASSAGES=20000 make essai`.
- `DUREE=60 make mesure` observe une instance de Pouls déjà ouverte pendant une minute. Laisse la session déverrouillée et l’indicateur CPU visible. Le script demande à Pouls d’écrire ses compteurs dans le journal local.
- Les mesures sont dans `build/essai/` et `build/mesure/`. Compare les relevés dans les mêmes conditions. Une mesure isolée ne suffit pas à conclure à une fuite.

## English

Keep each change focused. Include reproduction steps and expected behavior for bugs, or a test for a change. Run `make test` and `make app` on macOS and describe the results in your pull request. Use synthetic examples. Leave builds, raw logs, memory reports, account names, device identifiers and personal paths out of issues and commits.
