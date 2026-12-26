# Pouls : construction en ligne de commande, sans ouvrir Xcode.
#
#   make app         compile, assemble build/Pouls.app et le signe (ad hoc, bac à sable)
#   make test        tests unitaires et tests de rendu
#   make installer   construit, puis remplace ~/Applications/Pouls.app
#   make essai       essai accéléré avec relevés footprint et leaks
#   make mesure      processeur et mémoire pendant 5 minutes
#   make clean       supprime build/ et .build/, mesures comprises

FINAL := NOM=Pouls IDENTIFIANT=local.pouls.Pouls BAC_A_SABLE=1

.PHONY: app test installer essai mesure clean

# Valeurs imposées : une variable oubliée dans le terminal ne change pas la version finale.
app:
	$(FINAL) scripts/assembler.sh

test:
	swift test

# Le paquet est contrôlé avant de toucher à celui qui est installé, et l'instance
# installée est arrêtée : sinon elle continuerait avec l'ancien code.
installer: app
	scripts/installer.sh

essai:
	scripts/essai.sh

mesure:
	scripts/mesure.sh

clean:
	rm -rf build .build
