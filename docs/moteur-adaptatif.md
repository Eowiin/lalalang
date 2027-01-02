# Le moteur adaptatif

**Validé le 2026-11-17.** Remplace le cadrage v3 (PR #80, parcours d'unités) : la
progression ne suit plus des leçons ni des unités, mais 125 micro-objectifs du CECRL
(A0 à C2), un lexique de fréquence et les sons faibles de l'apprenant. La séance est
un cycle d'un quart d'heure en 4 blocs, qu'on enchaîne autant qu'on a de temps (étape
5 ; jusque-là, une séance de 60 minutes par jour). La séance Assimil,
restée un temps sur l'accueil à côté, est retirée depuis le 2026-12-28.

## Décisions

1. **Hybride.** Ce qui doit être juste au mot près est écrit une fois et relu :
   les 125 micro-leçons (5 lignes au plus) et les 125 défis du placement. Seul le
   texte du bloc 2 est généré à la volée, encadré par un vérificateur spaCy.
2. **Le référentiel est un paquet**, `Resources/curriculum/es/`, lu par l'app
   (`CurriculumPack`). Le serveur reçoit de l'app ce dont il a besoin (le texte de
   l'objectif, les lemmes connus) : il n'en garde pas de copie.
3. **Le lexique est régénéré par script** (`server/scripts/build_lexicon.py`) :
   `es_core_news_lg` en contexte, filtre Hunspell, API castillane du serveur.
4. **L'état vit dans six tables nouvelles**, sans toucher aux anciennes. Les mots
   déjà travaillés dans Assimil y entrent une fois (`LexiconMigration`).
5. **L'objectif se juge au récapitulatif** (`/conversation/review`), pas après chaque
   tour : le serveur n'a qu'une carte graphique, et un appel de plus par tour
   allongerait chaque réponse.
6. **Le test de vocabulaire du placement se fait sur l'iPhone**, avec des non-mots
   (façon LexTALE) pour corriger la surestimation.
7. **Trois verdicts pour un défi** (2026-11-17) : objectif montré, correct mais
   objectif non montré (« debe de estar » au lieu du futur de probabilité ; on repose
   un défi, sans compter de lacune), faux. Le type du défi (`complete`, `translate`,
   `rewrite`) ne change rien au correcteur, à tous les niveaux.
8. **Le LLM et la voix passent derrière des protocoles** (`LLM` : Mistral depuis la
   décision 10 ; `TTS` : Voxtral, avec Pocket TTS en secours, depuis l'étape 5c ;
   XTTS v2 reste possible).
9. **Les jugements vont à Mistral** (2026-11-18), par `ASSIMIL_LLM_JUGE=mistral` :
   récapitulatif, écrit, puis placement. La conversation reste sur Qwen3, en local. À
   l'essai sur obj_031, Qwen3 8B corrigeait des phrases justes et jugeait l'objectif
   au hasard (tout validé, puis tout refusé, à température 0) ; Mistral presque sans
   faute, en 2 à 4 s.
10. **Tout passe par Mistral** (2026-11-18), conversation comprise ; Ollama et Qwen3 sont
    retirés, avec `ASSIMIL_LLM` et `ASSIMIL_LLM_JUGE`. Au placement (12 défis, 35
    réponses), Qwen3 8B en jugeait 28 justes en 21 s, Mistral 32 en 12 s ; il écrivait
    le texte du bloc 2 trop court (49 mots pour 150). La carte graphique ne porte plus
    que Whisper, XTTS et la prononciation. En échange, l'IA demande internet, et les
    phrases de l'apprenant partent chez Mistral.
11. **Une prod, une β** (2026-12-16). L'app change trop pour apprendre avec : l'app
    « lalalang » (prod) se compile depuis `main` seulement et garde la vraie progression ;
    « lalalang β » (`com.ethansaux.AssimilES.dev`, ses propres données) porte les
    chantiers. Sur le PC, deux serveurs : la prod (`~/projects/lalalang` sur `main`, port
    6157, le lanceur) et le dev (worktree `~/projects/lalalang-dev`, port 6158, lancé à la
    main). **On développe dans la β ; `dev` ne passe dans `main` qu'après validation dans
    la β, puis on réinstalle la prod et on met à jour son serveur.** `API_VERSION` reste le
    garde-fou entre une app et un serveur. Commandes : `README.md` (« Deux apps ») et
    `server/README.md` (« Deux serveurs »).

## Le paquet `curriculum/es/`

| Fichier | Contenu | D'où il vient |
|---|---|---|
| `objectives.json` | 125 micro-objectifs : niveau, titre, règle, consigne pour l'IA, critère de validation | Fourni par Ethan, 5 tableaux fusionnés en un |
| `microlessons.json` | Par objectif : 2 à 5 lignes en français, 3 exemples | Écrit par Claude, relu par Ethan |
| `placement_challenges.json` | Un défi par objectif : `complete`, `translate` ou `rewrite`, réponses qui montrent l'objectif (`expected`), réponses justes qui le contournent (`also_correct`), critère | Écrit par Claude, relu par Ethan |
| `lexicon.json` | 5 000 lemmes : rang, catégorie, API castillane, niveau estimé d'après le rang | `build_lexicon.py` |
| `pseudowords.json` | 80 non-mots plausibles | `build_lexicon.py` |
| `phonemes.json` | 28 sons et règles de prosodie, priorité pour un francophone | Fourni par Ethan |
| `themes.json` | Une trentaine de thèmes du quotidien pour le texte du bloc 2, en espagnol et en français | Écrit par Claude, relu par Ethan |
| `placement_sounds.json` | 6 phrases lues à froid au placement, pour les sons d'un francophone | Écrit par Claude, relu par Ethan |

## L'état de l'apprenant (SwiftData)

| Entité | Rôle |
|---|---|
| `ObjectiveProgress` | Un objectif : `locked`, `active`, `acquired`, `to_reinject` ; réussites spontanées. Acquis à 3 ; déblocage souple après 2 jours actif |
| `ObjectiveEvidence` | Journal jamais modifié : une production jugée (conversation, écrit, placement) |
| `LexemeState` | Un lemme : `seen`, `recognized`, `recalled`, `produced` ; `recalledAt` et `producedAt` à part. Le statut ne fait que monter |
| `PlacementResult` | Un passage du placement : vocabulaire estimé, niveau, objectif de départ, détail en JSON ; `completedAt` nil tant qu'il n'est pas validé (on reprend où on s'était arrêté) |
| `StudySession` | Un cycle de la séance (plusieurs par jour depuis l'étape 5a, `cycle`) : objectif, thème, avancement des 4 blocs, texte du bloc 2 gardé |
| `WritingRecord` | Un écrit du bloc 4 et sa correction |

Les clés sont préfixées par la langue (« es:obj_014 », « es:hablar »). Les cartes FSRS
restent dans `Card`. La sauvegarde copie le fichier SQLite : elle emporte ces tables
d'office.

Un mot devient **reconnu** quand sa carte `recognize` est connue (ou que le placement
l'a dit) ; **rappelé** quand sa carte à trou (`recall` du lexique) est connue ;
**produit** quand il a été dit ou écrit en conversation ou à l'écrit deux jours
différents. Seul le produit compte pour la maîtrise (voir le chantier 3 plus bas).

## Les contrats du serveur (API 2)

| Route | Entrée | Sortie |
|---|---|---|
| `POST /placement/evaluate` | `level`, `items[{objective_id, instruction, prompt, expected, also_correct, check, answer}]` (`instruction` optionnel) | `[{objective_id, verdict, analyse_courte}]`, `verdict` : `shown`, `correct_not_shown`, `wrong` |
| `POST /session/generate-input` | `level`, `theme`, `objective`, `known_lemmas[]`, `new_lemmas[6-8]`, `target_words` | `text`, `sentences[{es, fr}]`, `coverage`, `unknown_lemmas[]`, `new_used[]`, `objective_hits[]` (places des phrases, ou null), `attempts`, `new_occurrences[{lemma, sentence, form}]` (étape 4c) |
| `POST /tts` | `sentences[]` (40 au plus) | `audios[{text, audio}]` : un m4a par phrase, en base64 ; `seconds` |
| `POST /conversation/start`, `/turn` | `profile` étendu : `level`, `objective`, `mode` (`roleplay`, `speed`), `allowed_lemmas[]`, `hints` (5b), `task` (chantier 5) ; `/turn` : `closing` (5b), `ask` (6b) ; `history[]` : `ask` par message (6b) | + `coverage`, `attempts` (null sans `allowed_lemmas`), `hints[{es, fr}]` (null sans demande) |
| `POST /conversation/review` | + `objective`, `task` (chantier 5) | `corrections[]` : + `severity` (correction prioritisée), + `objective_uses[{said, valide, analyse_courte}]`, `lemmas_produced[]`, `searched[{fr, es, lemma, sentence, sentence_fr}]` (6b ; null au-delà de l'A1 sans demande ; `sentence`, `sentence_fr` en 6c, null si la phrase n'est pas dans une réplique de l'IA), `task_outcome{task_id, achieved, reason}` (chantier 5 ; null sans `task`) |
| `POST /writing/review` | `text`, `level`, `objective` | `corrections[]` (catégorie `orthographe` en plus, `severity`), `corrected_text`, `objective_uses[]`, `lemmas_produced[]` |

Tout champ nouveau est optionnel. Le serveur annonce l'API 2 depuis l'étape 3b, avec
l'app qui juge les défis : l'app exige l'égalité, et une app plus ancienne voit le
serveur hors ligne. `objective_uses` est null sans `objective` ; `lemmas_produced`
est null si spaCy n'est pas chargé.

Couverture du bloc 2 : 95 % de mots connus visés, nouvelle formulation par le LLM
sous 92 %. Les noms propres et les nombres ne comptent pas. Les mots nouveaux du jour
comptent comme connus. Les phrases de l'objectif (`objective_hits`) sont repérées par
le juge sur le texte gardé, avec le critère de l'objectif (null s'il ne répond pas) :
l'IA qui écrit les marquait mal.

Au placement, une réponse vide ou identique au paquet (casse et ponctuation mises à
part, accents gardés) est jugée sans l'IA. Les autres vont au juge par paquets de 10 ;
un défi oublié est rejugé seul, puis la route répond 503 plutôt que d'inventer un
verdict.

## Étapes

1. **Le paquet et les modèles** — fait (cette PR) : le référentiel, le script du
   lexique, les six entités, la reprise du vocabulaire Assimil, la relecture d'Ethan
   (110 objectifs OK d'emblée, 15 corrigés).
2. **Le serveur** : les protocoles `LLM` et `TTS`, spaCy, les routes ci-dessus.
3. **Le placement** : vocabulaire sur l'iPhone, défis jugés par le serveur, conversation
   de calibrage et sons. Plan validé le 2026-11-18, une PR par sous-étape :
   - **3a, le vocabulaire** (`VocabularyTest`, `PlacementView`) : le lexique coupé en
     10 tranches de 500 rangs ; 6 mots pleins (noms, verbes, adjectifs, adverbes) et
     2 non-mots par tranche, environ 80 questions. Les mots outils comptent comme
     connus. Part connue d'une tranche : (oui aux mots − oui aux non-mots) / (1 − oui
     aux non-mots). Arrêt après deux tranches de suite sous 20 %. Le niveau est celui
     du lemme dont le rang vaut l'estimation (A0 sous 150). Au-delà de 30 % de oui aux
     non-mots, l'écran prévient. Le résultat ouvre un passage non validé.
   - **3b, les défis** (`ChallengeWalk`, `ChallengeSession`, `PlacementCompletion`) : 4 défis par niveau (3 en A0), envoyés ensemble ; niveau
     réussi à 3 « montré » sur 4 ; un `correct_not_shown` fait poser le défi d'un
     autre objectif du même niveau, 2 fois au plus. On monte tant que ça passe, on
     descend si le premier niveau échoue. Écran du résultat, niveau modifiable. À la
     validation : les niveaux réussis `acquired` (défis faux : `to_reinject`), le
     premier objectif non montré du niveau de travail `active`, les mots testés « oui »
     reconnus. Le vocabulaire connu reste une frontière de rang (`lexiconEstimate`),
     pas des milliers de lignes `LexemeState` : un statut ne descend jamais, une
     frontière se déplace au test suivant. API 2.
   - **3c, la conversation de calibrage** (`CalibrationOutcome`, `ConversationCalibration`) :
     5 réponses, l'IA au niveau des défis, avec l'objectif de départ et les lemmes connus
     (frontière + mots reconnus, `KnownVocabulary`). Sur 3 phrases au moins, plus de la
     moitié corrigées propose un cran plus bas ; Ethan tranche. Les lemmes produits
     comptent tout de suite (reconnus, produits au deuxième jour de production) ; l'objectif
     jugé est gardé dans le passage, sans preuve (une seule tentative ne dit rien).
     Passable, et sautée sans le module conversation.
   - **3d, les sons** (`SoundCheck`, `placement_sounds.json`) : 6 phrases lues à froid,
     une fois chacune, sans natif ni correction (θ, jota, r, v, chacun dans 3 phrases au
     moins), jugées par `/pronunciation`. Chaque prise est gardée en `PronunciationRecord`
     (leçon 0) : elle nourrit `PhonemeStats` comme les autres. Le bilan (sons faibles,
     même seuil que le profil : 6 occurrences) est montré au résultat ; il ne change pas
     le niveau. Passable, et sauté sans le module prononciation.
4. **La séance du jour** : les 4 blocs, branchés sur l'accueil à côté de la séance
   Assimil. Plan validé le 2026-11-18, une PR par sous-étape :
   - **4a, le squelette** (`DailyPlanner`, `AdaptiveSessionView`) : la séance d'un jour
     est créée au premier passage sur l'accueil, une fois le placement validé.
     L'objectif est l'actif ; deux jours actif sans être acquis, il passe « à
     réinjecter » et le suivant s'ouvre. L'objectif à rappeler au bloc 4 est celui des
     « à réinjecter » revu le moins récemment. Les 7 mots nouveaux sont les premiers mots
     pleins au-delà de la frontière, inconnus de l'état. Le thème tourne dans
     `themes.json` (une trentaine, `es` pour le serveur, `fr` affiché). Ordre fixe des
     blocs, chacun passable ; séance faite quand les quatre sont faits ou passés. Le
     temps de chaque bloc s'affiche (15 min visées), sans chronomètre qui coupe.
   - **4b, Chirurgie** (`SurgeryBlockContent`, `MicroLessonView`) : trois parties à
     ouvrir, cochées quand elles sont finies (depuis la 4d) : les révisions quand la file
     du jour est vide (ou qu'il n'y a rien à revoir), les sons à la dernière phrase jugée,
     la micro-leçon quand on la referme. Depuis le 2026-12-17, les sons sont passés au
     bloc 2 (shadowing, plus bas) : le bloc 1 n'a plus que deux parties. Les révisions reprennent celles du vocabulaire (les mots
     du lexique les rejoignent en 4c) ; la micro-leçon de l'objectif (lignes, exemples à
     traduction cachée) ; la séance de prononciation centrée sur les sons faibles. Le
     temps du bloc compte les écrans ouverts ; le temps d'étude, lui, n'est pas compté
     deux fois.
   - **4c, Absorption** (`Absorption`, `AbsorptionPreparer`, `AbsorptionBlockContent`) :
     le texte du jour (170 mots visés) et sa voix, préparés en tâche de fond dès l'écran
     de la séance, pendant le bloc 1. Le texte est gardé dans `StudySession.inputData`,
     la voix sur le disque (`absorption/<séance>/NN.m4a`, demandée par paquets de 5 ;
     seule la séance du jour garde la sienne). Lecteur phrase par phrase : écoute,
     traduction à la demande, phrases de l'objectif marquées, mots nouveaux en gras. Les
     mots employés passent « vus » et gardent leur première phrase sur `LexemeState`
     (`contextES`, `contextForm`, `contextFR`, donnés par `new_occurrences`) ; un mot que
     l'IA n'a pas employé reste inconnu, et revient. Chacun devient une carte
     `recognize` du paquet `lexique-es`, dans la même file que les révisions (avant les
     nouvelles d'Assimil, sous le même plafond de 20 ; depuis le 2026-12-16, les mots
     d'Assimil ne sont plus proposés et leurs cartes, journal compris, sont supprimées
     une fois au démarrage, `AssimilCardsRemoval`) : recto la phrase, le mot en gras ;
     verso la traduction de la phrase. Une carte connue fait monter son mot
     (`recognize` : reconnu ; `recall` : rappelé ; depuis le chantier 3, seulement les cartes du lexique).
   - **4d, Conversation** (`SessionConversation`, `ConversationBlockContent`,
     `ConversationSetup`) : le jeu de rôle de l'objectif (`mode = roleplay`), au niveau de
     l'objectif, sans faute à surveiller. `allowed_lemmas` : les lemmes connus, plus les
     mots que le texte du bloc 2 a employés (`new_used`), qui vont aussi en `words`. Au
     récapitulatif, chaque `objective_uses` devient une preuve (source `conversation`),
     mais **une production ne compte qu'une réussite au plus** (2026-11-19) : une
     conversation, ou un écrit, n'acquiert pas un objectif seul ; il faut le réemployer à
     l'écrit ou un autre jour. Les `lemmas_produced` montent (`KnownVocabulary`). La partie
     se coche quand le récapitulatif est arrivé ; le bloc montre les emplois du jour et
     se refait. `ConversationSetup` sert aussi au calibrage du placement.
   - **4e, Automatisation** (`SessionAutomation`, `AutomationBlockContent`, `WritingView`,
     `WritingClient`) : deux parties, cochées quand leur correction est arrivée.
     - **La rafale** : automatiser ce qui est su, pas apprendre (réalignée le
       2026-11-20, elle ressemblait trop au jeu de rôle). `mode = speed` sans objectif ni
       `words` ; `allowed_lemmas` : les seuls mots connus, sans ceux du jour ; le niveau
       de l'objectif du jour. Le sujet (`topic`) est un thème familier : celui de la
       séance d'avant la plus récente qui diffère du jour, sinon celui du jour. Le
       serveur, en `speed` sans objectif, pose des questions faciles pour la fluidité.
       Cinq minutes visées par un décompte, sans couper. Pas de preuve d'objectif : les
       lemmes produits montent seuls.
     - **L'écrit** : la consigne est composée sur l'iPhone (le thème du jour, l'objectif
       entre guillemets). L'objectif rappelé et jugé est celui à réinjecter s'il y en a
       un, sinon celui du jour (2026-11-19) : c'est le seul moment où un objectif « à
       réinjecter » gagne une preuve. « Faire corriger » à 80 mots, avertissement
       au-delà de 120. Brouillon gardé ; l'écrit est gardé (`WritingRecord`) avant la
       correction, qui se relance après un échec. Preuves `writing`, une réussite au
       plus ; la catégorie `orthographe` est lue, et un accent changé ressort à l'écrit
       (`WordDiff`, `accents: true`). Les fautes de l'écrit nourrissent `ErrorPatterns`
       (2026-11-20, `docs/module-profil.md`, étape 2) : un écrit compte comme une
       conversation, son récapitulatif dit les fautes qui reviennent, et la consigne
       ajoute « Attention aux accents écrits » quand l'orthographe revient dans deux
       productions ou plus.

5. **Le cycle court** (2026-11-23) : la séance de 60 minutes devient un cycle d'un quart
   d'heure, à enchaîner selon le temps qu'on a (une personne qui a une heure en fait
   trois ou quatre d'affilée). Trois PR : 5a les cycles et les volumes, 5b les débutants
   (amorces de phrases en A0-A1, longueur de l'écrit selon le niveau), 5c la voix et les
   indicateurs (frontière lexicale, réflexe de la rafale).
   - **5a, les cycles** (`DailyPlanner.newCycle`, `StudySession.cycle`). Refaire trois
     fois de suite le même objectif avec les mêmes mots n'apprendrait presque rien :
     **chaque cycle a son objectif**.
     - Le **cycle 1** est celui d'avant : il fait avancer le parcours (objectif actif,
       déblocage souple), tire les 7 mots nouveaux du jour et rappelle l'objectif à
       réinjecter à l'écrit. Il est créé au premier passage sur l'accueil ; sa clé ne
       change pas (« es:2026-11-23 »).
     - Les **cycles 2 et suivants** se lancent depuis l'accueil (« Lancer un nouveau
       cycle »), une fois le précédent fait ou passé (clé « es:2026-11-23#2 »). Ils ne
       font jamais avancer le parcours : sinon une heure d'affilée ouvrirait trois
       objectifs en un jour. Leur objectif est repris : un « à réinjecter » d'abord,
       sinon un acquis à entretenir, chaque fois celui dont la dernière preuve est la
       plus ancienne et qui n'a pas déjà été travaillé aujourd'hui (le tour recommence
       quand tout y est passé). Ses preuves comptent pleinement : on le travaille un
       autre jour que celui où il était actif. Pas de mots nouveaux : le texte et le jeu
       de rôle reprennent ceux du jour. Le thème suivant, pour un texte neuf. L'écrit
       juge l'objectif du cycle (pas de rappel en plus).
     - Volumes : texte du bloc 2 à 95 mots (80 à 110) ; 10 cartes au plus par cycle au
       bloc 1 (celles en apprentissage qui reviennent, puis les dues, puis les
       nouvelles ; la partie se coche à la dernière, ou quand rien n'est à revoir ; la
       révision ouverte depuis l'accueil reste sans plafond) ; les sons faibles au
       premier cycle seulement (jusqu'au 2026-12-17 : le shadowing du bloc 2 revient
       à chaque cycle, sur le texte du cycle) ; rafale de 3 minutes ; 5 minutes affichées par bloc.
     - L'écrit et le bilan de conversation d'un cycle se lisent depuis son début
       (`startedAt`), plus depuis minuit. La rafale prend le thème du cycle d'avant
       (celui du même jour compte).
   - **5b, les débutants** (`LearnerLevel`, amorces, fin de scène), 2026-11-24. Le
     crosstalk (répondre en français en A0) est reporté : Whisper ne garde qu'une
     langue par prise, et un passage en français serait traduit ou écorché sans
     prévenir, puis jugé comme une production. À reprendre avec un essai sur des prises
     mélangées (Whisper `multilingual`, Voxtral, Azure ou Deepgram), ou un bouton « Je
     ne sais pas le dire » qui envoie une prise en français imposé.
     - **Le niveau de l'apprenant** (`LearnerLevel`) : celui de l'objectif actif, sinon
       celui du placement. Le texte du bloc 2, le jeu de rôle, la rafale, l'écrit et sa
       correction se règlent sur lui, pas sur l'objectif repris d'un cycle 2 : un
       apprenant B1 qui revoit un point A1 ne redevient pas débutant.
     - **Les amorces** (A0, A1) : le profil porte `hints` ; après chaque réplique, un
       second appel à l'IA (`structurer`, la scène en deux répliques) propose trois
       débuts de réponse de 2 à 5 mots, finis par « … », avec leur traduction. Il tourne
       pendant que la voix se fait ; s'il échoue, la réplique arrive sans amorces. Elles
       s'affichent au-dessus du micro tant que c'est à l'apprenant ; on répond toujours
       à la voix. La voix de l'IA est jouée à 0,85 (hauteur gardée), au bloc 3 et à la
       rafale.
     - **La fin de scène** (tous niveaux) : le jeu de rôle se tait après 6 réponses ; la
       sixième part avec `closing`, et l'IA conclut en son rôle, sans question. Le
       calibrage du placement garde sa limite sans conclusion.
     - **L'écrit** : 15 à 30 mots en A0-A1, 50 à 80 au-delà (80 à 120 avant).
   - **5c, la voix et les indicateurs** (2026-11-24), en trois PR.
     - **5c-1, la voix légère** (`VoxtralTTS`, `PocketTTS`, `TTSAvecSecours`,
       `VoiceCache`). La voix par défaut est **Voxtral**, celle de Mistral, par son API
       (Elena, `voice_483`) : une prosodie castillane naturelle, et des mots seuls
       entiers. Elle parle vite pour un apprenant : le serveur la ralentit à 0,9, hauteur
       gardée (`ASSIMIL_VOXTRAL_VITESSE`). **Pocket TTS** (Kyutai, Lola, le modèle
       standard, préféré au 24 couches à l'essai) prend le relais en local quand Mistral
       échoue, tarde (10 s) ou que le PC est hors ligne ; Voxtral est alors laissé de
       côté une minute, pour que chaque phrase n'attende pas le délai. Pocket tourne sur
       le processeur, six fois plus vite que le temps réel sur le Mac ; il est connu pour
       couper les phrases très courtes. `ASSIMIL_TTS=pocket` le force seul, `xtts` rend
       la voix d'avant. Phonon (Gradium) est écarté : sa licence (CC BY-NC) interdirait
       de sortir l'app. Comparaison à l'oreille : `essais/voix.py`.
     - **La voix du bloc 1** : la phrase d'une carte du lexique (au recto) et les trois
       exemples de la micro-leçon ont un haut-parleur. Leur voix est gardée pour
       toujours (`Application Support/voix/<version>/`, un .m4a nommé d'après la
       phrase) : une phrase n'est demandée qu'une fois, ce qui rend la voix en ligne
       presque gratuite. Changer de voix ou de vitesse sur le serveur demande de changer
       `VoiceCache.version` : le cache d'avant part au lancement suivant.
       Elle se prépare en tâche de fond dès l'écran du cycle, par paquets de 5 (les
       exemples de la micro-leçon d'abord, puis les phrases du lexique, la plus récente
       d'abord) ; une phrase pas encore prête est demandée seule à l'appui. Chaque
       phrase du texte du bloc 2 y est aussi copiée quand sa voix arrive : la carte d'un
       mot du texte a sa voix sans rien redemander, même après que la séance a effacé
       son dossier.
     - **5c-2, la frontière lexicale** (`LexicalFrontier`) : sur l'accueil, sous la
       séance adaptative, une fois le placement validé, « 1 240 mots sur 5 000 », une
       barre, et « Environ 84 % de l'espagnol courant ». Les mots connus sont ceux de
       `KnownVocabulary` (la frontière du placement, plus les mots reconnus, rappelés ou produits),
       limités au lexique. La couverture est la somme de leurs occurrences dans les
       sous-titres (`count`), rapportée à tous les mots du corpus (`total_count` de
       `lexicon.json`, 413 millions : les 50 000 formes de FrequencyWords, noms propres
       et formes écartées compris). Rapportée aux seuls 5 000 lemmes, les connaître tous
       ferait 100 % ; c'est en fait 92 %. Repères : 500 lemmes couvrent 79 %, 1 000
       en couvrent 84 %, 2 000 en couvrent 89 %. Arrondi à l'unité inférieure.
     - **5c-3, le réflexe de la rafale** (`ReflexMeter`, `VoiceOnsetDetector`) : en
       rafale seulement, l'app mesure le temps entre la fin de la réplique de l'IA (ou
       l'appui sur le micro qui la coupe) et l'arrivée de la voix dans la prise. C'est la
       voix qui compte, pas l'appui : toucher vite puis chercher ses mots n'est pas un
       réflexe. Le micro relève son niveau toutes les 50 ms ; les 150 premières ms après
       l'appui sont ignorées, et il faut deux relevés de suite au-dessus de −35 dB. Une
       réponse commencée en moins de 4,5 s est un réflexe : au-dessus du micro, « Réflexe
       ×3 · 2,1 s » à partir de deux d'affilée, et une réponse lente remet la série à
       zéro. Une prise annulée n'arrête pas le temps ; une prise où la voix n'est pas
       repérée ne compte ni pour ni contre. Le récapitulatif dit la moyenne (« tu prends
       la parole en 3,2 s ») et la meilleure série. Les temps sont gardés dans le
       `ConversationRecord` de la rafale (`reactionTimes`), pour suivre le réflexe d'un
       jour à l'autre : le pilier « Réflexe » de l'onglet Progrès (chantier 3).
6. **Le crosstalk** (2026-11-25) : répondre en français en A0-A1 sans que la prise
   soit jugée comme de l'espagnol.
   - **6a, l'essai** (`essais/crosstalk.py`, 20 prises d'Ethan : 6 en espagnol, 3 en
     français, 11 mélangées). Résultats du 2026-11-25 :

     | | espagnol | bascules | ajouts | français gardé | temps |
     |---|---|---|---|---|---|
     | `es` (le serveur) | 98,9 % | 0 | 3 | 4/14 | 0,18 s |
     | `multi` | 90,1 % | 0 | 2 | 8/14 | 0,29 s |
     | `amorce` | 98,9 % | 0 | 0 | 11/14 | 0,27 s |
     | `double` | 98,9 % | 0 | 4 | 8/14 | 0,94 s |
     | `voxtral` | 92,3 % | 0 | 1 | 12/14 | 0,35 s |

     Aucun ne passe la règle (80 % du français gardé, 2 points d'espagnol perdus au
     plus, pas plus d'ajouts que `es`). `amorce` la manque d'une prise. Constats :
     - l'espagnol imposé **traduit le français en silence** (« ¿Cómo se dice
       reservar? », « No he entendido la pregunta ») : le récapitulatif le compte
       comme une production. `amorce` ne le fait jamais ;
     - le mot français seul dans une phrase espagnole n'est rendu par aucun Whisper
       (« furchette », « brillante » pour « bruyante », vrai mot espagnol) ;
     - `double` (Whisper en espagnol et en français imposés, l'IA reconstitue) échoue :
       chaque passe traduit l'autre langue au lieu de la déformer, et l'IA ne peut plus
       savoir ce qui a été dit. En parallèle, les deux passes ne gagnent rien : elles se
       partagent la carte graphique ;
     - Voxtral garde le mieux le français mais met de l'espagnol en français, ou
       invente (« А то. ») ; Deepgram et Azure n'ont pas été essayés ;
     - la langue que Whisper donne pour la prise ne vaut rien (« fr » pour des prises
       mélangées, « ko » une fois) ;
     - un .m4a indexé à la fin (le Dictaphone) ne se décodait pas par un tube : le
       serveur passe désormais par un fichier temporaire (`decoder_16k`).
   - **Décision (6b, 6c)** : en A0-A1, le serveur transcrit avec l'amorce bilingue ;
     le français est repéré par l'IA, au récapitulatif ; un bouton « Je ne sais pas le
     dire » couvre le mot qui manque. À retirer s'il ne sert pas.
   - **Retiré le 2026-12-03** : en vraie séance, l'écoute bilingue écrivait en
     français des mots dits en espagnol (« y tú » devenu « et tu », « París »
     « Paris »), que le récapitulatif comptait comme des fautes. Le serveur impose
     l'espagnol à tous les niveaux ; le français passe par « Je ne sais pas le dire ».
     Le paragraphe suivant décrit l'écoute d'avant.
   - **6b, le serveur** (`Ecoute`, `langue_d_ecoute`, `MotCherche`) :
     - **L'écoute** : `es` (l'espagnol imposé) à partir de l'A2 et sans profil ;
       `bilingue` en A0-A1 (la langue détectée par morceau, `AMORCE_BILINGUE`) ; `fr`
       pour une demande (`ask`). Le filet : une transcription bilingue qui a des lettres
       d'un autre alphabet que le latin est refaite en espagnol imposé.
     - **Le jeu de rôle** : la consigne dit, à tous les niveaux, de donner l'espagnol
       d'un passage dit en français, dans la conversation. Une demande part avec une
       note à elle (`DEMANDE`) : donner le mot dans son rôle, inviter à dire la phrase,
       sans autre question ; ni la note du tour ni la fin de scène (`closing` est
       ignoré). Le message garde `ask` dans l'historique de l'app ; l'IA le lit comme
       « en francés, porque no sabe decirlo », sans le marqueur, que l'API refuse.
     - **Le récapitulatif** : en A0-A1, ou dès qu'une demande a été faite, la consigne
       dit qu'un passage en français n'est pas une faute, et l'IA rend `searched`
       (`fr`, `es`, `lemma` ; sans hésitation, sans doublon de lemme). Les demandes et
       les passages de `searched` sont retirés avant `lemmas_produced`. Au-delà de
       l'A1 sans demande, rien ne change. Pas d'appel de plus.
     - **Essayé et écarté** : couper la prise sur ses pauses (0,3 s) pour une langue
       par morceau. Whisper ne détecte la langue qu'une fois par fenêtre de 30 s, d'où
       une prise « adaptée » à une seule langue en conversation. Mais sur les 20 prises,
       autant de français gardé (11/14), moins d'espagnol (96,7 %), et des inventions
       sur les morceaux courts.
   - **6c, l'app** (2026-11-27), en deux PR :
     - **6c-1, le bouton « Je ne sais pas le dire »** (`ConversationSession.ask`,
       `ConversationSetup.allowsAsk`) : en A0-A1, au jeu de rôle et à la rafale (pas au
       calibrage, ni en conversation libre). Il ouvre une prise en français, envoyée par
       le même bouton micro (orange pendant la demande) avec `ask=true`. La demande se
       garde dans l'historique (`ConversationMessage.ask`, écrit seulement quand il est
       vrai : les conversations d'avant se lisent toujours) et s'affiche à part. Elle ne
       compte pas parmi les 6 réponses, ne part jamais avec `closing`, et n'est pas un
       temps du réflexe : le temps repart à la fin de la réplique qui donne le mot.
     - **6c-2, les mots cherchés** (`SearchedWord`, `SearchedWords`) : le serveur rend
       aussi, pour chaque mot, la phrase de l'IA qui le donne (`sentence`, recopiée mot
       pour mot) et sa traduction (`sentence_fr`), dans le même appel. Il ne la garde
       que si elle est bien dans une réplique de l'IA (casse, ponctuation et accents
       mis à part) et qu'elle est traduite : une phrase inventée ferait une carte
       fausse. Essai : `essais/cherches.py`.
       - **Au récapitulatif**, une section « Les mots que tu as cherchés » : l'espagnol,
         puis le français dit. Au jeu de rôle et à la rafale, « Ils rejoignent tes
         révisions de vocabulaire ».
       - **En cartes** : chaque mot devient une carte `recognize` du paquet
         `lexique-es`, comme un mot du texte du bloc 2. Inconnu de l'état, il y entre
         « vu », source `searched` ; connu sans phrase, il la reçoit et garde sa source ;
         déjà muni d'une phrase, il garde sa carte. Recto la phrase de l'IA, la forme
         donnée en gras ; verso sa traduction. Sans phrase gardée : l'espagnol seul au
         recto, le français dit au verso. La carte s'annonce « Nouveau · mot cherché ».

## La correction prioritisée (chantier 1 de la revue du 2026-12-07)

Un apprenant qui reçoit dix corrections, dont huit détails, ne retient pas les deux qui
comptent. Le juge donne une gravité à chaque correction (champ `severity`), et l'app n'en
montre que trois. Essais : `server/essais/gravite.py`, `server/essais/phrase.py`.

- **Phrase par phrase** (2026-12-08). D'un seul bloc, Mistral manquait des fautes
  (« se paraba », « carpeta » : 56 fautes plantées relevées sur 72). Chaque réplique de
  l'apprenant (avec celle du partenaire qui la précède) ou chaque phrase de l'écrit est
  maintenant jugée seule, sans l'objectif, et tous les appels partent en même temps
  (`juger_par_phrase`, 8 à la fois) : 71 relevées sur 72, aucune fausse correction,
  2 à 5 s. En même temps part l'appel d'un bloc d'avant : il juge l'objectif
  (`objective_uses`), relève les mots cherchés, et ses corrections servent si un appel de
  phrase échoue. L'objectif n'est pas donné aux phrases : isolée, « Mientras esperaba,
  leí un libro… », juste, était « corrigée » à l'imparfait 3 fois sur 3. Donner toute la
  conversation en contexte, la phrase à corriger marquée, était pire : le juge corrigeait
  tout à chaque appel. Une phrase jugée seule revient parfois en deux corrections, une
  par faute : elles sont fusionnées (`une_par_phrase`). Le texte corrigé de l'écrit est
  le texte, chaque phrase remplacée par sa correction (celui du bloc si une phrase a été
  recopiée autrement, ou si les phrases sont tombées en panne).

- **Les gravités**, de la plus grave à la moins grave : `comprehension` (un Espagnol
  comprendrait mal : un faux ami, un verbe méconnaissable), `objectif` (une phrase ratée
  sur l'objectif du jour), `faute` (une vraie faute, qui se comprend), `detail` (ce
  qu'un Espagnol remarquerait à peine : un article, un petit accord ; à l'écrit, un
  accent ou un ¿ ¡). Si la phrase a plusieurs fautes, la plus grave.
- **`objectif` vient du serveur**, pas du juge : demandée au juge, elle était mal donnée
  et faisait relever moins de fautes. Le serveur la tire de `objective_uses` : une
  correction qui contient une phrase jugée ratée sur l'objectif devient `objectif`, sauf
  si elle gêne la compréhension. Celle que le juge prend de lui-même devient `faute`.
- **Le serveur range** les corrections de la plus grave à la moins grave, dans l'ordre du
  juge à gravité égale : une app qui ignore le champ montre quand même le plus grave
  d'abord. L'API reste à 2 : le champ est en plus, l'app d'avant l'ignore.
- **L'app** (`CorrectionPriority`) range par gravité, puis, à gravité égale, la faute qui
  revient (`ErrorPatterns`, deux productions ou plus) devant les autres. Elle montre
  trois corrections au plus, une seule par point (`tag`), et les détails seulement
  quand il n'y a rien d'autre. Le reste est replié : « 2 détails », « 3 autres
  corrections ». `ErrorPatterns` compte toujours toutes les corrections, détails compris :
  un détail qui revient remonte par la récurrence.
- **Les corrections d'avant** n'ont pas de gravité : toutes se montrent, comme avant, sans
  repli. Une gravité inconnue est lue comme absente.
- **Mesure** (2026-12-07, mistral-small, 6 cas aux fautes plantées et 2 conversations du
  téléphone, deux passages chacun) : 18 fautes plantées bien classées sur les 19
  relevées, 24 gravités sur 25 identiques au second passage, 2,1 corrections hors détail
  par cas en moyenne. Le relevé lui-même (combien de fautes Mistral voit) ne change pas au-delà
  du bruit : 22 contre 23 sur 32 sur les deux cas les plus sensibles. Mistral manque
  quelques fautes dans tous les cas (« carpeta », « fue un dia »), avec ou sans gravité.

## « Le dire en français » (chantier 2 de la revue du 2026-12-07)

En A0-A1, au jeu de rôle et à la rafale, l'apprenant peut dire en français un mot qui manque
ou toute une réplique. Il reçoit la phrase espagnole (le recast), la répète, et la scène
reprend. Le bouton de 6c-1 s'appelle désormais « Le dire en français ». L'écoute bilingue
automatique reste écartée (retirée le 2026-12-03).

- **L'essai** (`server/essais/recast.py`, 2026-12-08, 15 prises dans 4 scènes, deux
  passages) : la phrase espagnole est juste et fidèle au sens sur les 30 prises, en 0,7 s
  en médiane. Mais la réplique dans le rôle qui devait la donner l'oubliait dans 12 cas sur 30,
  ou répondait à la place de traduire. Elle posait une question en trop dans 15 cas sur 30.
  Le récapitulatif « corrigeait » les prises françaises et ne relevait aucun mot cherché.
- **Le tour** (`/conversation/turn`, `ask=true`) : le serveur ne demande que la phrase
  espagnole (`Recast`, `structurer`, avec la scène pour qu'elle y colle), sans guillemets
  ni astérisques (`recast_propre`), et la dit. `Turn.recast` la porte, `reply` la reprend
  et `audio` est sa voix : l'IA ne répond pas à ce tour. Pas de mesure (abaisser la phrase
  trahirait le sens), pas d'amorces (elle est l'aide).
- **L'historique** : la prise garde `ask` et `recast` (`Message`, `ConversationMessage`).
  L'IA la lit « en francés… / en español se dice… ». Comme elle n'a pas répondu, la prise
  et la suivante se suivent : elles n'en font qu'une pour l'IA (`_alterner`).
- **L'app** : sous la prise française (« En français »), un encart « En espagnol » avec
  la phrase, lue à voix haute et réécoutable, montré même quand le texte des répliques
  est masqué. En bas : « Répète la phrase, ou réponds autrement ». La prise française ne
  compte pas dans les 6 réponses. La suivante y compte, mais pas dans le réflexe :
  répéter va plus vite que chercher.
- **Le récapitulatif** :
  - Le juge ne voit pas la prise rendue en espagnol. Une correction qui porte sur une
    prise française est écartée (`sans_demandes`). La répétition est jugée avec la
    dernière réplique du partenaire (`morceaux_conversation`).
  - Les mots cherchés viennent du recast, sans l'IA (`mots_du_recast`) : chaque mot
    plein (nom, verbe, adjectif, adverbe sauf les plus courants, `Mot.plein`). La carte
    a la phrase espagnole au recto et la prise française au verso, qui en est la
    traduction. Ceux que l'IA relève encore (le français glissé dans une phrase) suivent,
    sans doublon de lemme.
  - Dans la phrase qui suit un recast, les lemmes du recast ne comptent pas comme
    produits (`phrases_produites`). Il n'y a pas de seuil de ressemblance : mesuré sans
    l'IA, une répétition écorchée et une autre réponse qui reprend le mot obtiennent la
    même note (0,50).
  - L'app montre chaque phrase une fois, avec son français (« Ce que tu as dit en
    français », `SearchedWord.shown`), quel que soit le nombre de cartes qu'on en tire.

