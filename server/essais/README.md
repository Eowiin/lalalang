# Essais de modèles, sur le PC

Des scripts pour mesurer un modèle avant de le brancher sur l'app (principe 5 du
cadrage v2). Ils tournent sur le PC, dans WSL2, à côté du serveur.

L'IA est Mistral, par son API : la clé dans `MISTRAL_API_KEY`, comme pour le serveur
(`server/README.md`). Le premier essai, `conversation.py` (Whisper, Qwen3 par Ollama et
XTTS, sans serveur), et `llm.py` (Qwen3 et Mistral côte à côte) ont été retirés le
2026-11-18, avec Ollama : le serveur et `appel.py` font la conversation, `objectif.py`,
`placement.py` et `texte.py` mesurent l'IA.

## Si ça coince

- **Une bibliothèque CUDA introuvable** (`libcublas`, `libcudnn`) au chargement de
  Whisper : faster-whisper cherche les bibliothèques de NVIDIA installées avec
  PyTorch. Indique-lui le chemin :
  ```bash
  export LD_LIBRARY_PATH=$(uv run python -c \
    'import nvidia.cublas.lib as b, nvidia.cudnn.lib as d; print(b.__path__[0] + ":" + d.__path__[0])')
  ```
- **`nvidia-smi` ne répond pas** dans WSL2 : les modèles tournent sans la carte
  graphique. Vérifie le pilote NVIDIA de Windows.
- **`L'IA (Mistral) demande la clé`** : `export MISTRAL_API_KEY=…` avant de lancer.

## `whisper_contexte.py` : la dernière réplique de l'IA, comme amorce de Whisper

Whisper peut recevoir un texte qu'il prend pour ce qui précède (`initial_prompt`),
et dont il reprend plus volontiers les mots. Si l'IA vient de parler de « Jaén »,
il reconnaîtra peut-être mieux « Jaén » dans ta réponse. Le risque : qu'il
« entende » des mots de l'IA que tu n'as pas dits. Le serveur sait le faire
(`ASSIMIL_WHISPER_CONTEXTE=1`), mais c'est **désactivé** tant que ce n'est pas mesuré.

1. Converse par `appel.py` avec des enregistrements. Chaque tour enregistré est noté
   dans `essais/sortie/corpus-whisper.json`, avec la réplique de l'IA qui le
   précédait et ce que Whisper a compris.
2. Dans ce fichier, écris pour chaque tour ce que tu as **vraiment** dit (`attendu`).
   Une entrée laissée vide est ignorée.
3. Compare :

```bash
uv run python essais/whisper_contexte.py essais/sortie/corpus-whisper.json
```

Le script transcrit chaque enregistrement sans amorce, puis avec, et compte les
mots justes. Les mots se comparent sans casse, ponctuation ni accents écrits, comme
dans le récapitulatif de l'app. Il affiche les tours où les deux transcriptions
diffèrent, puis le bilan : le taux de mots justes, les mots entendus à tort, et le
nombre de tours où l'amorce fait mieux ou moins bien.

## `langue.py` : les lemmes et la couverture d'un texte

Charge spaCy seul, comme le serveur, et prend pour « connus » les N premiers lemmes du
lexique de l'app (1500 par défaut). Chaque mot est affiché avec son lemme, les inconnus
avec un astérisque, puis la couverture. À lancer sur des répliques réelles de l'IA,
pour voir si les lemmes tombent sur les clés du lexique.

```bash
uv run python essais/langue.py
uv run python essais/langue.py -n 800 "Siéntate y cuéntame qué pasó."
uv run python essais/langue.py -f replique.txt
```

## `objectif.py` : l'objectif du jour

Charge l'IA et spaCy, sans Whisper ni la voix. Sur obj_031 (imparfait et indefinido),
niveau A2 :

1. le **récapitulatif** d'une conversation aux fautes connues : corrections (celles
   que le serveur écarte, identiques à la phrase de départ, sont marquées ✗), et
   chaque tentative de l'objectif jugée ;
