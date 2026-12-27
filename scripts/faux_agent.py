#!/usr/bin/env python3
"""Un agent factice qui parle ACP comme `unharnessed --mode acp`, sans modèle ni réseau.

Le texte du message choisit la scène : « autorise » demande une permission, « demande-moi » pose
une question, « lent » attend d'être redirigé ou arrêté, « meurs » coupe la connexion ; sinon, un
tour ordinaire.
"""
import json, os, sys, threading, time

if "-p" in sys.argv:
    # Une seule question, sans fil : la suite probable d'un message.
    guide, said = sys.argv[sys.argv.index("--system-prompt") + 1], sys.stdin.read()
    time.sleep(0.2)
    if "pull request" in guide:
        time.sleep(0.8)
        print(json.dumps({"title": "Trie les résultats de la recherche", "branch": "feat/tri-resultats", "commit": "Trie les résultats de la recherche", "body": "La recherche classe maintenant ses résultats.\n\n- ajoute `trier()`\n- passe en version 1.3.0"}))
    else:
        print("commite et pousse la branche" if "propose" in said else "-")
    sys.exit(0)

lock, answers, steers = threading.Lock(), {}, []
cancelled = threading.Event()
SID = "faux-1"
CONFIG = {"model": '["anthropic","claude-opus-5-6"]', "thought_level": "high"}


def send(v):
    with lock:
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", **v}, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def update(kind, **more):
    send({"method": "session/update", "params": {"sessionId": SID, "update": {"sessionUpdate": kind, **more}}})


def meta(**m):
    update("session_info_update", _meta={"unharnessed": m})


def say(text, mid="m1", pause=0.004):
    for i in range(0, len(text), 7):
        update("agent_message_chunk", messageId=mid, content={"type": "text", "text": text[i:i + 7]})
        time.sleep(pause)


def options():
    pick = lambda *v: [{"value": a, "name": b} for a, b in v]
    return [
        {"id": "model", "name": "Model", "currentValue": CONFIG["model"], "options": pick(
            ('["anthropic","claude-opus-5-6"]', "Claude Opus 5.6 (anthropic)"),
            ('["anthropic","claude-haiku-5-5"]', "Claude Haiku 5.5 (anthropic)"),
            ('["anthropic","claude-opus-4-5"]', "Claude Opus 4.5 (latest) (anthropic)"),
            ('["openai-codex","gpt-6"]', "GPT-6 (openai-codex)"),
            ('["xai","grok-4.7"]', "Grok 4.7 (xai)"))},
        {"id": "thought_level", "name": "Effort", "currentValue": CONFIG["thought_level"],
         "options": pick(("low", "low"), ("medium", "medium"), ("high", "high"), ("xhigh", "xhigh"))},
    ]


def cell(cid, code, out, status="completed", wait=0.05):
    update("tool_call", toolCallId=cid, title="Python cell", rawInput={"code": code})
    time.sleep(wait)
    update("tool_call_update", toolCallId=cid, status=status, content=[{"content": {"type": "text", "text": out}}])


RICHE = """La recherche ne renvoyait rien parce que les **accents** étaient comparés octet par octet. J'ai ajouté `replier()`, qui les enlève des deux côtés avant la comparaison.

## Ce qui change

1. `chercher()` ignore maintenant la casse *et* les accents.
2. Les résultats exacts passent devant.
   - « Été » trouve « ete »
   - « ETE » aussi

```rust
fn chercher(mots: &str, titres: &[String]) -> Vec<usize> {
    let q = replier(mots); // une seule fois
    titres.iter().enumerate()
        .filter(|(_, t)| replier(t).contains(&q))
        .map(|(i, _)| i).collect()
}
```

| Requête | Avant | Après |
|---|---|---|
| `ete` | 0 | **12** |
| `Été` | 12 | 12 |

> Les ligatures comme « œ » ne sont pas encore repliées.

Les 34 tests passent. Détails dans la [documentation](https://doc.rust-lang.org/std/)."""