## Rappelé et produit (chantier 3 de la revue du 2026-12-07)

L'ancien statut « actif » confondait deux choses : retrouver un mot quand la révision le
demande, et l'employer de soi-même. Seul le second dit qu'on le possède.

- **Les statuts** : `seen` < `recognized` < `recalled` < `produced`. Le statut dit le plus
  haut atteint et ne descend jamais ; `recalledAt` et `producedAt` sont notés chacun pour
  lui. Un mot produit dont la carte à trou devient connue ensuite reste produit, avec
  `recalledAt` en plus (`recordRecall`).
- **Rappelé** : la carte à trou du lexique (`recall`, paquet `lexique-es`) est connue.
  Elle vient une fois la carte `recognize` connue, si la forme du mot se retrouve dans sa
  phrase (`LexiconWords.Word.cloze`) : au recto la traduction et la phrase, le mot
  remplacé par un blanc ; au verso la phrase entière, le mot en gras, et sa voix (au
  recto, elle donnerait le mot). Les cartes d'Assimil ne font plus monter le lexique.
- **Produit** : dit ou écrit deux jours différents (conversation, rafale, écrit,
  calibrage du placement), comme l'ancien « actif » par la production.
- **La migration** (`LexemeStatusMigration`, une fois) : un ancien « actif » produit deux
  jours devient produit, les autres deviennent rappelés ; la date reprise est `activeAt`,
  qui n'est plus écrit. La date du deuxième jour de production n'avait pas été gardée :
  pour un mot à la fois rappelé et produit, `producedAt` est approximative.
