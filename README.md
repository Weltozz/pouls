# Pouls

**Le processeur et la batterie de ton Mac, dans la barre des menus.** Un clic sur le graphique affiche la charge de chaque cœur. Un clic sur la batterie affiche le temps restant, les cycles et la capacité estimée.

[English](docs/README.en.md) · [Installation](#installation) · [Développement](#développement) · [Contribuer](CONTRIBUTING.md)

<p align="center">
  <img src="docs/pouls.png" width="624" alt="Graphique du processeur à 35 % et batterie à 76 % en charge. Les menus détaillent huit cœurs et affichent 52 minutes avant la fin de charge.">
</p>

*Les deux menus sont présentés côte à côte avec des valeurs fictives. Pour reproduire cet aperçu à partir des vues de Pouls, lance le [test de rendu](Tests/PoulsUITests/PreviewTests.swift).*

## Installation

Il faut macOS 14 ou plus récent et les outils de développement Apple avec Swift 6. Vérifie la version avec `swift --version`. Si les outils manquent, lance `xcode-select --install`.

```sh
git clone https://github.com/Weltozz/pouls.git
cd pouls
make app
open build/Pouls.app
```

Pouls apparaît dans la barre des menus, sans icône dans le Dock. L’interface est en français. L’application est compilée sur ton Mac et signée localement avec le bac à sable de macOS. Aucune identité de signature personnelle n’est nécessaire.

**Pour garder Pouls**, quitte l’exemplaire d’essai via **Quitter Pouls**, puis lance les commandes ci-dessous. L’installation remplace toute ancienne copie dans `~/Applications/Pouls.app`.

```sh
make installer
open "$HOME/Applications/Pouls.app"
```

Tu peux ensuite cocher **Lancer à l’ouverture de session**. Pour désinstaller Pouls, décoche cette option, quitte l’application et place l’app installée dans la Corbeille.

## Réglages utiles

| Pour… | Ouvre un menu de Pouls et choisis… |
| --- | --- |
| Suivre un pic de charge | **Intervalle de mesure** puis **1 seconde**. La valeur initiale est de 2 secondes. Tu peux aussi choisir 5 ou 10 secondes. |
| Lire une valeur précise | **Affichage du processeur** puis **Texte**, ou garde le graphique et coche **Pourcentage à côté**. |
| Distinguer une charge en pause | **Apparence de la batterie** puis **En pause**. Le texte, le symbole et la couleur se règlent séparément pour chaque état. |
| Gagner de la place | **Éléments de la barre** pour masquer un indicateur. Sur un Mac sans batterie interne, seul le processeur apparaît. |

Le pourcentage CPU correspond à l’ensemble des cœurs. La charge moyenne couvre 1, 5 et 15 minutes. Pouls distingue les cœurs économes et performants quand macOS fournit une répartition fiable.

La durée de charge ou d’autonomie peut rester en calcul. La température, les cycles et la puissance dépendent des informations disponibles sur le Mac. La capacité est calculée à partir des valeurs brutes du contrôleur de batterie et peut différer des Réglages Système.

## Vie privée

Pouls lit les compteurs locaux de macOS. L’application ne demande aucun compte et n’envoie aucune mesure sur le réseau. Les préférences sont conservées sur le Mac. Les relevés se mettent en pause lorsque l’écran est en veille ou que la session est verrouillée.

Le menu **Diagnostic** affiche des informations locales. Les commandes de mesure peuvent produire des journaux contenant des chemins, des identifiants de processus et des données matérielles. Relis et anonymise tout extrait avant de le partager.

## Développement

Pouls utilise Swift Package Manager et les frameworks du système. [PoulsCore](Sources/PoulsCore) lit les compteurs Mach et IOKit, calcule les valeurs et gère les préférences. [PoulsUI](Sources/PoulsUI) dessine les vues AppKit et suit les événements système.

```sh
make test
make app
scripts/verifier.sh build/Pouls.app
```

Les tests de rendu produisent leurs images hors écran dans `build/instantanes/`. Pour régénérer uniquement l’aperçu du README, exécute `swift test --filter PreviewTests`. Les fichiers de compilation et de mesure restent hors du dépôt.

Consulte le [guide de contribution](CONTRIBUTING.md) pour les tests de mémoire et les relevés locaux.

## Licence

[Licence MIT](LICENSE) © 2026 Weltozz.