def rich(live):
    step = lambda *s: update("plan", entries=[{"status": a, "content": b} for a, b in zip(s, ("Reproduire le problème", "Corriger la comparaison", "Ajouter des tests"))])
    step("in_progress", "pending", "pending")
    meta(usage={"tokens": 84000, "window": 200000})
    cell("1", "h = bash(\"rg -n 'fn chercher' src\")\nprint((await h).output)", "src/recherche.rs:41:fn chercher(mots: &str)", wait=1.1)
    step("completed", "in_progress", "pending")
    if live:
        update("tool_call", toolCallId="2", title="Python cell", rawInput={"code": "h = bash(\"cargo test recherche\")\nprint((await h).tail(4))"})
        for _ in range(3000):
            if cancelled.is_set() or steers:
                return
            time.sleep(0.02)
        return
    cell("2", "h = bash(\"cargo test recherche\")\nprint((await h).tail(4))", "test accents ... FAILED\nassertion failed: chercher(\"ete\").len() == 12", "failed", wait=0.3)
    cell("3", "h = bash(\"cargo test recherche\")", "34 passed", wait=0.2)
    step("completed", "completed", "completed")
    say(RICHE, "m9", 0.0005)


def prompt(blocks):
    if blocks and all(b.get("type") == "image" and b.get("data") for b in blocks):
        return "image-seule"
    return "".join(b.get("text", "") for b in blocks)


def turn(rid, text):
    cancelled.clear()
    steers.clear()
    meta(promptTurnId=7, turnStart={"origin": "prompt"})
    if "meurs" in text:
        say("Je m'en vais.")
        os._exit(3)
    meta(thinking={"state": "start"})
    update("agent_thought_chunk", messageId="t", content={"type": "text", "text": "Je regarde."})
    time.sleep(0.05)
    meta(thinking={"state": "end"})
    stop = "end_turn"
    if "autorise" in text:
        done = answers["p1"] = threading.Event()
        send({"id": "p1", "method": "session/request_permission", "params": {"sessionId": SID, "options": [
            {"optionId": "non", "kind": "reject_once"}, {"optionId": "oui", "kind": "allow_once"}],
            "toolCall": {"toolCallId": "w", "title": "Écrire notes.txt", "rawInput": {"path": "notes.txt"}}}})
        done.wait(20)
        yes = getattr(done, "yes", False)
        cell("w", "écrire('notes.txt')", "ok" if yes else "refusé", "completed" if yes else "failed")
        say("C'est écrit." if yes else "Je n'ai rien écrit.")
    elif text == "image-seule":
        say("J’ai reçu l’image seule.")
    elif text == "chemins":
        say("J’ai préparé les visuels dans `logo/carte-slogan/`. Ouvre planche.png pour tout voir.\n\n"
            "Lis [la note](src/note.txt:3) et `src/fantome.txt`.\n\n"
            "**Sélectionne** cette phrase à la souris.\n\n```python\nprint('été')\n```\n\n"
            "| Nom | Valeur |\n|---|---|\n| Bleu | 42 |", pause=0)
    elif "demande-moi" in text:
        say("Je propose cette deuxième phrase, dans le même ton que la première :\n\n« Prends le temps d'une gorgée, le reste peut bien attendre un peu. »\n\nJe n'ai pas modifié le fichier.\n\n"
            "```question\nJ'ajoute cette phrase à bonjour.txt ?\n- Oui, ajoute-la (recommandé)\n- Propose-m'en une autre\n- Non, laisse le fichier tel quel\n```", pause=0.03)
    elif "recherche" in text:
        rich("travaille" in text)
        if cancelled.is_set():
            stop = "cancelled"
    elif "Résous les conflits" in text:
        import pathlib, re
        cell("r", "print(bash(\"rg -n '<<<<<<<' src\"))", "src/main.rs:31", wait=1.6)
        for p in pathlib.Path(".").rglob("*.rs"):
            t = p.read_text()
            if "<<<<<<< " in t:
                p.write_text(re.sub(r"<<<<<<< [^\n]*\n.*?=======\n(.*?)>>>>>>> [^\n]*\n", r"\1", t, flags=re.S))
        time.sleep(1.2)
        say("J'ai gardé le nombre de résultats de `main`, avec la comparaison sans accents.")
    elif "modifie" in text:
        here = "src/main.rs" if os.path.exists("src/main.rs") else None
        if here:
            old = open(here).read()
            open(here, "w").write(old.replace("poids: 1.0", "poids: score(mot)").replace("fn main() {", "/// Les mots courts comptent un peu plus.\nfn score(mot: &str) -> f32 {\n    1.0 / mot.chars().count() as f32\n}\n\nfn main() {"))
            open("src/score.txt", "w").write("Les mots courts d'abord.\n")
        cell("m", "p = pathlib.Path('src/main.rs')\np.write_text(p.read_text().replace('poids: 1.0', 'poids: score(mot)'))", "412")
        say("J'ai ajouté `score()` dans `src/main.rs`, et une note dans `src/score.txt`.")
    elif "lent" in text:
        update("tool_call", toolCallId="l", title="Python cell", rawInput={"code": "attendre()"})
        for _ in range(400):
            if cancelled.is_set() or steers:
                break
            time.sleep(0.02)
        if cancelled.is_set():
            stop = "cancelled"
        else:
            update("tool_call_update", toolCallId="l", status="completed", content=[])
            meta(turnStart={"origin": "steer"})
            say("Compris : " + steers[0])
    else:
        update("plan", entries=[{"status": "completed", "content": "Lire"}, {"status": "in_progress", "content": "Répondre"}])
        cell("a", "print(6 * 7)", "42")
        send({"method": "_unharnessed/kernel/changed", "params": {"sessionId": SID,
              "commands": [{"id": "c1", "status": "running", "command": "npm run dev -- --port 5173", "ports": [5173]}, {"id": "c2", "status": "done", "exitCode": 0, "command": "cargo test"}],
              "variables": [{"name": "h", "type": "BashHandle"}, {"name": "lignes", "type": "list"}]}})
        update("plan", entries=[{"status": "completed", "content": "Lire"}, {"status": "completed", "content": "Répondre"}])
        say("La réponse est **42**, calculée par `print(6 * 7)`.\n\n- Été, œuf et 👩‍👩‍👧 passent bien.\n")
        meta(usage={"tokens": 21000, "window": 200000})
    send({"id": rid, "result": {"stopReason": stop}})