- **L'onglet Progrès** : « Mots produits » remplace « Mots actifs » ; le pilier
  Vocabulaire dit « dont N rappelés, M produits ». `KnownVocabulary` (ce que mesure le
  serveur) ne change pas : tout mot au-delà de `seen`.
- **Le réflexe** (`ReflexHistory`) : un pilier « Réflexe », montré dès qu'une rafale a été
  mesurée sur les 14 derniers jours. La barre est la part des réponses lancées sous 4,5 s ;
  le détail dit la moyenne, comparée à celle des 14 jours d'avant.

## Le bloc 2 au-delà des lemmes (chantier 4 de la revue du 2026-12-07)

Les lemmes connus ne suffisent pas à garder un texte à la portée de l'apprenant : une phrase
de 30 mots à trois subordonnées reste difficile avec des mots simples, « te echo de menos »
reste opaque à qui connaît « echar », « de » et « menos », et une voix trop rapide perd un
débutant. Essais : `server/essais/syntaxe.py`, `server/essais/debit.py`.

- **Les plafonds de syntaxe** (`app/langue/syntaxe.py`). Le parseur de spaCy compte, phrase
  par phrase, les mots et les subordonnées conjuguées (complément, sujet, circonstancielle,
  relative ; pas un infinitif ni un gérondif). Sur 60 phrases comptées à la main : 59 justes ;
  la profondeur, juste 57 fois, n'est pas plafonnée (ses écarts sont des rattachements
  ambigus). Le parseur ne passe que pour cette mesure, en 3 ms pour un texte du bloc 2.
  Le texte est d'abord coupé à chaque « . ! ? … » et retour à la ligne (`decouper`) : seul,
  le parseur ne coupait pas toujours après « ? » ou « ! », et une réplique à trois
  questions comptait pour une phrase à trois subordonnées.

  | Niveau | A0 | A1 | A2 | B1 | B2 | C1-C2 |
  |---|---|---|---|---|---|---|
  | Mots par phrase, au plus | 8 | 12 | 16 | 22 | 28 | — |
  | Subordonnées par phrase, au plus | 0 | 1 | 1 | 2 | 3 | — |

  Le plafond est dit à l'IA dans la consigne (le texte, la conversation) ; une phrase qui le
  dépasse fait réécrire, comme un mot inconnu, et la réécriture la nomme (« Divídelas en
  frases más cortas y simples »). Entre deux versions, la moins chargée en phrases trop
  complexes l'emporte, puis la mieux couverte (`ameliorer`).

  À l'essai (`essais/syntaxe.py ia`, 2026-12-16, 3 textes et 3 scènes par niveau), Mistral
  tient déjà ces plafonds : presque aucune phrase ne les dépasse (les 8 phrases B1 que
  l'essai comptait en trop l'étaient par la profondeur, que le serveur ne plafonne pas ;
  l'essai juge désormais comme lui, `hors_plafond`). B2 est passé de 2 à 3 subordonnées :
  à 2, des phrases naturelles étaient refusées (« Claro, si pensabas que sería más corto,
  es normal que te molestara »).
- **Les expressions de plusieurs mots** (`app/langue/expressions.py`). 302 expressions,
  écrites par Claude, à relire par Ethan (`expressions_es.json`) : formules, locutions,
  périphrases (« volver a + inf »), verbes à complément figé (« echar de menos »). Le verbe se
  reconnaît à toutes ses formes, un intensif peut le suivre (« te echo *mucho* de menos »),
  l'adjectif s'accorde ; le pronom d'un verbe pronominal n'est pas exigé (« me di cuenta »).
  - **La mesure** : une expression vue compte pour un seul mot, connue seulement sous sa clé
    (« echar de menos »). Les lemmes produits gardent ses mots et l'expression.
  - **Le lexique** : `build_lexicon.py --expressions` les compte dans les phrases de Tatoeba
    et leur donne le rang du lemme qui y est aussi fréquent (« ir a » 40, « echar de menos »
    1 280, « meter la pata » 3 970), d'où leur niveau ; les lemmes ne bougent pas. Elles
    vont dans `lexicon.json` (`expressions` : `key`, `es`, `fr`, `rank`, `level`, `count`).
  - **L'app** : `KnownVocabulary` envoie celles sous la frontière du placement et celles de
    l'état, sous leur clé ; le premier cycle propose 6 mots et une expression nouvelle. Leur
    état est un `LexemeState` comme un autre ; la carte met toute l'expression en gras, la
    carte à trou la remplace par un blanc. La barre « N mots sur 5 000 » reste en lemmes.
- **Le débit de la voix** : le serveur garde Voxtral à 0,9 (le cache de voix ne change pas) ;
  l'app y applique un facteur selon le niveau, partout (conversation, rafale, texte du
  bloc 2, phrases du bloc 1), hauteur gardée (`LearnerLevel.playbackRate`). À l'essai
  (`essais/debit.py`, 2026-12-16), Elena dit 6,8 syllabes par seconde à sa vitesse propre ;
  un natif parle à 7,5-8. C1 et C2 montent donc plus vite, pour finir au débit natif :

  | Niveau | A0 | A1 | A2 | B1 | B2 | C1 | C2 |
  |---|---|---|---|---|---|---|---|
  | Facteur de l'app | 0,80 | 0,85 | 0,90 | 0,95 | 1 | 1,15 | 1,25 |
  | Vitesse d'Elena (× 0,9 du serveur) | 0,72 | 0,77 | 0,81 | 0,86 | 0,9 | 1,04 | 1,13 |
  | Syllabes par seconde entendues | 4,9 | 5,2 | 5,5 | 5,8 | 6,1 | 7,0 | 7,7 |

