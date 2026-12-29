# RecordCall

App Mac de barre de menus qui détecte un appel (Teams, Google Meet, Zoom…), propose de l'enregistrer, puis le transcrit en local.

## Construire et lancer

Il faut macOS 15 ou plus récent et les Command Line Tools (Xcode n'est pas nécessaire).

```bash
swift test                 # tests de la logique
scripts/build-app.sh       # produit build/RecordCall.app
open build/RecordCall.app
```

L'app n'a pas d'icône dans le Dock : elle vit dans la barre de menus.

## Autorisations

Au premier enregistrement, macOS demande l'accès au micro et à la capture du son de l'ordinateur. Les notifications sont demandées au premier lancement.

L'app est signée ad hoc par défaut, donc macOS peut redemander ces autorisations après chaque reconstruction. Pour l'éviter, signer avec une identité stable :

```bash
RECORDCALL_SIGN_ID="Nom de votre certificat" scripts/build-app.sh
```
