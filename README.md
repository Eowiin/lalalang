# lalalang — app iOS personnelle d'espagnol

Apprendre l'espagnol d'Espagne en parlant : des leçons rangées en unités, avec une
IA pour converser et corriger, et le PC de la maison pour la voix et les jugements.

L'app est née autour du livre Assimil. Ses leçons, son lecteur et ses outils ont été retirés
le 2026-12-28 : il ne reste du nom que le projet Xcode (`AssimilES`), le bundle id et les
variables `ASSIMIL_*`. L'ancien code est dans l'historique git.

## Organisation

```
AssimilES/             sources SwiftUI
AssimilESTests/        tests unitaires ; AssimilESUITests/ : les parcours à l'écran
unites/                les unités : `carte.md` (le plan), un JSON par unité, leurs voix
Resources/curriculum/  lexique, objectifs et tâches : placement, vocabulaire, ancienne séance
scripts/               `installer.sh` : met la prod ou la β sur l'iPhone
tools/                 icônes, valeurs de référence de FSRS
server/                le serveur de la maison (FastAPI, PC fixe sous WSL2)
docs/                  décisions et plans (`moteur-adaptatif.md` d'abord)
```

## L'app aujourd'hui

Trois onglets :

- **Parcours** (`PathView`) : un chemin de leçons, une colline par unité. Il s'ouvre sur la leçon
  en cours. Toucher une leçon ou le titre d'une unité ouvre sa fiche, d'où l'on commence, continue,
  ou passe le test final si l'on sait déjà.
- **Révision** (`RevisionView`) : les cartes de vocabulaire, et la conversation libre.
- **Progrès** (`ProgressTabView`) : la série, le temps, et ce qu'on sait faire.

**Le A1 est complet** : 14 unités, 58 leçons, voix comprises. Le A2 n'existe pas encore ; le
chemin l'annonce seulement.

### Les unités et les leçons

Une unité est un fichier `unites/<niveau>/<nom>.json`, avec ses voix dans `unites/audio/<id>/`.
Rien dans l'app ne connaît une unité en particulier : `LearningUnit` lit ses données, et les écrans
les suivent. Ajouter une unité, c'est ajouter ses fichiers, avec ses deux dessins (`symbols`, des
SF Symbols).

Une leçon enchaîne les étapes que ses données contiennent (`LessonStep`) : Écouter, Comprendre,
Lire, Dire, Écrire, Mission, et le test final dans la dernière leçon de l'unité. Dire et la mission
orale demandent le PC ; à l'écrit, seule la correction en a besoin. On peut s'arrêter entre deux
étapes : `UnitLessonProgress` garde celles qui sont faites.

- **La mission** : une scène à jouer, avec des cases à remplir. Le serveur décide des cases et de la fin.
- **Le test final** : réussi avec 5 bonnes réponses sur 6. Passé sans faire les leçons, il marque
  l'unité comme sue.
- **Les mots** d'une leçon entrent en révision quand son étape « Comprendre » est finie (`LessonWords`).

### D'où viennent les Progrès

Un chiffre sans mesure n'apparaît pas : rien n'est estimé à la place.

| Ce qu'on voit | Ce qui le fait bouger |
|---|---|
| Je peux… | la phrase `can_do` d'une unité, acquise quand toutes ses leçons sont faites ou son test réussi |
| Niveau | le plus haut entre le placement et le dernier niveau dont toutes les unités sont finies |
| Mots produits | un mot de l'unité dit de mémoire ou écrit, deux jours différents (`LessonWords.recordProduced`) |
| Vocabulaire | le placement et les mots connus en révision |
| Grammaire | les points dont l'étape « Comprendre » est finie : vus, pas forcément maîtrisés |
| Prononciation | les phrases jugées à l'étape « Dire », quand la leçon travaille un son (premier essai, sur 30 jours) |
| Réflexe | rien aujourd'hui : seules les rafales de l'ancienne séance le mesurent. Le pilier ne s'affiche donc plus 14 jours après la dernière |
| Régularité | les jours avec au moins une minute d'étude, toutes activités confondues, sur 14 |
| Série | les jours de suite où une étape de leçon ou une révision a été finie |

Un mot produit n'est reconnu que sous sa forme du dictionnaire ou celle de son exemple : un verbe
conjugué autrement est oublié, plutôt que compté à tort.