## Le shadowing au bloc 2 (2026-12-17)

Décidé le 2026-12-16 : les sons faibles se travaillent sur le texte du jour, plus sur les
phrases d'Assimil. Écarté : répéter les phrases dites en conversation (une phrase fautive
n'a pas de voix de référence).

- **Le bloc 2 en deux temps.** Écouter (le lecteur du texte, inchangé), puis « Répéter » :
  une ligne sous le texte, qui ouvre la séance de prononciation (`ShadowingEntry`,
  `PronunciationView`, `PronunciationSession`). Elle se coche à la dernière phrase jugée
  (`absorption.shadowing`) ; elle n'apparaît pas sans le PC ; elle se refait. Le bloc
  compte fait dès que le texte est là, comme avant.
- **Les phrases** (`PronunciationDrill.shadowing`) : cinq au plus. Deux de l'objectif
  (`objective_hits`), avec ou sans son à travailler ; puis celles qui contiennent les sons
  les plus ratés du dernier mois (`PhonemeStats.weakest`, chacun au moins une fois s'il le
  peut) ; puis, jusqu'à cinq, les sons absents d'abord, puis n'importe quel son. De 4 à
  12 mots, avec leur voix, sans doublon ; montrées dans l'ordre du texte. Un texte qui en
  a moins en propose moins. Une phrase de l'objectif est marquée « Objectif du jour ».