VALUES = {"retry.maxRetries": 5}
DEFAULTS = {"compaction.enabled": True, "retry.enabled": True, "retry.failover.enabled": False, "retry.provider.waitForUsage.pauseUntilReset": True, "images.autoResize": True, "images.blockImages": False,
            "compaction.reserveTokens": 16384, "compaction.keepRecentTokens": 20000, "retry.maxRetries": 3, "retry.baseDelayMs": 2000, "auxiliaryModel": None, "imageModel": None}
PROVIDERS = [
    {"id": "anthropic", "name": "Anthropic", "login": "browser", "connected": True, "removable": True},
    {"id": "openai-codex", "name": "OpenAI Codex", "login": "browser", "connected": True, "removable": True},
    {"id": "openrouter", "name": "OpenRouter", "login": "api_key", "connected": False},
    {"id": "xai", "name": "xAI", "login": "browser", "connected": True, "removable": True},
    {"id": "google", "name": "Google", "login": "api_key", "connected": False},
    {"id": "github-copilot", "name": "GitHub Copilot", "login": "browser", "connected": False, "warning": "Copilot demande un abonnement actif."},
    {"id": "ollama", "name": "Ollama", "login": "api_key", "connected": True, "local": {"models": [1, 2, 3]}}]
SERVERS = [
    {"id": "github", "label": "GitHub", "source": "catalog", "status": "connected", "description": "Dépôts, tickets et pull requests.", "signedIn": True},
    {"id": "linear", "label": "Linear", "source": "catalog", "status": "setup_required", "description": "Tickets et projets.", "signIn": True},
    {"id": "notes", "label": "Notes", "source": "user", "status": "disabled", "description": "", "token": "x"}]
SKILLS = [
    {"name": "revue-code", "description": "Relit les changements avant un commit.", "path": "/s/revue", "enabled": True, "active": True, "source": "user", "location": "~/.unharnessed/skills/revue-code"},
    {"name": "pdf", "description": "Lit et remplit des documents PDF.", "path": "/s/pdf", "enabled": False, "active": False, "source": "builtin", "location": ""}]