### L'ancienne séance du jour

La séance en blocs (vocabulaire, texte, production, rafale) a laissé la place aux leçons. Son code
reste, mais ne se montre plus qu'en Debug, avec `ASSIMIL_OLD_SESSION`. Elle est décrite dans
`docs/moteur-adaptatif.md`, avec le placement, le lexique et les tâches « je peux… ».

## Les données de l'apprenant

Tout vit sur l'iPhone, dans SwiftData. Le contenu n'y entre pas : une carte désigne son mot
par un identifiant (`ItemID`, `lexique-es:V:casa`), sous forme canonique — minuscules,
Unicode composé, sans « : » ni « # » (`VocabItem`) —, pour qu'un mot n'ait jamais deux clés.

- `Card` (un mot sous un angle), `ReviewLog` (chaque revue, ajoutée et jamais modifiée :
  la source de vérité), `StudyEvent` (le temps d'étude, par activité) et `DataMigration`
  (les reprises de données terminées, inscrites dans le stockage pour voyager avec une
  sauvegarde). `UnitLessonProgress` garde les leçons. Les tables du moteur adaptatif sont dans `AdaptiveState.swift`.
- **Pas de migration SwiftData personnalisée** : on ajoute ou retire des tables, et une
  tâche de l'app recopie les données s'il le faut.
- **`key` et non `id`** : sous `@Model`, `id` entre en conflit avec celui d'`Identifiable`.

### Ce qui reste d'Assimil dans les données

Les cinq tables des leçons (`LessonProgress`, `DifficultSentence`, `StudyDay`,
`DailySession`, `CourseAnchor`) sont retirées du schéma ; `MigrationTests` vérifie qu'un
stockage qui les contient s'ouvre et garde le reste. Au premier lancement, une seule fois et
dans cet ordre : les mots appris chez Assimil entrent dans le lexique (`LexiconMigration`),
l'ancien statut « actif » se sépare (`LexemeStatusMigration`), puis les cartes d'Assimil sont
supprimées avec leur journal (`AssimilCardsRemoval`). Le temps passé sur les leçons reste
dans le temps total, et ses jours dans la série (`Streak.dates`).

### Sauvegarde

Réglages › **Exporter une sauvegarde** range dans Fichiers un dossier daté
(`AssimilES-sauvegarde-2026-11-06-1530/`) avec `default.store`, `default.store-wal`
et `default.store-shm`. Les trois fichiers vont ensemble : SQLite garde les
écritures récentes dans `-wal` tant qu'il ne les a pas reportées dans le fichier
principal, et le `.store` seul pourrait perdre les derniers jours. Le contexte est
sauvegardé juste avant la copie (`StoreBackup`).

Pas de restauration dans l'app : c'est un filet de sécurité, pas une fonction
d'usage. Pour restaurer, à la main :

1. Récupérer le dossier sur le Mac (Fichiers → AirDrop, ou iCloud Drive).
2. Xcode › Window › Devices and Simulators › l'iPhone › AssimilES › *Download
   Container…*, remplacer les trois fichiers de
   `AppData/Library/Application Support/` par ceux de la sauvegarde (en supprimant
   un `-wal` ou `-shm` absent de la sauvegarde), puis *Replace Container…*.

Pour simplement lire une sauvegarde sur le Mac : `sqlite3 default.store` ouvre les
trois fichiers ensemble, ou lancer l'app dans le simulateur avec `ASSIMIL_STORE`
pointant vers une copie.

## Réviser le vocabulaire

Les mots des leçons et ceux cherchés en conversation reviennent en cartes, à la Anki, dans
l'onglet Révision ; le chemin le rappelle juste avant la leçon en cours, sans rien bloquer. Au recto, la phrase où le mot a été vu
(`recognize`), puis, une fois le mot connu, la même phrase à trou (`recall`). La logique est
dans `VocabStudy` et `VocabSession` (`VocabStudyTests`), l'écran dans `VocabReviewView`.

- **Au plus 20 nouvelles cartes par jour**. Une carte
  n'existe en base qu'à sa première note.
- **La carte `recall` n'arrive qu'une fois `recognize` connue** : en révision **et** réussie
  un autre jour que celui de sa découverte.
- **Ce qui est dû** : une carte en révision due ce soir l'est dès ce matin. Une carte en
  apprentissage (1 puis 10 minutes) attend ses minutes et revient dans la même séance ; s'il
  ne reste qu'elle, elle passe en avance (jusqu'à 20 minutes).