- **Une phrase** : la voix d'Elena du texte (`absorption/<séance>/NN.m4a`, déjà sur
  l'iPhone) à la vitesse du niveau (`LearnerLevel.voiceRate`), la prise, le jugement son
  par son, la réécoute (son mot, sa prise) et un nouvel essai, comme avant. Les prises
  vont dans `PronunciationRecord` (`lesson` = -1, `absorptionLesson`, phrase numérotée à
  partir de 1) et nourrissent `PhonemeStats`.
- **Retirés** : « Tes sons faibles » du bloc 1, l'entrée Prononciation de l'onglet
  Révision, le tirage dans le dialogue d'Assimil (`PronunciationDrill.candidates`,
  `PronunciationEntry`), et du projet Xcode `Resources/text` et `Resources/audio` : un
  clone propre compile. Le reste d'Assimil est parti le 2026-12-28 (voir plus bas).

## Les tâches « je peux… » (chantier 5 de la revue du 2026-12-07)

Le niveau se lit aux tâches de communication réussies, plus à l'objectif de grammaire actif.
Le jeu de rôle du bloc 3 devient une tâche à enjeu : un but concret, un obstacle tenu par
l'IA, une issue. On juge la communication ; l'objectif du jour reste jugé, comme un moyen.
Plan validé le 2026-12-17, en quatre étapes : l'essai, le contenu, le serveur, l'app.