def prefs(rid, method, p):
    ok = lambda r: send({"id": rid, "result": r}) or True
    if method in ("settings/get", "settings/set"):
        if method == "settings/set":
            VALUES.pop(p["key"], None) if p["value"] is None else VALUES.__setitem__(p["key"], p["value"])
        return ok({"values": VALUES, "defaults": DEFAULTS, "restart": ["compaction.enabled"]})
    if method == "providers/login":
        def later():
            time.sleep(0.2)
            send({"method": "_unharnessed/providers/login_update", "params": {"providerId": p["providerId"], "update": {"kind": "url", "instructions": "Connecte-toi dans le navigateur, puis reviens ici."}}})
        threading.Thread(target=later, daemon=True).start()
        return True
    if method == "providers/login_cancel":
        return True
    if method in ("providers/list", "providers/reload"):
        return ok({"providers": PROVIDERS})
    if method in ("providers/set_api_key", "providers/logout"):
        for x in PROVIDERS:
            if x["id"] == p["providerId"]:
                x["connected"] = x["removable"] = method.endswith("key")
        return ok({"outcome": "done", "providers": PROVIDERS})
    if method == "mcp/list":
        return ok({"servers": SERVERS})
    if method in ("skills/list", "skills/set", "skills/create"):
        if method == "skills/set":
            for x in SKILLS:
                if x["path"] == p["path"]:
                    x["enabled"] = p["enabled"]
        if method == "skills/create":
            SKILLS.append({"name": p["name"], "description": p["description"], "path": "/s/" + p["name"], "enabled": True, "active": False, "source": "user", "location": "~/.unharnessed/skills/" + p["name"]})
        return ok({"skills": SKILLS, "problems": [], "restart": method != "skills/list"})
    return False


for line in sys.stdin:
    m = json.loads(line)
    rid, method, p = m.get("id"), m.get("method"), m.get("params", {})
    if method == "initialize":
        send({"id": rid, "result": {"protocolVersion": 1}})
    elif method == "session/new":
        send({"id": rid, "result": {"sessionId": SID, "configOptions": options(),
              "_meta": {"unharnessed": {"saved": {"sessionId": SID, "path": "/tmp/faux-1.jsonl"}}}}})
        update("available_commands_update", availableCommands=[
            {"name": "compact", "description": "Compact the session context; optional instructions focus the summary"},
            {"name": "goal", "description": "Set or view a persistent goal; supports pause, resume, and clear"},
            {"name": "autonomous", "description": "Set or view autonomous mode with an optional budget"}])
    elif method == "session/load":
        for n in range(int(os.environ.get("FAUX_LONG", 0))):
            update("user_message_chunk", content={"type": "text", "text": f"Question {n} : pourquoi la recherche échoue ?"})
            update("tool_call", toolCallId=f"v{n}", title="Python cell", rawInput={"code": "h = bash('rg fn src')\nprint((await h).output)"})
            update("tool_call_update", toolCallId=f"v{n}", status="completed", content=[{"content": {"type": "text", "text": "src/main.rs:41: fn chercher\n" * 20}}])
            update("agent_message_chunk", messageId=f"v{n}", content={"type": "text", "text": RICHE})
        update("user_message_chunk", content={"type": "text", "text": "Un ancien message"})
        update("agent_message_chunk", messageId="old", content={"type": "text", "text": "Une ancienne réponse"})
        send({"id": rid, "result": {"sessionId": SID, "configOptions": options()}})
    elif method == "session/prompt":
        threading.Thread(target=turn, args=(rid, prompt(p["prompt"])), daemon=True).start()
    elif method == "session/set_config_option":
        CONFIG[p["configId"]] = p["value"]
        send({"id": rid, "result": {"configOptions": options()}})
    elif method == "_unharnessed/session/steer":
        steers.append(prompt(p["prompt"]))
        send({"id": rid, "result": {}})
    elif method == "session/cancel":
        cancelled.set()
    elif method and method.startswith("_unharnessed/") and prefs(rid, method[13:], p):
        pass
    elif method == "session/list":
        dit = [("s8", "Accélérer la recherche", "2026-12-24"), ("s0", "La recherche ignore les accents", "2026-12-23"), ("s9", "Première version de l'index", "2026-12-11")]
        send({"id": rid, "result": {"sessions": [{"sessionId": a, "cwd": p["cwd"], "title": b, "updatedAt": c + "T10:00:00Z",
              "_meta": {"unharnessed": {"path": f"/tmp/{a}.jsonl"}}} for a, b, c in dit]}})
    elif method == "_unharnessed/sessions/delete":
        send({"id": rid, "result": {}})
    elif method == "_unharnessed/kernel/tail":
        send({"id": rid, "result": {"tail": ["VITE v7.1.0  ready in 212 ms", "", "  ➜  Local:   http://localhost:5173/"]}})
    elif rid in answers:
        answers[rid].yes = m["result"]["outcome"].get("optionId") == "oui"
        answers[rid].set()
