# Unharnessed Blood

**Projet personnel et non officiel**, sans affiliation avec Unharnessed.

Cette application reprend [Unharnessed Perso](https://github.com/BySolaire/Unharnessed-App) en [Blood](https://blood-lang.org). Elle conserve les raccourcis, le moteur, les comptes et les conversations de la version Rust 2.15.2. Version 0.2.9, pour macOS 15 ou plus récent sur Apple Silicon.

## Lancer

Avec [Blood](https://blood-lang.org) 0.0.25 et les outils de développement d'Apple, fabrique l'app, puis ouvre `dist/Unharnessed Blood.app` :

```sh
./bundle.sh
```

La première fois, ce script télécharge le moteur (26 Mo) : le CLI et `uv`. Leurs versions et leurs empreintes sont dans `scripts/moteur.txt` ; une archive qui n'y correspond pas est refusée.

Pour l'utiliser, rien d'autre n'est à installer, pas même Perso. Au premier lancement, l'app prépare son propre Python dans `~/.unharnessed/blood`, ce qui demande une connexion. Les comptes et les conversations restent ceux du CLI, partagés avec Perso. Le guide de démarrage permet de choisir un autre CLI.

Au premier lancement, elle reprend les fils, les favoris, les rôles et l'apparence de Perso. Elle ne fait que lire ses fichiers. Ensuite, chaque app garde les siens, dans `~/Library/Application Support/Unharnessed Blood`.

**N'ouvre pas le même fil dans les deux apps en même temps** : leurs agents écriraient dans la même session.

## Réglages

**⌘ ,** ouvre un panneau centré devant la conversation. Le fond est flouté, sauf si « Réduire la transparence » est activé dans macOS. Tape **/** pour chercher une rubrique, **↑ ↓** pour la choisir, puis **Entrée**. Dans un catalogue, **⌘ F** filtre les lignes. **Échap** ferme d’abord le menu ou la recherche en cours. Les raccourcis **⌘ 1** à **⌘ 8** conservent leur destination.

- **Général** : notifications, son, pastille du Dock, barre latérale et confirmations. **Apparence** : couleurs, texte, largeur du chat, format de l’heure, affichage des quotas et animations.
- **Chat** : envoi, suggestions, images, messages en file, liens locaux, outils et affichage des réponses. Si tu choisis **⌘ Entrée** pour envoyer, **Entrée** passe à la ligne et **⇧ ⌘ Entrée** envoie après le tour en cours, sauf raccourci personnalisé.
- **Raccourcis** et **Voix** : touches personnalisées, langue de dictée, ponctuation et transcription limitée au Mac. Si la langue choisie n’est pas disponible hors ligne, ce dernier mode refuse de démarrer la dictée.
- **Agents** : fournisseurs, modèles, rôles et conversations. C’est dans **Conversations** que se règlent les rappels, la compaction et les reprises après erreur.
- **Code** : projets, disposition et couleurs des diffs, actualisation des pull requests et préfixe des branches de worktrees. **Connexions** : serveurs MCP et skills.
- **Maintenance**, **À propos** et **Archives** : choix du CLI, dossier des données locales, version, guide et restauration des fils archivés.

**Rétablir les réglages de ce Mac** demande confirmation. Cette action réinitialise l’apparence, les raccourcis et les préférences locales, sans toucher aux comptes, aux réglages du CLI, aux rôles, aux projets ni aux conversations.

## Ce qui change par rapport à Perso

- Un projet montre son logo à la place du dossier, quand l'app en trouve un dans ses fichiers : `logo`, `icon`, `favicon`, `AppIcon`… Rien ne quitte ton Mac.
- Clic droit sur un projet :
  - **Démarrer le serveur** lance celui que le projet déclare : le script `dev`, `develop`, `start` ou `serve` de `package.json` ou `deno.json`, sinon `bin/dev`. Un globe vert apparaît sur sa ligne quand il répond, et le menu devient **Ouvrir localhost:…**. Le serveur s'arrête avec l'app.
  - **Épingler** le garde en haut, **Renommer…** change le nom affiché, pas celui du dossier.
  - **Changer de dossier…** sert quand tu as déplacé ou renommé le dossier : les fils, le nom et l'épingle suivent. L'historique du projet, lui, ne montre que les sessions ouvertes dans le nouveau dossier.
  - **Retirer de la liste** envoie ses fils aux archives. Aucun fichier n'est touché.
- Pendant que l’agent travaille, le fil montre l’étape en cours, l’outil et le temps écoulé. Les erreurs restent repliées avec leur compteur. Clique sur les actions pour lire la sortie.
- Les réponses apparaissent progressivement. Le réglage « Réduire les animations » de macOS désactive cet effet.
- Sélectionne du texte dans le fil à la souris, puis copie-le avec ⌘C ou le clic droit. Les chemins reconnus ouvrent l’éditeur, la visionneuse ou le Finder. Un clic droit permet aussi de copier le chemin.
- Une image peut partir sans texte. La pastille du Dock compte les fils non lus. Le son de fin de réponse se règle dans Réglages → Général, rubrique « Fin de réponse ».
- Si le résumé du contexte échoue faute d’accès, vérifie le compte dans Réglages → Fournisseurs puis lance `/compact`. Le bouton « Compacter » remplace « Réessayer » quand le contexte est plein.
- Quand l'agent pose une question, la réponse qu'il recommande porte une étiquette.
- Pas de mises à jour automatiques : `./bundle.sh` refabrique l'app.
- macOS seulement, pas Windows.

Le [guide de Perso](https://github.com/BySolaire/Unharnessed-App/blob/main/GUIDE.md) vaut pour tout le reste.

Si l'app se ferme toute seule, la raison est écrite à la fin de `~/Library/Application Support/Unharnessed Blood/journal.txt`.

## Développer

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test                     # dont des échanges avec un faux agent
blood build -o dist/atelier
scripts/moteur.sh dist/engine  # une fois : le moteur de dist/atelier
```

L'app peut rejouer des gestes sans ouvrir de fenêtre et garder l'image finale :

```sh
UNHARNESSED_BIN=$PWD/scripts/faux_agent.py UH_BLOOD_STATE_DIR=/tmp/essai \
  ./dist/atelier --capture image.png 1200x790 "wait 700;key k cmd;wait 400"
```

| Variable | Rôle |
|---|---|
| `UNHARNESSED_BIN` | Un autre CLI, par exemple `scripts/faux_agent.py` |
| `UH_BLOOD_STATE_DIR` | Un autre dossier de sauvegarde |
| `UH_BLOOD_CLI_ARGS` | Options ajoutées au CLI, comme `--session-dir` |
| `UH_BLOOD_DEMO` | Les mêmes gestes, dans une vraie fenêtre |
| `UH_BLOOD_SEUL` | N'ouvre ni navigateur, ni boîte du système, et ne contacte aucun site |
| `UH_BLOOD_OUI` | Répond oui aux confirmations pendant un essai, à réserver aux projets jetables |

`PORTAGE.md` décrit la structure et la correspondance avec les fichiers Rust.

Blood change souvent sans compatibilité : le compilateur est épinglé à la version 0.0.25 dans `package.blood`.

Icônes [Lunicons](https://lunicons.app) et police Overused Grotesk, aux mêmes conditions que dans Perso. Logos : voir `assets/LICENSE-Icons`. Code sous [licence MIT](LICENSE).