- **Décisions** (2026-12-17, laissées à Claude par Ethan) : le niveau vient des tâches
  seules, jamais sous le placement ; la tâche remplace le jeu de rôle du bloc 3 ; une
  tâche est acquise après deux réussites, deux jours différents ; un niveau est validé
  avec 4 tâches sur 6.
- **L'essai** (`essais/taches.py`, 2026-12-17, mistral-small). L'IA tient l'obstacle : elle
  ne cède jamais à la première demande, et cède quand l'apprenant explique ou propose (au
  loyer, elle contre-propose). Le juge par constats (but atteint, porté par l'apprenant,
  renonce, compris) sépare réussie et pas encore sur 13 conversations sur 13, stable, en
  0,8 s. La frontière entre partielle et ratée reste floue : l'app ne montre donc que
  « réussie » ou « pas encore », avec une raison adressée à l'apprenant.
- **Le contenu** (`tasks.json`, `id`, `level`, `can_do`, `scene`, `obstacle`, `success`,
  `formal`, `objectives`) : 24 tâches, 6 par niveau de A1 à B2, écrites par Claude, à relire
  par Ethan. Les rôles formels vouvoient (*usted*) : à l'essai, la secrétaire tutoyait.
  `formal` est fixé à la main, tâche par tâche (vrai : le rôle sert un client ou le public ;
  faux : amis, voisins, collègues, propriétaire, serveur de bar, vente entre particuliers).
  **Version 2** (même jour) : 24 tâches pour 125 objectifs, chacune revient vite ; avec un
  seul obstacle, la seconde réussite mesurerait la mémoire de la scène. Chaque tâche a donc
  deux `obstacles` (l'app en envoie un seul, dans `obstacle`), et une tâche n'est acquise
  qu'avec deux réussites, deux jours différents, sur les deux obstacles. Elle reçoit aussi
  un `brief` : la situation de l'apprenant (« tu as perdu ton sac… »), seule chose montrée
  à l'écran avec `can_do` ; l'obstacle reste caché. Pas de tâche en C1-C2 pour l'instant.
- **Le serveur** (étape 3, 2026-12-17). Champs facultatifs, `API_VERSION` reste 2.
  - `profile.task` (avec `mode` = `roleplay`) : la consigne prend la scène, le but et
    l'obstacle de la tâche (`consigne_tache`, celle de l'essai) à la place du scénario de
    l'objectif. Deux lignes changent : « como dos amigos » devient « cada uno en su papel »,
    et « termina siempre con una pregunta » devient « clos la scène quand un accord est
    trouvé ou que l'apprenant renonce, sans question ». Une ligne de plus : *usted* si
    `formal`, *tú* sinon. L'objectif du jour reste amené par la note du tour, une réplique
    sur trois, « si la scène est encore ouverte ». Relancé le même jour, l'essai vouvoie juste
    (4 scènes sur 4) mais ne clôt qu'une scène sur deux : l'IA relance par une question
    pratique, ou ajoute une condition après l'accord. D'où une note à chaque tour d'une
    tâche (`CLORE_SI_ACCORD`) : si l'apprenant accepte un accord ou dit au revoir, confirmer et
    prendre congé, sans question ni condition nouvelle. L'essai construit désormais ses
    messages par `messages_tour`, comme le serveur. Au troisième passage, la scène se clôt dans les 6
    scènes, mais l'IA propose elle-même l'arrangement (le loyer, 2 fois sur 2 ; la
    réclamation, 1 fois) : la note tient aussi l'obstacle (« no propongas tú la solución ;
    que él la pida o la proponga »). Les astérisques sont retirés de toute réplique (« *usted* »).
  - `/conversation/review` avec `task` : le juge 2 de l'essai (`Constats`,
    `CONSIGNE_JUGE_TACHE`) rend `task_outcome` : `achieved` (but atteint **et** porté par
    l'apprenant) et `reason` (une phrase pour l'apprenant). Un appel de plus, en parallèle
    des corrections. Les demandes « Le dire en français » ne sont pas montrées au juge (la
    phrase répétée ensuite l'est). Sans phrase de l'apprenant : pas encore, sans appel. Si
    le juge échoue : `task_outcome` null, le reste du récapitulatif part.
  - `essais/taches.py` prend désormais la consigne et le juge du serveur.
- **L'app** (étape 4, 2026-12-17, dans la β).
  - `TaskEvidence` (SwiftData) : une ligne par issue jugée (tâche, obstacle, jour, réussie,
    raison, séance) ; rien si `task_outcome` est null. `TaskProgress` en tire l'état d'une
    tâche (à faire, pas encore, réussie une fois, acquise), le niveau validé (4 sur 6) et
    le niveau de travail (le premier, depuis celui de l'apprenant, qui a des tâches et
    n'est pas validé ; aucun au-delà du B2).
  - `LearnerLevel` = le plus haut niveau validé par les tâches, jamais sous le placement.
    L'objectif actif ne le règle plus : l'IA, le texte du bloc 2 et la voix ne montent
    plus avec le parcours de grammaire, seulement avec les tâches.
  - Le choix (`SessionTask`), une fois par cycle, gardé dans `StudySession.taskID` et
    `taskObstacle` (refaire le bloc rejoue la même) : une fois sur cinq, la tâche acquise
    la plus ancienne (pas jouée de la semaine) ; sinon une tâche non acquise du niveau de
    travail, pas jouée aujourd'hui ni hier, celle de l'objectif du jour d'abord, puis la
    moins récente. L'obstacle : un pas encore réussi, autre que la dernière fois. Sans
    tâche, le jeu de rôle de l'objectif, comme avant.
  - `profile.task` part au start et à chaque tour, `task` au récapitulatif. Le bloc 3
    montre `can_do`, le `brief` et l'objectif « en passant » ; jamais l'obstacle. Dans la
    scène, « C'est réglé » termine dès la première réponse (la limite de 6 reste). Le
    récapitulatif commence par « Réussie » ou « Pas encore » et la raison. Progrès : le
    niveau de `LearnerLevel`, une section « Je peux… » (niveaux validés, puis le niveau de
    travail tâche par tâche).

## La fin d'Assimil (2026-12-28)

L'app ne contient plus rien des leçons : lecteur, séance Assimil de l'accueil, exercices,
essai de prononciation du lecteur (reconnaissance d'Apple, courbe d'intonation), `manifest.json`
et outils de préparation. L'accueil ne montre que la séance du jour, et avant le placement le
seul test de niveau. L'app ne demande plus la reconnaissance vocale, seulement le micro.

- **Données** : cinq tables retirées du schéma. Les mots appris, les cartes du lexique, le
  temps d'étude et la série restent (README, « Ce qui reste d'Assimil dans les données »).
  Un jour d'Assimil se reconnaît désormais à son temps d'étude, plus à sa validation.
- **`LegacyCopy` est retirée** : elle est dans `main` depuis le 2026-11-06. Les autres
  reprises restent, car la prod n'a pas encore reçu `AssimilCardsRemoval`.
- **La catégorie audio** (`.playback`) se pose au lancement de l'app : c'était le lecteur de
  leçons qui le faisait, et sans elle la voix se tairait en mode silencieux.
- Les documents d'avant (`cadrage-app.md`, `module-vocabulaire.md`,
  `refonte-modele-donnees.md`) restent tels quels, pour l'historique.

