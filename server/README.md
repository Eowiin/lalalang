# Le serveur de la maison

Il fait tourner sur le PC fixe (WSL2, carte graphique NVIDIA) les modèles que l'iPhone
ne peut pas porter : la conversation et la prononciation (`docs/cadrage-v2.md`).
L'app l'interroge par Tailscale, à la maison comme dehors. Il ne garde rien de
l'apprenant : tout l'état reste sur l'iPhone.

| Route | Rôle |
|---|---|
| `GET /health` | le voyant des Réglages : version, carte graphique, modules prêts |
| `POST /conversation/start` | l'IA ouvre la conversation et propose un sujet ; `profile` (optionnel) : la faute à surveiller, des mots à faire reprendre, le niveau, l'objectif du jour, le mode (`roleplay`, `speed`) et les lemmes connus, qui font mesurer la réplique (`coverage`, `attempts`) |
| `POST /conversation/turn` | un tour : l'audio (ou un texte), l'historique et le profil, puis ce qui a été compris et la réponse, en texte et en audio |
| `POST /conversation/review` | le récapitulatif : les phrases fautives, corrigées et expliquées ; avec `objective`, chaque tentative de l'objectif jugée ; les lemmes produits (spaCy) |
| `POST /writing/review` | un écrit corrigé (orthographe et accents comptés) : les phrases fautives, le texte corrigé, l'objectif jugé, les lemmes produits |
| `POST /placement/evaluate` | les défis du placement, un verdict chacun : `shown` (l'objectif montré), `correct_not_shown` (juste, mais sans l'objectif), `wrong` |
| `POST /session/generate-input` | le texte du bloc 2, phrase par phrase avec la traduction, mesuré par spaCy (95 % de mots connus visés, réécrit sous 92 %) |
| `POST /mission/turn` | un tour d'une mission orale : la mission, l'état et l'historique viennent de l'app ; rend les cases remplies, la réplique, le nouvel état et la fin (`app/missions.py`) |
| `POST /lesson/listen` | une phrase redite : ce qui a été entendu, et les mots attendus qui manquent |
| `POST /lesson/writing` | le petit texte d'une leçon : ce qui manque, et les fautes, contrôlées une à une (`app/ecrits.py`) |
| `POST /tts` | des phrases à voix haute, un .m4a par phrase |
| `POST /pronunciation` | une phrase lue (l'audio et le texte attendu) : chaque son jugé, mot par mot, avec un conseil pour chaque faute |

Le plan du module est dans `docs/module-conversation.md`. Les modèles : Whisper
large-v3-turbo sur la carte graphique, et Mistral par son API pour écrire, juger et
parler (Voxtral, avec Pocket TTS en secours sur le processeur du PC ; XTTS v2 reste
possible). Qwen3 8B, servi par Ollama sur le PC, a été retiré le 2026-11-18 : il jugeait
mal (28 défis du placement sur 35, contre 32 pour Mistral) et deux fois plus lentement.

La prononciation (`app/prononciation/`) reprend la méthode mesurée par
`essais/prononciation/` : un wav2vec2 phonétique sur la carte graphique, ZIPA sur le
processeur, et les r jugés dans le signal. Elle repère les fautes d'un francophone :
le θ dit [s], la jota et le r dits à la française, le v dit [v]. Elle tourne sur le PC
seulement, jamais sur l'iPhone : elle y perdrait trop en qualité.

## Le chemin d'une requête

```
iPhone ──HTTPS──▶ Tailscale (Windows) ── tailscale serve ──▶ localhost:8000 ──▶ uvicorn (WSL2)
```

- **Tailscale tourne sous Windows**, pas dans WSL2. `tailscale serve` reçoit les
  requêtes du réseau Tailscale en HTTPS, avec un vrai certificat `*.ts.net`, et les
  passe à `localhost:8000`.
- **Windows transmet son `localhost` à WSL2.** C'est le réglage par défaut de WSL2
  (`localhostForwarding`). Le serveur n'a donc pas à s'ouvrir sur le réseau, et le
  mode `mirrored` est inutile.
- **Le HTTPS est fourni par Tailscale.** iOS refuse le HTTP simple vers une adresse
  qui n'est pas locale, et l'app n'a donc aucune exception à déclarer.
- **Pas de mot de passe** : seuls les appareils de ton réseau Tailscale voient le
  serveur.

## Installation (une fois)

### 1. Tailscale

1. Installe Tailscale sur Windows et sur l'iPhone, avec le même compte.
2. Dans la console d'administration (login.tailscale.com, onglet DNS), active
   **MagicDNS** et **HTTPS Certificates**.
3. Le nom du PC dans Tailscale apparaît dans la console, sous la forme
   `nom-du-pc.nom-du-reseau.ts.net`. C'est l'adresse à donner à l'app.

### 2. Le serveur, dans WSL2

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh   # si uv n'est pas installé
sudo apt install ffmpeg                            # lecture et encodage de l'audio
cd assimil-learning/server
uv sync                                            # PyTorch (CUDA 12.8), Whisper, XTTS : plusieurs Go
uv run pytest -q
```

Au premier lancement, Whisper et XTTS v2 se téléchargent, et **XTTS demande
d'accepter sa licence** (CPML, usage non commercial).

### 3. L'exposer par Tailscale, dans PowerShell (Windows)

```powershell
tailscale serve --bg 8000
tailscale serve status    # doit montrer https://nom-du-pc....ts.net -> http://127.0.0.1:8000
```

`--bg` garde le réglage après un redémarrage. Pour le retirer : `tailscale serve --https=443 off`.

## Lancer le serveur

Dans WSL2 :

```bash
cd assimil-learning/server
export MISTRAL_API_KEY=…                   # la clé de l'API Mistral : l'IA qui écrit et juge
uv run uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Le démarrage prend une vingtaine de secondes. Le serveur charge Whisper, la voix de secours (Pocket) et les
deux modèles de la prononciation (téléchargés au premier lancement), puis
fait un **tour à vide** : le premier passage sur la carte graphique est lent (20 s),
et il ne doit jamais tomber en pleine conversation. Le terminal affiche « Tour à vide
fait », puis « Application startup complete ». Avant ça, le voyant reste rouge.

Les réglages passent par des variables d'environnement, pour que rien de propre au
PC n'entre dans le dépôt public :

| Variable | Défaut | Rôle |
|---|---|---|
| `MISTRAL_API_KEY` | aucune, obligatoire | la clé de l'API Mistral ; sans elle, le serveur ne démarre pas |
| `ASSIMIL_MISTRAL_MODELE` | `mistral-small-latest` | le modèle de Mistral |
| `ASSIMIL_MISTRAL_LECONS` | `mistral-5-flash` | le modèle des leçons (missions et petits textes) |
| `ASSIMIL_TTS` | `voxtral` | la voix : `voxtral` (Mistral, avec Pocket en secours), `pocket` (en local seulement) ou `xtts` (la voix d'avant, sur la carte graphique) |
| `ASSIMIL_TTS_SECOURS` | `pocket` | `aucun` : Voxtral sans secours. Après un échec, Voxtral est laissé de côté une minute |
| `ASSIMIL_VOXTRAL_VOIX` | `voice_483` | la voix de Voxtral (Elena, espagnole) |
| `ASSIMIL_VOXTRAL_VITESSE` | `0.9` | la vitesse d'Elena, hauteur gardée : elle parle vite pour un apprenant |
| `ASSIMIL_VOXTRAL_DELAI` | `10` | secondes d'attente de Voxtral avant de passer au secours |
| `ASSIMIL_POCKET_LANGUE` | `spanish` | `spanish_24l` : le modèle à 24 couches, plus fin, plus lent |
| `ASSIMIL_POCKET_VOIX` | `lola` | la voix de Pocket (sa seule voix espagnole) |
| `ASSIMIL_POCKET_APPAREIL` | `cpu` | `cuda` pour essayer Pocket sur la carte graphique |
| `ASSIMIL_VOIX` | aucune | avec `xtts` : l'extrait de la voix imitée (wav, 6 à 15 s) |
| `ASSIMIL_LOCUTEUR` | `Ana Florence` | la voix fournie avec XTTS, sans `ASSIMIL_VOIX` |
| `ASSIMIL_WHISPER` | `large-v3-turbo` | le modèle Whisper |
| `ASSIMIL_APPAREIL` | `cuda` | `cpu` pour essayer sans carte graphique |
| `ASSIMIL_WHISPER_CONTEXTE` | désactivé | `1` : Whisper reçoit la dernière réplique de l'IA comme amorce. À l'essai (`essais/whisper_contexte.py`) |
| `ASSIMIL_GARDER_PRISES` | désactivé | un dossier (`essais/sortie/prises`) : chaque prise écoutée en espagnol y est gardée, pour l'essai du crosstalk (`app/prises.py`) |
| `ASSIMIL_PRONONCIATION_MODELE` | `xlsr53` | le wav2vec2 de la prononciation : `xlsr53`, `lv60` ou `cnam` |
| `ASSIMIL_PORT` | `8000` | le port du serveur, lu par le lanceur et par `scripts/dev.sh` : 6157 en prod, 6158 en dev |
| `HF_HOME`, `HF_HUB_CACHE` | `~/.cache/huggingface` | le cache des modèles téléchargés (prononciation) ; partagé sans risque entre prod et dev |
| `ASSIMIL_LANCEUR_ENV` | `~/.config/lalalang/serveur.env` | le lanceur : le fichier de réglages du serveur qu'il lance |
| `ASSIMIL_LANCEUR_JOURNAL` | `~/.cache/lalalang/serveur.log` | le lanceur : le journal du serveur |
| `ASSIMIL_LANCEUR_PORT` | `8001` | le lanceur : son propre port |
| `ASSIMIL_DEV_ENV` | `~/.config/lalalang/serveur-dev.env` | `scripts/dev.sh` : les réglages du serveur dev |
| `ASSIMIL_PROD_DIR` | `~/projects/lalalang` | `scripts/dev.sh` : le dépôt de prod, d'où il refuse de partir |

Le serveur n'écrit sur le disque que les prises gardées (`ASSIMIL_GARDER_PRISES`) et des
fichiers temporaires à part pour chaque requête. Le journal est celui du lanceur.

Les phrases de l'apprenant (conversation, écrit, placement) partent chez Mistral ; sans
internet, le serveur répond 503 à ce qui demande l'IA, la prononciation continue.

Si une bibliothèque CUDA est introuvable au chargement de Whisper, voir
`essais/README.md`, « Si ça coince ».

Vérifier, du plus proche au plus loin :

1. **Dans WSL2** : `curl localhost:8000/health`
2. **Sous Windows** (PowerShell) : `curl.exe http://localhost:8000/health`. Si ça
   échoue alors que l'étape 1 marche, relance le serveur avec `--host 0.0.0.0`.
3. **Sur l'iPhone**, Tailscale allumé, dans Safari : `https://nom-du-pc.nom-du-reseau.ts.net/health`
4. **Dans l'app** : Réglages, Serveur, tu saisis l'adresse, et le voyant passe au vert.

Refais l'étape 3 en 4G ou en 5G, Wi-Fi coupé : c'est le cas « de n'importe où ».

La réponse ressemble à :

```json
{"status": "ok", "version": "0.2.0", "api": 2, "gpu": "NVIDIA GeForce RTX 5070 Ti", "modules": ["conversation", "placement", "session_input", "tts", "pronunciation", "language"]}
```

Si la prononciation ou la langue ne se chargent pas, le serveur démarre quand même :
`modules` ne les cite pas, et le terminal dit pourquoi.

`gpu` vaut `null` quand `nvidia-smi` ne répond pas dans WSL2. Dans ce cas, le pilote
NVIDIA de Windows n'est pas vu, et les modèles tourneront sur le processeur.

## Allumer le serveur depuis l'app

Réglages, Serveur, « Allumer le serveur » : l'app réveille le PC s'il dort, démarre le
serveur, et attend que le voyant passe au vert. « Arrêter le serveur » rend la carte
graphique. Le serveur ne démarre jamais tout seul : seulement à la demande.

```
iPhone ──Tailscale──▶ NAS : UpSnap ──Wake-on-LAN──▶ PC
iPhone ──Tailscale──▶ PC : /lanceur ──▶ lanceur.py (WSL2) ──▶ uvicorn
```

- Le **réveil** passe par [UpSnap](https://github.com/seriousm4x/UpSnap), sur le NAS,
  toujours allumé et sur le réseau de la maison. L'iPhone ne peut pas envoyer le paquet
  Wake-on-LAN lui-même : c'est une diffusion locale, qui ne traverse pas Tailscale.
  L'app se connecte à UpSnap avec un compte et appelle son réveil.
- Le **lanceur** (`lanceur/`) tourne dans WSL2 dès que Windows démarre, session
  ouverte ou non. Il ne charge rien : il démarre et arrête le serveur sur demande.
  Bibliothèque standard seulement.

### 1. Le PC : Wake-on-LAN et mot de passe

- Le Wake-on-LAN activé dans le BIOS et dans les propriétés de la carte réseau
  (Gestionnaire de périphériques, onglet Gestion de l'alimentation et Avancé). Note
  l'adresse MAC de la carte : `ipconfig /all`, ligne « Adresse physique ».
- Conseillé : un mot de passe sur le compte Windows, puisque le réveil à distance
  allume un PC qu'on n'a pas devant soi. Windows Hello (code PIN, visage) garde
  l'ouverture rapide. Sans mot de passe, ça marche aussi (étape 3).
- Avec un mot de passe : Tailscale en **Run unattended** (icône de Tailscale,
  Preferences). Sans ça, il ne se connecte qu'une fois la session ouverte, et le PC
  réveillé resterait injoignable devant l'écran de verrouillage.

### 2. Les secrets du serveur, dans WSL2

Le lanceur ne passe pas par `~/.bashrc` : il lit `~/.config/lalalang/serveur.env`
(une ligne `CLE=valeur` par réglage, hors du dépôt).

```bash
mkdir -p ~/.config/lalalang
printf 'MISTRAL_API_KEY=…\n' > ~/.config/lalalang/serveur.env
chmod 600 ~/.config/lalalang/serveur.env
```

Les autres variables du tableau ci-dessus s'y ajoutent de la même façon, et
`ASSIMIL_PORT=6157` si le serveur n'écoute pas sur 8000 (le port que `tailscale serve`
attend). Le journal du
serveur va dans `~/.cache/lalalang/serveur.log`.

### 3. Le lanceur, dans PowerShell en administrateur (Windows)

```powershell
powershell -ExecutionPolicy Bypass -File \\wsl$\Ubuntu\home\<toi>\projects\lalalang\server\lanceur\installer-tache.ps1
```

Le script crée la tâche planifiée « lalalang - lanceur du serveur », ajoute
`tailscale serve --bg --set-path /lanceur 8001`, puis lance la tâche. Options :

- `-SansMotDePasse` : pour un compte sans mot de passe. Windows refuse alors les tâches
  « session ouverte ou non », mais ouvre la session tout seul au démarrage : la tâche se
  lance à l'ouverture de session, sans fenêtre. Sans cette option, elle se lance au
  démarrage, session ouverte ou non, et Windows demande ton mot de passe.
- `-Distro` (sinon la distribution par défaut) et `-Dossier` (sinon
  `~/projects/lalalang/server`).

Vérifier : `curl.exe http://localhost:8001/etat` sous Windows, puis
`https://nom-du-pc….ts.net/lanceur/etat` sur l'iPhone.

### 4. Le réveil : UpSnap, sur le NAS

UpSnap doit déjà réveiller le PC depuis son interface web. Ensuite :

- Conseillé : un compte UpSnap pour l'app, avec seulement le droit d'allumer le PC
  (« power » sur cet appareil). Le compte administrateur marche aussi.
- UpSnap doit être joignable par le nom Tailscale du NAS. Vérifier sur l'iPhone,
  Tailscale connecté : `http://<nom du NAS>.xxxx.ts.net:8090` ouvre UpSnap dans Safari
  (le port est celui de ton installation).

### 5. Dans l'app

Réglages, « Réveil du PC · UpSnap » : le nom Tailscale du NAS (`nas.xxxx.ts.net`, port
8090 par défaut, `nas.xxxx.ts.net:5000` sinon), l'identifiant et le mot de passe du
compte (gardé dans le trousseau), et le nom du PC dans UpSnap si le compte voit
plusieurs appareils. UpSnap est joint en HTTP simple, à l'intérieur de Tailscale qui
chiffre déjà tout : iOS l'accepte pour `*.ts.net` (exception dans `AssimilES-Info.plist`),
pas pour une adresse IP `100.x.y.z`.

Si le PC ne se réveille pas alors qu'UpSnap répond, désactive le démarrage rapide de
Windows (Options d'alimentation), qui empêche souvent le réveil après un arrêt.

## Deux serveurs : prod et dev

L'app « lalalang » (prod) parle au serveur de prod ; « lalalang β » au serveur dev
(`README.md` du dépôt, « Deux apps ») :

| | Prod | Dev |
|---|---|---|
| Dossier (WSL2) | `~/projects/lalalang`, sur `main` | `~/projects/lalalang-dev`, un `git worktree`, sur la branche du chantier |
| Port | 6157 | 6158 |
| Réglages | `~/.config/lalalang/serveur.env` | `~/.config/lalalang/serveur-dev.env` |
| Adresse dans l'app | `nom-du-pc….ts.net` (HTTPS 443) | `nom-du-pc….ts.net:8443` (la β ajoute `:8443` d'elle-même) |
| Lancement | le lanceur, par Allumer / Arrêter de l'app de prod | à la main : `server/scripts/dev.sh`, au premier plan |
| Prises gardées | `ASSIMIL_GARDER_PRISES` de la prod | les siennes, dans le worktree dev |

Aucun des deux ne démarre tout seul avec le PC : le lanceur attend que l'app de prod le
lui demande, et le serveur dev ne tourne que dans un terminal. Les deux peuvent tourner
ensemble : chacun charge Whisper et la prononciation sur la carte graphique (16 Go), et
l'IA partage la même clé Mistral.

### Mettre en place le serveur dev (une fois)

Dans WSL2 :

```bash
cd ~/projects/lalalang && git fetch && git switch main && git pull --ff-only   # la prod revient sur main
git worktree add ~/projects/lalalang-dev dev
cd ~/projects/lalalang-dev/server && uv sync
grep -v -e '^ASSIMIL_PORT=' -e '^ASSIMIL_GARDER_PRISES=' ~/.config/lalalang/serveur.env \
  > ~/.config/lalalang/serveur-dev.env
printf 'ASSIMIL_PORT=6158\n' >> ~/.config/lalalang/serveur-dev.env
chmod 600 ~/.config/lalalang/serveur-dev.env
```

`ASSIMIL_GARDER_PRISES`, s'il le faut au dev, prend un dossier à lui (par exemple
`essais/sortie/prises`, relatif au `server` du worktree dev). Puis, dans PowerShell
(Windows), le port HTTPS 8443 pour le dev, à côté de la prod :

```powershell
tailscale serve --bg --https=8443 6158
tailscale serve status    # 443 -> 6157 (et /lanceur -> 8001), 8443 -> 6158
```

Dans l'app β : Réglages, Serveur dev, le même nom Tailscale que la prod.

### Lancer le serveur dev

```bash
cd ~/projects/lalalang-dev && git switch <branche du chantier> && git pull
server/scripts/dev.sh      # Ctrl-C l'arrête
```

Le script refuse de tourner depuis le dossier de prod, sans `serveur-dev.env`, sur le port
6157, ou si le port est déjà pris. Une branche est prise par un seul worktree : la prod
garde `main`, le dev prend `dev` ou la branche du chantier.

### Mettre à jour la prod

Une fois `dev` passé dans `main` (après validation dans la β) :

```bash
cd ~/projects/lalalang && git switch main && git pull --ff-only && cd server && uv sync
```

Puis, dans l'app de prod, Arrêter et Allumer le serveur. Sur le Mac :
`git switch main && git pull --ff-only && scripts/installer.sh prod`.

## La langue

`app/langue/` mesure ce qu'écrit l'IA : les lemmes d'un texte (spaCy,
`es_core_news_lg`, le modèle qui a fait le lexique de l'app) et la part de mots
connus de l'apprenant. Les noms propres, les nombres et la ponctuation ne comptent
pas ; un mot est connu si son lemme ou sa forme est dans la liste envoyée par l'app.
spaCy rate souvent l'impératif à pronom collé (« dímelo », « siéntate ») : ces mots-là
sont relus à part (`analyse.py`). Le modèle tourne sur le processeur, en 1 à 2 ms
par phrase. Il mesure les répliques de la conversation quand l'app envoie les lemmes
connus (`allowed_lemmas`) : sous 85 %, l'IA réécrit la sienne plus simple, en recevant
les mots inconnus, deux fois au plus, et la meilleure version est gardée. Les mots du
profil (`words`) et ceux de la dernière phrase de l'apprenant comptent comme connus.
Il donne aussi les lemmes produits par l'apprenant au récapitulatif et à l'écrit. Il
vérifie enfin le texte du bloc 2 (`app/seance.py`) : sous 92 % de mots connus, l'IA le
réécrit, deux fois au plus, jusqu'à 95 % ; les mots nouveaux du jour comptent comme
connus. Sans spaCy, `/session/generate-input` répond 503 et `modules` ne cite pas
`session_input`.

Pour voir ses lemmes et sa couverture sur des phrases à soi :
`uv run python essais/langue.py` (voir le fichier).

## Converser sans l'app

`essais/appel.py` parle au serveur comme le fera l'app : l'ouverture, les tours
(enregistrements ou phrases tapées), puis le récapitulatif. Les répliques parlées
vont dans `essais/sortie/`.

```bash
uv run python essais/appel.py                    # au clavier
uv run python essais/appel.py tour1.m4a tour2.m4a
```

## Juger une phrase sans l'app

```bash
curl -F audio=@phrase.m4a -F "text=Una jarra, por favor." localhost:8000/pronunciation
```

La réponse, pour une jota et un r dits à la française (extrait) :

```json
{"words": [{"text": "jarra", "fault": true, "phonemes": [
   {"expected": "x", "heard": "ʁ", "fault": true, "reason": "zipa", "hint": false,
    "tip": "La jota se dit au fond de la gorge, comme un h fort et râpeux, sans vibrer comme le r français.",
    "score": -0.11, "threshold": -5.73, "start": 1.162, "end": 1.182}, …]}, …],
 "heard": "u n a x a r a p o r f a v o r", "seconds": 0.25}
```

`hint` marque un simple indice, pas une faute : un r roulé dit battu, ce que font
beaucoup de natifs. Une phrase prend environ 0,2 s.

## Le placement, le texte et la voix sans l'app

```bash
# Un défi jugé (les champs viennent de placement_challenges.json, plus la réponse)
curl -s localhost:8000/placement/evaluate -H 'Content-Type: application/json' -d '{"level": "B1",
  "items": [{"objective_id": "obj_064", "instruction": "Complète avec une supposition.",
             "prompt": "—¿Dónde está Ana? —No sé, ___ en el gimnasio.", "expected": ["estará"],
             "also_correct": ["debe de estar"], "check": "Le futur de probabilité montre l'objectif.",
             "answer": "No sé, debe estar en el gimnasio."}]}'

# Deux phrases dites : un .m4a chacune, en base64
curl -s localhost:8000/tts -H 'Content-Type: application/json' \
  -d '{"sentences": ["Hacía frío.", "El tren llegó tarde."]}' \
  | python3 -c 'import sys, json, base64
for i, a in enumerate(json.load(sys.stdin)["audios"], 1):
    open(f"phrase{i}.m4a", "wb").write(base64.b64decode(a["audio"]))'
```

Le texte du bloc 2 demande les lemmes connus : `essais/texte.py` l'écrit comme le
serveur, sans passer par lui.

## Essais de modèles

`essais/` mesure un modèle avant de le brancher sur l'app : `essais/README.md`.

## Tests

```bash
uv run pytest -q
```