- **Le temps** : celui de l'écran, plafonné à une minute par carte.
- **« Retirer ce mot »** désactive ses deux cartes : il ne revient plus.

**Les cartes de mots sont notées, et FSRS les espace** (`Model/FSRS.swift`). C'est
FSRS-6, porté de l'implémentation officielle (py-fsrs 6.3.2) et vérifié contre elle
revue par revue (`FSRSTests`, valeurs tirées de `tools/vocabulaire/fsrs-reference.py`).
Paramètres par défaut, rétention visée 90 %, sans optimisation ni « fuzz » ; étapes
d'apprentissage d'Anki (1 puis 10 minutes, 10 minutes en réapprentissage). Quatre
notes : À revoir, Difficile, Bien, Facile ; chaque revue va au journal avec sa note
(`ReviewLog.rating`, contexte `graded`), ce qui permettra d'optimiser un jour.
`Card` garde l'état FSRS (`fsrsState`, `fsrsStep`, `stability`, `difficulty`) ; une
carte de mot est « connue » quand elle est passée en révision (`Card.isKnown`).

Deux détails de portage : `round` en Python arrondit les demis au pair (2,5 → 2),
et les jours écoulés y sont des tranches de 24 h, pas des jours calendaires. Le
port fait de même, sinon les échéances divergent d'un jour.

## Le serveur de la maison

Ce que l'iPhone ne peut pas faire tourner, le PC fixe le fait : la conversation, les missions,
la correction des textes et le jugement de la prononciation (`docs/cadrage-v2.md`). Le serveur vit dans
`server/` ; son installation (WSL2, Tailscale, `tailscale serve`) est décrite dans
`server/README.md`.