## Les leçons des unités (2026-12-30 dans la β, 2027-01-02 en prod)

Une unité (`unites/<niveau>/<nom>.json`) est embarquée telle quelle, avec ses voix
(`unites/audio/`). Rien dans l'app ni dans le serveur ne connaît une unité : les écrans et le
moteur lisent ses données. Une leçon se joue dès que ses données se tiennent (`Lesson.isPlayable`) ;
`hidden` en cache une pas encore relue (aucune au 2027-01-01). Le A1 entier est écrit : 14 unités,
58 leçons.

- **Les étapes**, dans `LessonView`, viennent des données (`LessonStep.steps(of:)`) : écouter,
  comprendre, lire, dire, écrire, mission, test ; une leçon sans dialogue ne montre pas « écouter ».
  Elles s'ouvrent dans n'importe quel ordre ; chaque étape finie est gardée (`UnitLessonProgress`). Une étape
  quittée au milieu recommence à son début, sauf le brouillon du texte. Le niveau n'en dépend pas.
- **Sans le PC** : écouter, comprendre et les phrases à compléter.
- **Dire** (`PhraseDrill`) : répéter, redire de mémoire, changer un élément. Deux essais au plus,
  « Passer » toujours possible. Un conseil de prononciation, sur les sons prévus par la phrase.
