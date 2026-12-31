# RecordCall

App Mac de barre de menus qui détecte un appel (Teams, Google Meet, Zoom, Slack…), propose de l'enregistrer, puis le transcrit en local. En option, la transcription est envoyée à un webhook.

## Construire et lancer

Il faut macOS 15 ou plus récent, un Mac Apple Silicon et les Command Line Tools (Xcode n'est pas nécessaire).

```bash
scripts/test.sh            # tests de la logique et des fichiers audio
scripts/build-app.sh       # produit build/RecordCall.app
open build/RecordCall.app
```

L'app vit dans la barre de menus : son icône ouvre un panneau (état, bouton d'enregistrement, dernières réunions). « Ouvrir RecordCall » affiche la fenêtre principale : liste des réunions avec recherche, lecteur audio, transcription cliquable, réglages. L'icône du Dock n'apparaît que tant que cette fenêtre est ouverte.

## Fonctionnement

1. Une app utilise le micro pendant 5 secondes : notification « Réunion détectée » avec « Enregistrer », « Ignorer » et « Toujours ignorer cette app ».
2. « Enregistrer » capte deux pistes : votre micro et le son de l'ordinateur. L'icône passe au rouge.
3. L'enregistrement s'arrête 10 secondes après que l'app a relâché le micro, ou par « Arrêter » dans le menu.
4. La transcription tourne en arrière-plan, puis une notification « Transcription prête » s'affiche.

Si la notification est masquée (mode Concentration, partage d'écran), le menu propose « Appel en cours — Enregistrer » tant que l'appel dure. « Démarrer un enregistrement » lance un enregistrement manuel à tout moment.

Chaque réunion a son dossier (par défaut dans `~/Documents/Réunions`) :

```
2026-12-29 14h30 Teams/
  transcription.md    texte horodaté, « Moi » / « Autres »
  audio.m4a           stéréo : micro à gauche, son de l'ordinateur à droite
  meeting.json        identifiant, état et segments (sert à retranscrire et au webhook)
```

## Réglages

Fenêtre principale > Réglages : dossier des réunions, modèle de transcription (`small`, `large-v3-turbo` par défaut, `large-v3`), langue (automatique, français, anglais), webhook, apps ignorées, lancement à l'ouverture de session.

Les modèles sont stockés dans `~/Library/Application Support/RecordCall/Models`.

## Autorisations

Au premier enregistrement, macOS demande l'accès au micro et à la capture du son de l'ordinateur. Les notifications sont demandées au premier lancement.

L'app est signée ad hoc par défaut, donc macOS peut redemander ces autorisations après chaque reconstruction. Pour l'éviter, signer avec une identité stable :

```bash
RECORDCALL_SIGN_ID="Nom de votre certificat" scripts/build-app.sh
```

## Webhook

Si une URL est renseignée (https, ou http vers `localhost`), chaque transcription réussie est envoyée en `POST` JSON. L'audio n'est jamais envoyé. Trois essais, 30 secondes de délai d'attente chacun.

```json
{
  "schema_version": 1,
  "id": "6f9619ff-8b86-d011-b42d-00c04fc964ff",
  "test": false,
  "title": "Réunion Teams",
  "app": "Microsoft Teams",
  "started_at": "2026-12-29T14:30:00+01:00",
  "duration_seconds": 2520,
  "language": "fr",
  "segments": [{ "start": 4.0, "end": 8.2, "speaker": "Moi", "text": "Bonjour à tous…" }],
  "markdown": "# Réunion Teams — …"
}
```

`id` reste le même quand une réunion est retranscrite ou renvoyée ; `test` vaut `true` pour « Envoyer un essai ».

## Limites connues

- **Écho sans casque** : le micro reprend la voix des autres sortie des haut-parleurs ; la transcription peut contenir des doublons entre « Moi » et « Autres ».
- **Micro coupé dans l'app de visio** : RecordCall capte le micro directement, donc ce que vous dites en muet est quand même enregistré, transcrit et, si le webhook est actif, envoyé.
- **Faux positifs** : un message vocal ou un enregistrement dans une autre app déclenche aussi la notification.
- **Langues mélangées** : la langue est détectée une fois par piste.
- **Consentement** : prévenir les autres participants reste à votre charge.

## Diagnostic

Le binaire accepte quelques commandes utiles en cas de doute :

```bash
BIN=build/RecordCall.app/Contents/MacOS/RecordCall
$BIN --render-ui <dossier des réunions> <sortie>  # dessine l'interface dans des PNG
$BIN --dump-mic                                # apps qui utilisent le micro en ce moment
$BIN --transcribe-test micro.wav systeme.wav   # passe deux fichiers par toute la chaîne de transcription
$BIN --webhook-test https://exemple.fr/hook    # envoie la charge utile d'essai
open -n build/RecordCall.app --args --record-test 10 /tmp/essai.log   # capte 10 s et écrit le résultat
open -n build/RecordCall.app --args --show-settings                   # ouvre les réglages au lancement
```
