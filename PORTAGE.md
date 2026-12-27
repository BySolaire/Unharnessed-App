# Portage à l'identique

Référence : Unharnessed Perso 2.15.2 (Rust), figée au début du portage.

## Principe

- `toile` : une copie des règles de GPUI (rangées, colonnes, `flex`, absolu, survol, défilement). Une vue Rust s'y traduit presque ligne à ligne : `div().flex().gap_2()` devient `t.row(toile.Box { gap: 8.0 }) { mut t => ... }`. Couleurs `0xRRGGBBAA`, opaques à la peinture dès que le fond est connu.
- `desk` : l'état. `desk_on` : ce que change chaque message. `desk_scene` : l'écran entier. `desk_win` : ce qui appartient à chaque fenêtre.
- `vue` peint les formes, `main` relie les fenêtres. Aucune vue ne connaît la fenêtre : tout se rend sans elle.
- `natif/` : le peu d'Objective-C que seule AppKit offre. `natif.blood` le déclare.
- `scripts/icones.py` produit `Icones.otf`, `Marques.png`, `Glacier.png` et `icones.blood` depuis l'application Rust.

## Rien ne bloque l'interface

- Un agent, un terminal ou une commande est un processus relié par un tube non bloquant (`pipe`), que la fenêtre surveille.
- `taches` : les commandes courtes (Git, curl, une question au modèle), et la préparation du Python du moteur au lancement.
- `ouvrier` : l'app se relance avec `--pr` pour les pull requests. Il enchaîne ses commandes et raconte chaque étape sur une ligne.
- `compte` : l'app se relance avec `--jetons` pour compter les jetons des sessions.
- `serveur` : celui d'un projet vit dans son propre terminal (`tty`). L'app y lit son adresse, et l'arrêter arrête toute la session : un enfant oublié garderait son port.
- `blason` : l'app se relance avec `--logos` pour chercher le logo des projets, au lancement, à l'ouverture d'un fil et après chaque tour. Elle n'ouvre ensuite que de petites copies, dans `logos/`.

## Repères de fidélité

- GPUI retombe sur la graisse normale pour « medium » (`look.MEDIUM`).
- Le texte se peint en trois passages pour retrouver l'épaisseur que macOS donne à GPUI (`vue.pack`).
- La ligne de base se pose sur le pixel du dessus (−0,25 pt dans `Brush.word`).
- La carte graphique mélange en lumière linéaire. `look.glaze` corrige les couleurs transparentes.
- Le verre de l'onglet actif est celui d'Apple (`uh_glass`), sous la surface de Blood. L'interface laisse cet endroit transparent (`Brush.gap`).
- `scene.play` rejoue des gestes pour comparer deux captures.

## Différences voulues

- Une question ouverte ne cache plus la fin du message : le fil lui laisse sa place (`pastille.rise`). Perso pose la carte sur le texte. Les autres avis flottent toujours, comme dans Perso.
- Un projet montre son logo à la place du dossier ou de ses initiales. Un nom de fichier avec un mot inconnu est écarté (`logo-google.svg`) : mieux vaut un dossier qu'un mauvais logo.
- Un clic droit sur un projet ouvre un menu (`menus.project`, `desk_projects`). Son nom et son épingle sont dans `workspace.json`, sous `projects`.
- Une session reprend toujours dans le dossier du fil (`agent.back_to`), même si celui-ci a changé de place.

## Limites de Blood contournées

Rencontrées avec la version 0.0.23.

- Le clic droit n'arrive pas jusqu'à l'application : `natif` le renvoie comme un clic avec Contrôle.
- Une fenêtre n'a pas le clavier avant le premier clic : `Awake` le lui donne.
- ⌘W ferme toute la fenêtre, sauf si elle est déclarée avec `tabbed: true`.
- Une image ne peut pas commencer avant son cadre : `vue.pack` la cale sur le bord opposé de ce qu'on en voit.
- Plus de seize textes tapés dans la même image se perdent. Un humain n'y arrive pas, un essai automatique oui.

## Correspondance

| Rust | Blood |
|---|---|
| look, ui, motion, orb, icons, lunicons, theme | `look`, `toile`, `bouts`, `orbe`, `marques`, `icones`, `apparence` |
| chrome, threads, inbox, home, field, glass | `cadre`, `cote`, `accueil`, `champ`, `natif` |
| agent, cli, engine, stream, queue, pill, permission | `acp`, `agent`, `engine`, `pipe`, `chat`, `pastille`, `permission` |
| timeline, markdown, cell, links | `fil`, `folio`, `prose`, `liens` |
| editor, composer, picker, models, access, suggest | `draft`, `redac`, `choix`, `modeles`, `acces`, `suite` |
| pictures, clipboard, dictation | `images`, `photo`, `voix`, `natif/dictee.m` |
| menu, navigation, finder, search | `menus`, `palette`, `cherche`, `desk_over` |
| details, history, peek | `fiche`, `histoire`, `loupe` |
| dock, files, editor (code), terminal | `volet`, `code`, `disque`, `tty`, `desk_dock` |
| git, review, branches, turn | `git`, `revue`, `ecarts`, `tour`, `desk_git` |
| preferences, shortcuts, setup | `reglages`, `desk_prefs`, `rpc`, `raccourcis`, `palette` |
| quota | `quotas`, `compte` |
| team | `equipe`, `relais` |
| pr, repo, github, graph, card | `demande`, `depot`, `github`, `graphe`, `carte`, `ouvrier` |
| scenes, glacier, workspace | `desk_win`, `veille`, `visite`, `vault` |
| update, windows | sans objet |