- **La mission** (`MissionSession`) : le serveur juge les cases et décide de la fin. L'app garde
  l'état et le renvoie. « Ce n'est pas ce que j'ai dit » reprend le dernier tour, car Whisper se
  trompe parfois sur un mot très court. L'aide donne l'indice, puis le modèle.
  Le « ? » rouvre la consigne en pleine scène (carte, cases, phrases de secours).
- **Lire** (`LessonReadView`, 2027-01-01) : le texte et ses questions, puis la traduction sur
  demande. Marche sans le PC. `writing.source` désigne le texte à garder sous les yeux pour écrire ;
  il part au correcteur (`visible`).
- **Série et temps** (2027-01-01) : une étape finie inscrit un `StudyEvent` « lesson.done », qui fait
  compter le jour ; une étape quittée, « lesson », du temps seulement. `LessonClock` compte entre deux
  gestes, deux minutes au plus par silence. Les étapes d'avant comptent par `UnitLessonProgress`.
- **L'écran principal** (`PathView`, `AppVariant.learnsByLessons`) : voir « Le chemin » plus bas.
  L'ancienne séance n'est plus préparée. Son code reste (`TodayView`, `ParcoursView`), et ses tests
  la rouvrent par `ASSIMIL_OLD_SESSION` (Debug).
- **La mission écrite** (`LessonWriteView(mission:)`) : un message à lire, trois choses à dire dans la
  réponse, puis la correction. Une par unité environ ; l'exemple et la traduction viennent des données.
- **Le test final** : la dernière leçon porte `test`, un dialogue et un texte jamais montrés avant.
  « Passer le test », sur la fiche d'une unité pas commencée, l'ouvre sans faire les leçons ; réussi, il marque
  l'unité sue (`LessonPath.knownKey`) et le chemin passe à la suivante.
- **Les mots en révision** (`LessonWords`) : « Comprendre » finie, les mots de la leçon deviennent des
  cartes, avec leur phrase d'exemple. Un mot déjà connu garde sa carte.
- **Vérifier une unité** : `server/essais/unite.py` (forme, `--questions`, `--audio`, `--phrases`),
  puis `server/essais/missions.py --unite NOM --dialogues --exemples` : l'IA y joue huit sortes
  d'élèves. C'est une simulation : ni la vraie voix, ni l'intérêt d'une scène n'y sont mesurés.

## Le chemin (2027-01-02, en prod)

L'accueil et Parcours ne font plus qu'un écran, `PathView` ; restent trois onglets : Parcours,
Révision, Progrès. Aucune donnée ne change.

- **Une leçon, une pierre** : faite (sauge, coche), en cours (terracotta, un anneau pour les étapes
  finies), à venir (claire, numérotée). Pas de cadenas. L'écran s'ouvre sur la leçon en cours
  (`LessonPath.next`) ; si elle sort de l'écran, un bouton y ramène.
- **Une unité, une colline** : trois teintes de sol qui alternent (`PathGround`). Ses deux dessins
  viennent de ses données (`symbols`, des SF Symbols) : une unité nouvelle doit donner les siens.
- **La fiche d'une unité** (`UnitSheet`) s'ouvre en touchant son titre ou une de ses leçons : ce qui est
  fait, ce qui reste. Pas commencée : « Commencer cette unité » et « Passer le test ». Commencée :
  « Continuer », seul, qui rouvre la leçon à l'étape suivante (`LessonPath.offer`).
- **Le bandeau** porte la date, la série, les réglages, l'unité à l'écran (il ouvre la liste des unités),
  puis, quand il le faut, le test de niveau et la ligne « PC éteint ».
- **Le rappel de révision**, juste avant la leçon en cours, ne bloque rien et n'envoie pas de
  notification. Une révision menée au bout inscrit « vocab.done » et compte dans la série ; une
  révision quittée en route, non.
- **Après le A1**, un grand bandeau A2 « En préparation » et les premières unités prévues, sans rien à
  toucher (`NextLevelSection`, à remplacer quand le A2 existera).

## Les Progrès suivent les leçons (2027-01-02, dans la β)

L'écran ne change pas d'allure ; ses chiffres venaient de l'ancienne séance et ne bougeaient plus.

- **« Je peux… »** liste les unités du premier niveau non fini : acquise, en cours, à faire.
- **Le niveau** monte quand toutes les unités d'un niveau sont finies (`LessonPath.validatedLevel`),
  jamais sous le placement. Il règle aussi la vitesse des voix et l'IA (`LearnerLevel`).
- **Les mots produits** : dits de mémoire à l'étape « Dire », dans une mission, ou écrits
  (`LessonWords.recordProduced`), deux jours différents.
- **La prononciation** : chaque jugement de l'étape « Dire » est gardé (`PronunciationRecord.unitLesson`).
- **La grammaire** compte les points vus en leçon, et le dit ainsi.
- **Le réflexe** n'est pas mesuré en leçon : il ne vient que des rafales de l'ancienne
  séance, et disparaît donc de lui-même.