2. la **correction d'un écrit** fautif (temps du passé, accents) et le texte corrigé ;
3. les **répliques mesurées** de chaque mode (libre, jeu de rôle, rapide), ouverture
   puis un tour, avec les 800 premiers lemmes comme connus : chaque version avec sa
   couverture et ses mots inconnus, la version gardée marquée.

Sous chaque partie, ce qu'un bon résultat doit trouver.

```bash
uv run python essais/objectif.py
uv run python essais/objectif.py -n 1500
```

## `placement.py` : les défis du placement

Charge l'IA seule. Douze défis du paquet (A1 à B2), trois réponses chacun en général :
une qui montre l'objectif, une juste qui le contourne, une fausse. Aucune n'est
identique au paquet : toutes vont au juge. Chaque verdict s'affiche à côté de celui
qu'on attend (deux sont acceptés quand le cas se discute), avec l'analyse des
désaccords, puis le score et le temps de chaque appel (paquets de 10).

```bash
uv run python essais/placement.py
uv run python essais/placement.py -v   # toutes les analyses
```

## `texte.py` : le texte du bloc 2

Charge l'IA et spaCy. obj_031, niveau A2, un voyage en train qui tourne mal, 7 mots
nouveaux du thème, 150 mots visés, les 800 premiers lemmes comme connus. Chaque version
écrite s'affiche avec sa couverture, ses inconnus et les mots nouveaux employés ; puis
le texte gardé, sa traduction, les phrases de l'objectif repérées par le juge, et la
phrase de chaque mot nouveau, avec sa forme écrite (`new_occurrences` : le recto de sa
carte dans l'app).

```bash
uv run python essais/texte.py
uv run python essais/texte.py -n 1500 --mots 250
uv run python essais/texte.py --tts essais/sortie/texte   # et les m4a (XTTS)
```

## `amorces.py` : les amorces des débutants et la fin de scène (étape 5b)

Charge l'IA seule. Pour le premier objectif A0 et le premier A1 du paquet, en jeu de
rôle : l'ouverture et ses trois amorces (début de réponse et traduction), un tour et ses
amorces, puis la dernière réponse (`closing`), où l'IA doit conclure sans question. À
regarder : les amorces répondent-elles à la réplique, et sont-elles assez simples ?

```bash
uv run python essais/amorces.py
uv run python essais/amorces.py --niveaux A1 A2
```

## `cherches.py` : les mots cherchés et leur phrase (étape 6c)

Charge l'IA seule. Quatre conversations de débutant écrites d'avance (demandes « Je ne
sais pas le dire », français glissé dans une réponse, et une sans rien) passent au
récapitulatif, comme sur le serveur. Pour chaque mot cherché : le lemme, la phrase du
partenaire qui le donne (le recto de la carte) et sa traduction (le verso). Une phrase
que l'IA a reformulée ou inventée est écartée par le serveur, et le script le dit. À
regarder : la bonne phrase, une traduction juste, aucun mot oublié.

```bash
uv run python essais/cherches.py
uv run python essais/cherches.py --fois 3   # la stabilité
```

## `gravite.py` : la gravité des corrections (chantier 1, 2026-12-07)

Charge l'IA seule. Les conversations du téléphone (si sa base est copiée dans
`essais/sortie/telephone/`, la commande est en tête du script), puis six conversations et
écrits aux fautes plantées, chacune avec sa gravité attendue (faux amis en
`comprehension`, fautes d'objectif, accents en `detail`…). Chaque cas passe deux fois.
Le script marque ce que l'app montrerait (▶) et ce qu'elle replierait, puis fait le
bilan : fautes bien classées, non relevées, stabilité, corrections hors détail par cas.
Premier relevé : 18 bien classées sur 19 relevées, 24 gravités sur 25 stables.

```bash
uv run python essais/gravite.py
uv run python essais/gravite.py --une-fois
```

## `phrase.py` : corriger phrase par phrase (2026-12-08)

Charge l'IA seule. Les cas de `gravite.py`, jugés de trois façons, plusieurs fois : d'un
bloc (le serveur d'avant), phrase par phrase avec l'objectif, et « hybride » (le serveur
d'aujourd'hui : les phrases sans l'objectif, plus l'appel d'un bloc pour l'objectif, les
corrections d'une même phrase fusionnées). Pour chaque façon : fautes plantées relevées
et bien classées, corrections par cas, fausses corrections de phrases justes, doublons,
temps. Relevé du 2026-12-08 : d'un bloc 56/72, phrase par phrase 70/72 (3 fausses
corrections, 15 doublons), hybride 71/72 (aucune, aucun), 2,3 s en médiane.

```bash
uv run python essais/phrase.py
uv run python essais/phrase.py --fois 1 --paralleles 4
```

## `voix.py` : Voxtral, Pocket TTS et XTTS côte à côte (étape 5c)

Les mêmes phrases dites par chaque voix : des mots seuls (Pocket est connu pour couper
les phrases très courtes), des phrases du bloc 2, et des phrases chargées en θ, jota,
r et v. Pour chacune, le temps de synthèse, le facteur temps réel et la taille du .m4a.
Les fichiers vont dans `essais/sortie/voix/<voix>/`, à écouter. Sur le Mac, Pocket
(standard, processeur) dit une phrase du bloc 2 en 0,5 s, six fois plus vite que le
temps réel.

```bash
uv run python essais/voix.py
uv run python essais/voix.py --voix voxtral pocket
```

## `crosstalk.py` : garder le français d'une prise mélangée (étape 6a)

Un débutant répond parfois en français (« Quiero un… comment on dit… un couteau »).
Le serveur impose l'espagnol à Whisper, qui traduit ou écorche le français sans
prévenir. Le script compare cinq façons de transcrire sur 20 prises : `es` (le
serveur aujourd'hui), `multi` (Whisper, langue détectée morceau par morceau), `amorce`
(la même, avec une amorce bilingue), `voxtral` (Mistral, sans langue imposée ; ta
voix part chez Mistral, sauté sans `MISTRAL_API_KEY`) et `double` (Whisper en espagnol
puis en français imposés, et l'IA reconstitue la prise à partir des deux).

Les prises vont dans `essais/sortie/crosstalk/` (`01.m4a` … `20.m4a`, ignoré par git) ;
les phrases sont dans `PHRASES`, en tête du script, le français entre crochets. Une
phrase dite autrement se corrige dans `essais/sortie/crosstalk/attendu.json`
(`{"10": "Quiero un… [comment on dit…] …"}`).

Le bilan dit, par candidat, la part des mots espagnols retrouvés, les **bascules**
(une prise en espagnol pur dont moins de la moitié des mots est retrouvée) et les
prises où le français est gardé tel quel. Règle fixée avant de mesurer : aucune
bascule, au plus 2 points d'espagnol perdus face à `es`, le français gardé dans 80 %
des prises qui en ont. Ajouté après la première mesure de `double`, qui mettait parfois la
traduction à côté de l'original : pas plus de prises avec 3 mots en trop que `es`. Sinon, un bouton « Je ne sais pas le dire ».

Le script montre lui-même à Whisper les bibliothèques CUDA de NVIDIA (`LD_LIBRARY_PATH`),
puis se relance : pas besoin de l'`export` de « Si ça coince ».

```bash
uv run python essais/crosstalk.py
uv run python essais/crosstalk.py --candidats es,multi,amorce
```

### Les vraies prises de conversation

Les 20 prises lues ne montrent pas ce qui arrive en vraie conversation : Whisper y
réécrit parfois une prise mélangée tout en espagnol ou tout en français. Pour mesurer
sur tes vraies prises :

1. Lancer le serveur avec la variable, puis faire quelques conversations en A0-A1 :
   ```bash
   ASSIMIL_GARDER_PRISES=essais/sortie/prises uv run uvicorn app.main:app --host 127.0.0.1 --port 8000
   ```
   Chaque prise y est rangée (`01.m4a`, `02.m4a`…), et `entendu.json` dit ce que le
   serveur a compris et la réplique de l'IA à laquelle tu répondais. Les demandes
   « Je ne sais pas le dire » ne sont pas gardées : elles s'écoutent en français.
2. Réécouter les prises, et écrire dans `essais/sortie/prises/attendu.json` ce que tu as
   vraiment dit, le français entre crochets : `{"3": "Quiero [une carafe d'eau], por favor"}`.
   Seules les prises de ce fichier sont mesurées : inutile de toutes les relire, mais
   mets aussi des prises justes, pas seulement les bizarres.
3. Mesurer :
   ```bash
   uv run python essais/crosstalk.py --reelles --dossier essais/sortie/prises --candidats es,amorce
   ```

Rien ne sort du PC. Sans la variable, le serveur ne garde rien.

## `syntaxe.py` : la longueur des phrases et leurs subordonnées (chantier 4, 2026-12-14)

Le parseur de spaCy compte, phrase par phrase, les mots et les subordonnées conjuguées
(`app/langue/syntaxe.py`). Trois mesures :

```bash
uv run python essais/syntaxe.py                 # fiabilité : 60 phrases comptées à la main (sans l'IA)
uv run python essais/syntaxe.py ia              # ce que Mistral écrit, de A0 à B2
uv run python essais/syntaxe.py textes corpus.json   # un corpus gradué {"A1": [textes], …}
```

`ia` écrit, par niveau, 3 textes du bloc 2 (comme `/session/generate-input`) et 3 scènes de
jeu de rôle (l'ouverture et deux tours), avec les lemmes connus d'un apprenant du niveau.
Chaque niveau est confronté aux plafonds du serveur (`hors_plafond` : mots et
subordonnées, pas la profondeur), le texte coupé en phrases comme au serveur ; textes et
répliques sont gardés dans `essais/sortie/syntaxe-ia.json`.

Fiabilité (2026-12-14, sur le Mac) : 59 phrases sur 60 ont le bon nombre de subordonnées ;
la profondeur est juste 57 fois, les 3 écarts étant des « porque » rattachés à la
subordonnée plutôt qu'au verbe principal (ambigus). Le parseur ne coûte rien de plus : 3 ms
pour 73 mots, avec ou sans lui.

`ia` (2026-12-16, sur le PC) : Mistral tient déjà les plafonds. Les 8 phrases B1 « hors
plafond » ne l'étaient que par la profondeur, que l'essai plafonnait en plus du serveur :
il juge désormais comme lui. L'essai a montré deux choses, corrigées : le parseur ne
coupait pas toujours après « ? » ou « ! » (« ¡Qué bien que estés bien!\n¿Qué tal el día
hasta ahora? », une phrase de 11 mots), d'où le découpage avant lui (`decouper`) ; et B2
refusait des phrases naturelles à 3 subordonnées, il en admet 3.

## `debit.py` : le débit de la voix (chantier 4, 2026-12-14)

Voxtral (Elena) lit les 60 phrases de `syntaxe_phrases.json` à sa vitesse propre : syllabes
par seconde, silences du début et de la fin retirés. Puis le débit qu'entendrait
l'apprenant à chaque niveau (vitesse propre × 0,9 du serveur × le facteur de l'app), et
une même phrase écrite à chaque niveau dans `essais/sortie/debit/`, pour l'oreille.

```bash
uv run python essais/debit.py
```

Résultat (2026-12-16, sur le PC) : Elena dit 6,8 syllabes par seconde à sa vitesse propre.
Avec les premiers facteurs (0,80 → 1,10), l'apprenant entendait 4,9 (A0), 6,1 (B2) et 6,7
(C2) syllabes par seconde, sous le débit natif (7,5-8). C1 et C2 passent à 1,15 et 1,25 :
7,0 et 7,7 syllabes par seconde ; A0 à B2 ne changent pas.

## `taches.py` : les tâches « je peux… » (chantier 5, 2026-12-17)

Avant de faire du jeu de rôle du bloc 3 une tâche à enjeu, deux mesures sur trois tâches
(prendre un rendez-vous, A2 ; se plaindre d'un achat, B1 ; négocier un report de loyer, B2) :

1. **L'obstacle** : un apprenant scripté demande, insiste, puis propose une autre solution.
   À lire : l'IA cède-t-elle trop tôt (dès la demande), au bon moment, ou jamais ?
2. **Le juge** : 13 conversations écrites à la main avec l'issue attendue (réussie,
   partielle, ratée), dont des réussites avec fautes et en contournant la grammaire. Deux
   passages à température 0 pour la stabilité.

```bash
uv run python essais/taches.py              # les deux (environ 50 appels)
uv run python essais/taches.py --juge       # le juge seulement
uv run python essais/taches.py --obstacle   # l'obstacle seulement
uv run python essais/taches.py --juge --version 2   # le juge 2 seulement
```

Résultats du 2026-12-17 (mistral-small) :
- **L'obstacle tient.** Sur 6 scènes, l'IA ne cède jamais à la première demande. Elle cède
  quand l'apprenant explique ou propose (tour 2 ou 3). Au loyer, elle contre-propose
  (70 % tout de suite, le reste le 5), comme un vrai propriétaire. Défauts mineurs : elle
  finit souvent sur une question au lieu de clore la scène, et la secrétaire tutoie.
- **Le juge 1** (une étiquette) : 11/13 issues justes, 13/13 stables, 0,7 s par appel.
  Il donne « reussie » quand le vendeur devine tout à la place de l'apprenant, et
  « partielle » à un apprenant qui change de sujet. D'où le **juge 2** : quatre constats
  (but atteint, porté par l'apprenant, renonce, compris), l'issue déduite dans le code.
- **Le juge 2** : 11/13, 13/13 stables, 0,8 s. Il corrige les deux erreurs du juge 1, mais
  il prend « je vous rappelle » pour un renoncement (ratée au lieu de partielle), malgré la
  consigne. **Décision** : seule une réussite compte pour la mesure, et l'app ne dit que
  « réussie » ou « pas encore », avec la raison. Sur cette question-là, le juge 2 a 13/13
  (le juge 1 : 12/13, il donne réussie quand le vendeur devine tout). Le serveur prendra
  le juge 2 ; « partielle » et « ratée » ne servent qu'à l'essai.
- **Depuis l'étape 3** (même jour), l'essai prend la consigne (`consigne`, avec
  `Profil.task`) et le juge 2 (`Constats`, `CONSIGNE_JUGE_TACHE`) du serveur. Relancer
  `--obstacle` vérifie les deux corrections de la consigne : clore la scène, vouvoyer dans
  les rôles formels (la secrétaire, le vendeur).

## `prononciation/` : le jugement des sons, sur les prises du 10 novembre

Le prototype du 10 novembre (README principal, « L'accent au phonème »), repris
pour tourner sur le PC, puis remplacé le 13 novembre par la méthode de
spanish-pronunciation-coach, le projet de recherche du PC. Depuis, l'analyse est
passée dans le serveur (`app/prononciation/`, modules du coach dans
`app/prononciation/coach/`) ; les scripts d'ici l'importent de là :

- **GOP aligné** : la phrase attendue est alignée de force sur les sorties du wav2vec2
  phonétique, et chaque phonème reçoit la probabilité de ses réalisations acceptées.
  Seuils par phonème tirés de 1899 phrases natives d'Assimil (quantile 0,002 ; 0,01
  pour /θ/), là où le prototype n'avait que quelques voix natives.
- **Les r jugés dans le signal** : battu ou roulé se compte aux contacts de la langue
  dans l'énergie. Aucun modèle ne sépare les deux de façon fiable.
- **ZIPA** (un second modèle phonétique, petit, en ONNX sur le CPU) entend ce que le
  wav2vec2 n'entend pas : le r français ([ʁ]) à la place d'un r ou d'une jota, et le
  [v] à la place d'un /b/ écrit v. Ses seuils (`app/prononciation/seuils_zipa.json`) sont tirés des
  mêmes natives par `calibrer_zipa.py`. Licence CC-BY-NC-SA : bon pour l'essai, pas
  pour une app publiée.

`rejouer.py` fait passer l'analyse sur les 16 prises du test (8 phrases, soignées
puis avec les fautes d'un francophone), puis donne le bilan.

```bash
# Sur le Mac, une fois : les prises et leur texte, hors dépôt, à copier sur le PC.
python3 server/essais/prononciation/empaqueter.py ~/Desktop/prises-10-novembre

# Sur le PC :
uv run python essais/prononciation/rejouer.py ~/prises-10-novembre
ASSIMIL_PRONONCIATION_MODELE=lv60 uv run python essais/prononciation/rejouer.py ~/prises-10-novembre
```

`ASSIMIL_PRONONCIATION_MODELE` choisit le wav2vec2 parmi ceux dont les seuils sont
calibrés : `xlsr53` (le défaut, `facebook/wav2vec2-xlsr-53-espeak-cv-ft`), `lv60`, `cnam`.

**Les résultats**, sur les mêmes 16 prises :

| | θ dit s | jota dite r français | r dit r français | v dit v | **Total** | Signalés en prise soignée |
|---|---|---|---|---|---|---|
| Prototype du 10 novembre | 4/7 | 0/4 | 1/18 | 3/5 | **8/34** | **24/218** |
| Méthode du coach (13 novembre) | 6/7 | 3/4 | 17/18 | 3/5 | **29/34** | **12/218** |

Les signalés de la prise soignée ne sont pas tous à tort : sur 12, il y a 4 θ dits
[s] et des r battus ou roulés à contretemps, deux habitudes déjà relevées sur les
autres prises de la même voix (dans le coach). Le r roulé dit battu n'est qu'un
indice, pas une faute (voir plus bas).

`extraits.py` découpe chaque mot signalé en un court wav, pour juger la faute à
l'oreille.

**Sur des voix inconnues** : `common_voice.py` tire des phrases de Common Voice
espagnol (lu en flux dans l'archive de 52 Go, hors dépôt), et `evaluer.py` mesure
l'analyse sur ce manifeste.

```bash
uv run --with datacollective python essais/prononciation/common_voice.py ~/common-voice-es --archive ARCHIVE
uv run python essais/prononciation/evaluer.py ~/common-voice-es/manifeste.tsv
```

Sur 400 phrases de 270 natifs d'Espagne, 1,3 % des sons sont signalés (247/19 713),
et 272 phrases sur 400 n'ont aucune alerte. Fausses alertes par faute visée : θ 4/335,
jota 0/129 par ZIPA, r français 5/1312, v 4/204. Une partie vient des mots anglais des
phrases (*price*, *Jennifer*…). Le r roulé dit battu n'est plus qu'un indice : 34 des 64 /r/ natifs jugés sont
battus, contre 18 sur 206 chez Assimil. Ce n'est pas le détecteur qui se trompe :
sur le signal (*carrera*, *herramientas*, *concurrentes*), on voit un seul contact
bref entre deux voyelles. En lecture courante, beaucoup de natifs ne roulent pas.

**Un accent français de synthèse** : XTTS v2 lit les 8 phrases du test en espagnol,
puis en mode français, ce qui donne un fort accent francophone (2 voix × 2 tirages).
En espagnol, 0,7 % des sons sont signalés (surtout le θ dit [s] d'une des voix, qui
fait vraiment le seseo). En mode français, les fautes visées sortent presque toutes :
θ 24/28, jota 16/16 (dite [ʒ]), r 70/72, v 19/20. L'accent est caricatural (19 % des
sons signalés), plus fort que celui d'un apprenant. Common Voice n'a pas de francophones
utilisables (un seul, d'accent mexicain) : la détection chez d'autres francophones
reste à mesurer.

## `unite.py` : les unités

Une unité (`unites/a1/*.json`) réunit une situation, ses mots, sa grammaire, 6 compréhensions
orales, 6 écrites et une tâche. Leur ordre est dans `unites/carte.md`. Sans nom, le script
prend toutes les unités ; avec, seulement celles-là :

```bash
uv run python essais/unite.py --questions qui-es-tu ma-famille   # l'IA répond avec, puis sans le texte
uv run python essais/unite.py --audio qui-es-tu ma-famille       # les dialogues, par Kore et Charon
uv run python essais/unite.py --phrases manger-dehors            # les mots et phrases des leçons
uv run python essais/unite.py --voix                             # comparer des voix
```

Les dialogues sont dits par Google (Chirp 3 HD, `GOOGLE_TTS_API_KEY`), qui a de vraies voix
d'Espagne : Kore et Charon, choisies par Ethan le 2026-12-29. Voxtral 3.1 n'a qu'une voix
espagnole, Elena. Tout s'écoute dans `essais/sortie/unite/<id>/index.html`. `--audio` écrit aussi
chaque réplique seule, pour l'app : `unites/audio/<id>/co1-01.m4a`.

Chaque mot porte un exemple (`example`) : une phrase, sa traduction, et la forme du mot dans la
phrase (`form`), que la carte à trou cachera.

Une question marquée ✗ a une réponse discutable, ou se devine sans le texte (au moins 7 fois
sur 10, options mélangées). Au premier passage de l'unité pilote, 15 questions sur 36 se
devinaient. Pour l'éviter :
- la bonne réponse n'est pas la plus banale (payer par carte, un menu du lundi au vendredi) ;
- elle ne se trouve pas par recoupement : « carne con verdura », entre « carne con ensalada »
  et « pescado con verdura », partage un mot avec chacune ;
- les deux autres sont crédibles, et de la même longueur ;
- pour A, B, C, les bonnes réponses ne se suivent pas dans cet ordre.

Mistral lit parfois mal un texte clair (une heure, un lien de famille) : relire la question
avant de la changer, et la garder si elle est juste.

## `missions.py` et `lecon.py` : les leçons

`missions.py` mesure le moteur des missions (`app/missions.py`) et la correction des textes
(`app/ecrits.py`) avec la vraie IA, sans voix. `lecon.py` passe par les routes d'un serveur lancé,
avec une voix de synthèse à la place de l'élève : elle prononce bien, donc l'essai ne dit rien d'un
débutant français.

```bash
uv run python essais/missions.py --juge --fois 2
uv run python essais/lecon.py --ecoute --mission --texte --url http://127.0.0.1:6158
```

Résultats du 2026-12-30, moteur déplacé dans `app/` :
- le juge : 140 tours, aucune case oubliée, une cochée à tort (une phrase toute en français) ;
- les textes neufs : 17 fautes sur 18, 1 texte juste sur 10 corrigé à tort, lors d'un passage ;
- un tour complet, voix comprise : 2,6 s en médiane, jusqu'à 12 s au pire quand l'IA doit parler ;
- un texte corrigé : 6 s environ.

Whisper et les mots très courts : « Té » seul devenait « T ». Les réponses possibles de la mission,
données comme texte d'amorce (« Café. Té. Agua. »), aident un peu : 152 prises sur 160, contre 149
sans rien. La carte de l'écran telle quelle fait pire (141). « Sí » seul reste parfois inaudible.