L'app ne gère pas la connexion : Tailscale la fait, et l'app ne connaît qu'une adresse,
saisie dans Réglages, Serveur. `ServerStatus` interroge `GET /health` au lancement,
au retour au premier plan et à la demande. Le voyant dit pourquoi le serveur ne répond
pas (Tailscale éteint, serveur non lancé, certificat, version d'API). Sans serveur,
rien ne change : les modules qui en dépendent ne s'afficheront que s'il est en ligne.
Les données de l'apprenant restent sur l'iPhone. Le serveur ne garde rien, sauf les prises de
voix si on le lui demande pour un essai (`ASSIMIL_GARDER_PRISES`). L'IA, elle, est celle de
Mistral : ce qui lui est envoyé sort de la maison.

### La conversation

Quand `/health` annonce `conversation`, l'onglet Révision propose une conversation libre
(`ConversationView`). On y parle en **talkie-walkie** : l'IA ouvre et propose un
sujet. On touche le micro pour parler, puis on touche à nouveau pour envoyer. Ce
que Whisper a compris s'affiche en bulle, et la réponse se lit à voix haute ; on peut
la réécouter. La règle vit dans `ConversationSession`. `ConversationClient` parle au
serveur, et `ConversationAudio` passe par `VoiceRecorder`. Les deux se remplacent par
des faux dans les tests.

- **L'iPhone tient l'historique** et l'envoie à chaque tour. Les prises et les
  répliques ne vivent que le temps de la conversation, dans le dossier temporaire.
- **Un échec ne perd rien** : le tour reste prêt, et « Réessayer » le renvoie tel
  quel. La raison affichée vient du serveur quand il en donne une (« Mistral ne
  répond pas : le PC a-t-il accès à internet ? »).
- **Le texte de l'IA peut se masquer** (Réglages, Conversation). On écoute d'abord,
  et un appui montre la réplique écrite.
- **Le temps compte** dans `StudyEvent`, activité `conversation`, sans cours. Un
  silence de plus de deux minutes ne compte que pour deux.
- **« Terminer » montre le récapitulatif** (`ConversationRecapView`) : chaque phrase
  fautive, sa correction et la règle en une phrase. Les mots changés sont barrés en
  rouge dans la phrase dite, et en gras dans la corrigée (`WordDiff`). La comparaison
  ignore la casse, la ponctuation et les accents écrits, qui viennent de la
  transcription. Sans phrase de l'apprenant, « Terminer » revient simplement à l'écran d'avant.
- **Chaque conversation est gardée sur l'iPhone** (`ConversationRecord`) : l'échange
  et les corrections, en JSON, dans la forme où ils circulent avec le serveur. Elle
  est gardée même si on part par le bouton retour, ou si le récapitulatif échoue ;
  les corrections s'y ajoutent quand elles arrivent. Rien ne la réaffiche : elle
  attend le profil d'apprenant. C'est une nouvelle entité, ajoutée par migration
  légère.
- `ASSIMIL_FAKE_SERVER=1` (Debug) simule un serveur en ligne et un micro
  silencieux. Le test d'interface fait ainsi un tour complet, jusqu'au récapitulatif.

### La prononciation

Dans une leçon, elle se travaille à l'étape « Dire » (`PhraseDrill`) : on répète la phrase, et si
tous les mots y sont, le serveur juge les sons que la leçon travaille. Un seul conseil à la fois,
deux essais au plus, et le jugement est gardé (`PronunciationRecord`, leçon -2).

Le reste de cette section décrit le shadowing de l'ancienne séance, au bloc 2 : après l'écoute du texte, la partie « Répéter » (`ShadowingEntry`,
`PronunciationView`) propose **cinq phrases du texte au plus**. Pour chacune, on écoute
Elena à la vitesse du niveau, on touche le micro, on répète, et on touche à nouveau. Le
serveur juge chaque son en 0,2 s (`POST /pronunciation`). Sans le PC, la partie n'apparaît
pas.

- **Les phrases** (`PronunciationDrill.shadowing`) : deux qui emploient l'objectif du
  jour (`objective_hits`), puis celles qui contiennent les sons les plus ratés du dernier
  mois (`PhonemeStats.weakest`), puis, jusqu'à cinq, celles qui contiennent un autre son à
  travailler : θ (`z`, `ce`, `ci`), jota (`j`, `ge`, `gi`), r, ou `v`, repérés à
  l'orthographe. De 4 à 12 mots, avec leur voix, sans doublon, dans l'ordre du texte.
- **Une faute à la fois.** Le son fautif est marqué dans le mot, lettres en rouge
  (« ja**rr**a », `SpanishSpelling`). La première faute est détaillée dessous, en
  clair et sans alphabet phonétique (« Tu as dit un s. Il faut le th anglais. »,
  `SpanishSounds`), avec le conseil du serveur. Deux écoutes : son mot, découpé
  dans la prise, et le natif. Toucher un autre mot montre sa faute. Un indice (le r
  roulé dit battu) n'est souligné qu'en pointillé.
- **Les mots du serveur ne s'écrivent pas comme la phrase** : minuscules, sans
  ponctuation, les nombres en lettres. `PronunciationMatch` rattache chaque mot jugé
  à son mot affiché en repliant les deux comme `SpanishMatch`. S'il ne correspond pas
  (« 3 » contre « tres »), rien n'est souligné, plutôt que le mauvais mot.
- **On passe à la suite** sans faute, ou après une nouvelle tentative, même ratée :
  bloquer sur un son qu'on n'arrive pas encore à faire décourage. Si le serveur
  échoue, on renvoie la prise, ou on passe la phrase.
- **Le bilan** compte les sons fautifs de la séance, du plus fréquent au plus rare.
- **Chaque prise jugée est gardée sur l'iPhone** (`PronunciationRecord`) : la phrase,
  le numéro de tentative, les sons fautifs et le jugement complet en JSON (leçon -1 :
  le texte du bloc 2). Elle nourrit `PhonemeStats` et l'onglet Progrès. La prise audio,
  elle, ne vit que le temps de la séance.
- **Le temps compte** dans `StudyEvent`, activité `pronunciation`, sans cours.
- La règle vit dans `PronunciationSession`. `PronunciationClient` parle au serveur, et
  `PronunciationAudio` passe par `VoiceRecorder`. Les deux se remplacent par des faux
  dans les tests, et `ASSIMIL_FAKE_SERVER=1` juge fautif le premier mot qui a un r.

### Pourquoi l'accent se juge sur le PC, pas sur l'iPhone (#44)

Dire *quel son* corriger, en local, a été essayé sur Mac avant toute intégration :
un modèle de reconnaissance de phonèmes (`facebook/wav2vec2-xlsr-53-espeak-cv-ft`),
le texte converti en phonèmes castillans par des règles écrites à la main, un score
par phonème (GOP) et des seuils par phonème tirés des 1 637 phrases natives. Sur les
voix natives, c'était propre : 1,7 % de phonèmes signalés à tort.

**Le test sur la voix d'Ethan l'a écarté.** Huit phrases riches en sons pièges, dites
une fois soignées, une fois avec les fautes d'un francophone faites exprès partout :

| Faute faite exprès | détectée | signalée à tort dans la prise soignée |
|---|---|---|
| θ dit s | 4 / 7 | 2 / 7 |
| jota dite r français | 0 / 4 | 1 / 4 |
| r et rr dits r français | 1 / 18 | 3 / 18 |
| v dit v | 3 / 5 | 2 / 5 |

24 % des fautes détectées, et 11 % des phonèmes de la prise soignée signalés (24 sur
218) : *plus* que dans la prise fautive (16). Ce n'est pas un réglage de seuil : la
transcription libre du modèle, qui n'en dépend pas, écrit le r français « r », la
jota dite en r français « x », et entend le θ d'Ethan comme un s dans les deux
prises. Les deux fautes les plus courantes d'un francophone lui sont invisibles.

Pas de Core ML ni d'intégration, donc : ce modèle est écarté, et aucun modèle assez
bon ne tiendrait sur l'iPhone 11. Le prototype reste sur les branches
`recherche/prononciation-locale` et `recherche/prononciation-essai-voix`, hors de `dev`.

**Sur le PC, la méthode a changé, et les chiffres aussi** (#67) : un alignement forcé
avec des seuils tirés de 1 899 phrases natives d'Assimil, les r jugés dans le signal,
et ZIPA pour le r français, la jota dite en r et le v dit [v]. Sur les mêmes 16 prises :

| | θ | jota | r | v | Total | Prise soignée |
|---|---|---|---|---|---|---|
| Prototype de l'iPhone | 4/7 | 0/4 | 1/18 | 3/5 | **8/34** | 24/218 |
| Méthode du PC | 6/7 | 3/4 | 17/18 | 3/5 | **29/34** | 12/218 |

Sur 400 phrases de 270 natifs d'Espagne (Common Voice), 1,3 % des sons sont signalés.
Le r roulé dit battu n'y est qu'un indice : les natifs le font souvent. L'analyse tourne
sur le PC seulement (`server/app/prononciation/`), et l'app l'affiche dans le module de
prononciation. Reste ouvert : la mesurer sur d'autres voix de francophones.

## Interface

L'app suit iOS 26 et ses composants système ; un composant maison ne remplace un
composant système que pour une raison écrite dans le code. Les règles posées par la
refonte d'octobre 2026 :

- **Un écran, une action principale, en bas.** Le bouton principal est le bouton système
  en verre (`.glassProminent`, via `StudyPrimaryButtonStyle`) dans une `safeAreaBar` :
  le contenu défile dessous.
- **Deux bleus, deux rôles.** `StudyStyle.accent` pour le texte et les icônes,
  `StudyStyle.button` pour les fonds sous un libellé blanc (≥ 5:1 dans les deux modes).
- **Une seule représentation de la progression par écran.**
- **Rien d'affiché comme un bouton s'il ne fait rien** (la flamme de la série est un
  libellé, pas une pastille).
- **Grand texte : réagencer, pas tronquer** (`isAccessibilitySize`, `@ScaledMetric`).
- Les captures se font par un test d'interface sur le faux serveur ; on vérifie en
  clair, en sombre et en taille « accessibilité XL ».

### L'icône

L'icône de lalalang (`AppIcon`) : deux formes en miroir, couleur papier sur terracotta,
un « ll » ou deux voix qui se répondent. Ses sources sont les SVG de `tools/icone/`
(claire, sombre, teintée) ; `swift tools/make-icon.swift` en régénère les PNG.

## Deux apps : lalalang (prod) et lalalang β (dev)

Deux apps vivent côte à côte sur l'iPhone, chacune avec ses données :

- **« lalalang »**, l'app de l'apprentissage, celle de tous les jours. Bundle id
  `com.ethansaux.AssimilES`, configuration Release, compilée **depuis `main` seulement**.
- **« lalalang β »**, les chantiers en cours. Bundle id `com.ethansaux.AssimilES.dev`,
  configuration Beta (`AssimilES-beta.xcconfig`, schéma « AssimilES β »), icône bleu nuit
  à pastille « β » (`AppIconBeta`, `tools/icone-beta.py`), compilée depuis n'importe quelle branche.

Le bundle id sépare tout : base SwiftData, réglages (`@AppStorage`), trousseau (mot de
passe UpSnap), cache de voix, textes du bloc 2, enregistrements. Il n'y a ni App Group ni
iCloud qui les relierait. Dans le code, `AppVariant` (`#if BETA`) tient les seules
différences : la β parle au serveur dev (port 8443 quand l'adresse n'en donne pas) et
ne touche pas au lanceur du PC, qui ne sert que la prod.

```bash
scripts/installer.sh dev    # la β, depuis la branche courante
scripts/installer.sh prod   # la prod : refuse hors de `main`, si `main` n'est pas à jour
                            # avec origin/main, ou s'il reste des modifications locales
```

**La règle** : on développe et on essaie dans la β. `dev` ne passe dans `main` qu'une fois
le chantier validé dans la β ; puis on réinstalle la prod (`git switch main && git pull
--ff-only && scripts/installer.sh prod`) et on met à jour le serveur de prod
(`server/README.md`, « Deux serveurs »). `API_VERSION` reste le garde-fou : une app
refuse un serveur d'une autre version.

## Vérifier

Les tests de l'app, puis ceux du serveur :

```bash
xcodebuild test -project AssimilES.xcodeproj -scheme AssimilES \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:AssimilESTests
xcodebuild test -project AssimilES.xcodeproj -scheme AssimilES \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:AssimilESUITests
cd server && uv run pytest
```

Quatre variables, lues **en Debug seulement** : `ASSIMIL_STORE` (stockage isolé),
`ASSIMIL_FAKE_SERVER` (serveur imaginaire), `ASSIMIL_DAY_OFFSET` (décaler « aujourd'hui ») et
`ASSIMIL_OLD_SESSION` (l'ancienne séance à la place des leçons).

## Construire l'app

```bash
xcodebuild -project AssimilES.xcodeproj -scheme AssimilES \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Pour l'iPhone, `scripts/installer.sh prod|dev` (ci-dessus). À la main, sans passer par Xcode :

```bash
xcodebuild -project AssimilES.xcodeproj -scheme AssimilES -sdk iphoneos \
  -destination 'platform=iOS,id=<identifiant appareil>' \
  -allowProvisioningUpdates build
xcrun devicectl list devices          # pour retrouver l'identifiant
xcrun devicectl device install app --device <identifiant> <chemin>/AssimilES.app
```

L'équipe de signature (`DEVELOPMENT_TEAM`) est déjà renseignée dans le projet. C'est un
compte payant de l'Apple Developer Program : une app installée ainsi tient tant que son
profil de développement est valide (un an), pas 7 jours comme avec un compte gratuit.
Pour des mises à jour sans fil sur la durée, passer par TestFlight.

Le projet utilise les *synchronized file groups* de Xcode 16+ : tout fichier
ajouté sous `AssimilES/` est pris en compte sans toucher au projet.

`AssimilES-Info.plist` est à la racine et non sous `AssimilES/` (le groupe synchronisé le
copierait dans l'app en plus). Il contient `UIAppFonts` (les polices de `AssimilES/Fonts/`),
`UIBackgroundModes = audio` et les exceptions réseau d'UpSnap ; Xcode le fusionne avec
l'Info.plist qu'il génère.

**Les polices** de la refonte « Cadence » (`docs/refonte-cadence.md`) sont des
instances statiques des polices variables de Google Fonts (licence OFL, jointe dans
`AssimilES/Fonts/`) : Fraunces (opsz 28, SOFT 0, WONK 0), DM Sans (opsz 14) et
JetBrains Mono, fixées avec `fontTools varLib.instancer`. iOS applique mal une graisse à
une police variable embarquée. Une police ajoutée se déclare aussi dans `UIAppFonts`.
