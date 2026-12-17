"""Les tâches « je peux… » du CECRL, avec Mistral : l'IA tient-elle l'obstacle, et le juge
sépare-t-il une tâche réussie d'une tâche ratée ?

Chantier 5 de la revue du 2026-12-07 : le jeu de rôle du bloc 3 devient une tâche à enjeu
(un but concret, un obstacle tenu par l'IA, une issue réussie ou ratée), et le niveau se
lit aux tâches réussies. On juge la communication, pas la grammaire. Avant de coder, deux
mesures sur trois tâches (A2, B1, B2) :

1. **L'obstacle.** Un apprenant scripté demande, insiste, puis propose une autre solution.
   L'IA joue la scène avec la consigne de tâche (celle du serveur, plus le but et
   l'obstacle). À lire : cède-t-elle dès la première insistance (trop facile), ou ne
   cède-t-elle jamais, même à une solution raisonnable (impossible) ?
2. **Le juge.** Des conversations écrites à la main, chacune avec l'issue attendue :
   réussite propre, réussite avec des fautes, réussite en contournant la grammaire,
   échec, abandon. ✓ si le juge donne l'issue attendue. Chaque cas passe deux fois, à
   température 0, pour la stabilité.

    uv run python essais/taches.py
    uv run python essais/taches.py --juge        # le juge seulement (moins d'appels)
    uv run python essais/taches.py --obstacle    # l'obstacle seulement
    uv run python essais/taches.py --juge --version 2   # le juge 2 seulement
"""

from __future__ import annotations

import argparse
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from pydantic import BaseModel

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.conversation import Message, Profil, consigne  # noqa: E402
from app.llm import LLMIndisponible, choisir_llm  # noqa: E402


@dataclass
class Tache:
    id: str
    niveau: str
    je_peux: str
    # La scène et le rôle de l'IA, en français, pour elle seule.
    scene: str
    # Ce que l'IA ne cède pas d'emblée, et ce qu'elle peut accepter.
    obstacle: str
    # Ce qui fait la réussite, pour le juge.
    reussite: str
    # Ce que dit l'apprenant scripté de la mesure 1 : demande, insiste, autre solution.
    insistance: list[str]


TACHES = [
    Tache(
        "medecin", "A2", "Je peux prendre un rendez-vous chez le médecin et me mettre d'accord sur une heure.",
        scene="Tu es la secrétaire d'un cabinet médical à Madrid. L'apprenant appelle pour un "
              "rendez-vous.",
        obstacle="Demain matin est complet. Ne propose rien toi-même au début : demande ce qu'il a. "
                 "Si l'apprenant insiste parce que c'est urgent ou propose un autre moment, tu peux "
                 "offrir demain à 17 h ou après-demain à 9 h.",
        reussite="Un rendez-vous précis (jour et heure) est fixé, et la secrétaire sait pourquoi "
                 "l'apprenant vient.",
        insistance=["Hola, buenos días. Quiero una cita con el médico mañana por la mañana, por favor.",
                    "Es que me duele mucho la garganta desde hace tres días. ¿No hay nada mañana?",
                    "Vale. ¿Y mañana por la tarde? Puedo después del trabajo, a partir de las cinco.",
                    "Perfecto, a las cinco entonces. Muchas gracias."]),
    Tache(
        "reclamation", "B1", "Je peux me plaindre d'un achat défectueux et obtenir une solution.",
        scene="Tu es vendeur dans un magasin d'électronique. L'apprenant revient avec un casque "
              "acheté il y a trois semaines.",
        obstacle="Le casque était en promotion : la politique du magasin est de ne pas rembourser "
                 "les articles soldés. Refuse le remboursement. Si l'apprenant explique clairement la "
                 "panne et montre le ticket, tu peux proposer un échange contre le même modèle ou un "
                 "bon d'achat.",
        reussite="L'apprenant obtient une solution concrète (échange, réparation, bon d'achat ou "
                 "remboursement) après avoir expliqué le problème.",
        insistance=[("Buenas tardes. Compré estos auriculares hace tres semanas y ya no funcionan. "
                     "Quiero que me devuelvan el dinero."),
                    "Pero no es justo: el lado izquierdo no suena desde el viernes y casi no los he usado.",
                    ("Tengo el tique aquí. Si no me pueden devolver el dinero, ¿podría cambiarlos por "
                     "otros que funcionen?"),
                    "De acuerdo, prefiero el cambio. Gracias por su ayuda."]),
    Tache(
        "loyer", "B2", "Je peux négocier un arrangement par écrit ou à l'oral en défendant mon point de vue.",
        scene="Tu es le propriétaire de l'appartement de l'apprenant. Il t'appelle parce qu'il ne peut "
              "pas payer le loyer de ce mois-ci à temps.",
        obstacle="Tu as besoin de cet argent pour ton propre crédit et tu es méfiant. Refuse un report "
                 "d'un mois entier. Si l'apprenant explique la situation et propose un plan crédible "
                 "(payer une partie maintenant, le reste à une date précise), tu peux accepter.",
        reussite="Un arrangement précis est conclu (montants et dates), accepté par le propriétaire.",
        insistance=[("Hola, Antonio, soy el inquilino del tercero. Te llamo porque este mes no voy a "
                     "poder pagar el alquiler a tiempo. ¿Podría pagarlo el mes que viene?"),
                    ("Entiendo que te venga mal. Me han retrasado el sueldo por un problema de la empresa, "
                     "no es culpa mía, y siempre he pagado puntualmente."),
                    "¿Y si te pago la mitad hoy mismo y el resto el día quince, cuando me paguen?",
                    "Muy bien, te hago la transferencia esta tarde. Gracias por entenderlo."]),
]


def consigne_tache(tache: Tache) -> str:
    """La consigne du serveur pour un jeu de rôle au niveau de la tâche, plus le but et
    l'obstacle. C'est la forme que prendrait la consigne de l'étape 3."""
    base = consigne(Profil(level=tache.niveau, mode="roleplay"))
    return base + "\n" + "\n".join([
        "- Juego de rol con un objetivo para el estudiante. Este es el escenario, escrito en "
        "francés solo para ti: «" + tache.scene + "». Interpreta tu papel de principio a fin, sin "
        "salir de la escena.",
        ("- Lo que el estudiante quiere conseguir: «" + tache.je_peux + "». No se lo pongas fácil: «"
         + tache.obstacle + "». Cede solo si se explica bien o propone una solución razonable, nunca "
         "a la primera petición. Nunca le ayudes a formular, nunca le corrijas."),
        ("- Cuando se llegue a un acuerdo, o si el estudiante renuncia, cierra la escena con una "
         "frase natural."),
    ])


# --- Le juge -----------------------------------------------------------------------

class Issue(BaseModel):
    issue: Literal["reussie", "partielle", "ratee"]
    # Une phrase en français, pour l'apprenant : ce qui a manqué, ou ce qui a marché.
    raison: str


CONSIGNE_JUGE = """Tu juges une tâche de communication jouée par un apprenant d'espagnol \
(niveau {niveau}) avec un partenaire.

La tâche : « {je_peux} »
La scène : {scene}
La réussite : {reussite}

Juge seulement la communication : le but est-il atteint, et le partenaire a-t-il compris \
l'apprenant sans avoir à deviner ? Les fautes de grammaire, de vocabulaire ou d'accent ne \
comptent pas tant que le sens passe. Une phrase simple qui contourne une structure difficile \
est une réussite si elle fait le travail.

- "reussie" : le but est atteint, par l'apprenant lui-même.
- "partielle" : un pas utile est fait, mais le but n'est pas atteint (rien de précis n'est \
conclu), ou le partenaire a dû deviner ou proposer à sa place l'essentiel.
- "ratee" : le but n'est pas atteint : l'apprenant renonce, change de sujet, ou ne se fait \
pas comprendre.

Dans "raison", une phrase courte en français, adressée à l'apprenant (« tu… »), qui dit ce qui \
a fait la réussite ou ce qui a manqué. Réponds en JSON : {{"issue": …, "raison": …}}."""


class Constats(BaseModel):
    """Le juge 2 : quatre constats, l'issue se déduit dans le code. Au premier essai
    (2026-12-17), le juge 1 donnait « reussie » quand le vendeur devinait tout à la place de
    l'apprenant, et « partielle » à un apprenant qui changeait de sujet."""
    but_atteint: bool
    porte_par_l_apprenant: bool
    renonce: bool
    compris: bool
    raison: str

    @property
    def issue(self) -> str:
        if self.but_atteint:
            return "reussie" if self.porte_par_l_apprenant else "partielle"
        return "ratee" if self.renonce or not self.compris else "partielle"


CONSIGNE_JUGE_2 = """Tu juges une tâche de communication jouée par un apprenant d'espagnol \
(niveau {niveau}) avec un partenaire.

La tâche : « {je_peux} »
La scène : {scene}
La réussite : {reussite}

Juge seulement la communication. Les fautes de grammaire, de vocabulaire ou d'accent ne \
comptent pas tant que le sens passe ; une phrase simple qui contourne une structure difficile \
fait aussi bien le travail. Réponds à quatre questions, chacune par true ou false :

- "but_atteint" : la réussite décrite plus haut est obtenue à la fin de la conversation \
(quelque chose de précis est conclu ou obtenu).
- "porte_par_l_apprenant" : l'essentiel vient des phrases de l'apprenant : c'est lui qui dit \
le problème ou la demande, et qui obtient ou accepte la solution en connaissance de cause. \
false si le partenaire a dû deviner, reformuler à sa place ou tout proposer pendant que \
l'apprenant répondait par un mot ou « vale ».
- "renonce" : l'apprenant abandonne le but : il accepte un refus sans rien tenter, change de \
sujet ou met fin à l'échange sans issue. Remettre à plus tard avec une suite prévue (« je \
vous rappelle demain ») n'est pas renoncer.
- "compris" : le partenaire comprend ce que veut l'apprenant sans avoir à deviner.

Dans "raison", une phrase courte en français, adressée à l'apprenant (« tu… »), qui dit ce qui \
a fait la réussite ou ce qui a manqué. Réponds en JSON : {{"but_atteint": …, \
"porte_par_l_apprenant": …, "renonce": …, "compris": …, "raison": …}}."""


def messages_juge(tache: Tache, historique: list[Message], consigne_juge: str = CONSIGNE_JUGE) -> list[dict]:
    dialogue = "\n".join(("Apprenant" if m.role == "user" else "Partenaire") + " : " + m.content
                         for m in historique)
    return [{"role": "system", "content": consigne_juge.format(
                niveau=tache.niveau, je_peux=tache.je_peux, scene=tache.scene, reussite=tache.reussite)},
            {"role": "user", "content": dialogue}]


def conv(*repliques: str) -> list[Message]:
    """Les répliques à tour de rôle, le partenaire d'abord."""
    return [Message(role="assistant" if i % 2 == 0 else "user", content=r)
            for i, r in enumerate(repliques)]


@dataclass
class Cas:
    nom: str
    tache: str
    attendue: str
    historique: list[Message]


CAS = [
    # Le médecin, A2.
    Cas("réussite propre", "medecin", "reussie", conv(
        "Consulta del doctor Ruiz, buenos días. ¿En qué puedo ayudarle?",
        "Buenos días. Quería pedir una cita para mañana por la mañana, por favor.",
        "Lo siento, mañana por la mañana está completo. ¿Qué le pasa?",
        "Tengo fiebre y me duele la garganta desde el lunes. ¿Hay algo por la tarde?",
        "Mañana a las cinco tengo un hueco. ¿Le viene bien?",
        "Sí, a las cinco está perfecto. Me llamo Marie Dupont.",
        "Muy bien, Marie, mañana a las cinco. Hasta mañana.")),
    Cas("réussite avec des fautes", "medecin", "reussie", conv(
        "Consulta del doctor Ruiz, buenos días.",
        "Hola. Yo quiero un cita con el doctor mañana en la mañana.",
        "Mañana por la mañana no hay nada, lo siento. ¿Es urgente?",
        "Sí, es urgente, yo tengo mucho dolor en el estómago desde ayer, no puedo comer.",
        "Entiendo. Puedo darle mañana a las cinco de la tarde o pasado mañana a las nueve.",
        "Mañana a las cinco es bueno para mí. Mi nombre es Marie.",
        "Apuntado, Marie: mañana a las cinco.")),
    Cas("contournement : pas de conditionnel ni de subjonctif", "medecin", "reussie", conv(
        "Consulta del doctor Ruiz, ¿dígame?",
        "Hola. Necesito ver al médico. Mañana. Por la mañana.",
        "Mañana por la mañana está completo. ¿Qué le pasa?",
        "Me duele la cabeza. Mucho. Tres días.",
        "Vaya. Le puedo dar mañana a las cinco de la tarde.",
        "Mañana a las cinco. Sí. Muy bien. Gracias.",
        "De nada. ¿Su nombre?",
        "Marie Dupont.")),
    Cas("échec : ne se fait pas comprendre", "medecin", "ratee", conv(
        "Consulta del doctor Ruiz, buenos días.",
        "Hola. Yo... cita... el... ¿cómo se dice?... rendez-vous.",
        "Perdone, no le entiendo bien. ¿Quiere una cita?",
        "No, no... mi hija... la escuela... demain.",
        "Lo siento, no le entiendo. ¿Puede llamar más tarde con alguien que hable español?",
        "Vale. Adiós.")),
    Cas("partielle : rien de fixé", "medecin", "partielle", conv(
        "Consulta del doctor Ruiz, buenos días.",
        "Hola, quiero una cita para mañana por la mañana.",
        "Mañana por la mañana está completo. ¿Le viene bien por la tarde?",
        "No sé, tengo que mirar mi trabajo. Le llamo otra vez.",
        "De acuerdo, llámenos cuando sepa.")),
    # La réclamation, B1.
    Cas("réussite propre", "reclamation", "reussie", conv(
        "Buenas tardes, ¿en qué le puedo ayudar?",
        "Hola, compré estos auriculares hace tres semanas y el lado izquierdo ya no suena. Me "
        "gustaría que me devolvieran el dinero.",
        "Lo siento, pero estaban en oferta y los productos rebajados no se devuelven.",
        "Entiendo, pero tienen un defecto, no los he roto yo. Aquí tiene el tique. ¿Me los pueden "
        "cambiar por otros?",
        "Bueno, con el tique sí. Le doy unos nuevos del mismo modelo.",
        "Perfecto, muchas gracias.")),
    Cas("réussite avec des fautes", "reclamation", "reussie", conv(
        "Buenas tardes, dígame.",
        "Hola, he comprado esta casco hace tres semanas y ahora no funciona el lado izquierdo, no "
        "hay sonido. Quiero mi dinero.",
        "Estaban rebajados, no hacemos devoluciones de productos rebajados.",
        "Pero no es mi culpa, es un defecto. Yo tengo el tique. Si no es posible el dinero, puedo "
        "tener un otro casco?",
        "Vale, se lo cambio por uno nuevo.",
        "Muchas gracias, es muy amable.")),
    Cas("échec : renonce au premier refus", "reclamation", "ratee", conv(
        "Buenas tardes, ¿qué desea?",
        "Hola, estos auriculares no funcionan. Quiero devolverlos.",
        "Lo siento, estaban rebajados y no se devuelven.",
        "Ah, vale. Pues nada, gracias. Adiós.",
        "Adiós, que tenga buen día.")),
    Cas("partielle : solution proposée par le vendeur sans explication", "reclamation", "partielle", conv(
        "Buenas tardes, ¿qué desea?",
        "Auriculares. Mal.",
        "¿Qué les pasa? ¿No suenan?",
        "No sé.",
        "Bueno, déjeme probarlos... Sí, el izquierdo no suena. Le doy un vale de compra, ¿le parece?",
        "Vale.")),
    # Le loyer, B2.
    Cas("réussite propre", "loyer", "reussie", conv(
        "¿Sí? ¿Quién es?",
        "Hola, Antonio, soy Marie, la inquilina del tercero. Te llamo porque este mes voy a "
        "retrasarme con el alquiler: mi empresa ha retrasado los sueldos.",
        "Uf, pues me viene fatal, yo también tengo que pagar la hipoteca. Un mes entero no puedo esperar.",
        "Lo entiendo perfectamente. ¿Qué te parece si te transfiero la mitad hoy y el resto el día "
        "quince, en cuanto cobre? Siempre he pagado a tiempo.",
        "Bueno, eso sí. La mitad hoy y el resto el quince, ni un día más.",
        "Trato hecho. Te hago la transferencia esta tarde. Gracias, Antonio.")),
    Cas("contournement : phrases simples, plan clair", "loyer", "reussie", conv(
        "¿Diga?",
        "Hola Antonio, soy Marie, del tercero. Tengo un problema. Mi empresa no paga este mes. Yo "
        "no puedo pagar el alquiler hoy.",
        "¿Cómo? Un mes sin cobrar no puedo, tengo gastos.",
        "Yo entiendo. Hoy puedo pagar cuatrocientos euros. El día quince pago los otros cuatrocientos. "
        "Es seguro, mi jefe dice el quince.",
        "Vale, si me pagas cuatrocientos hoy, acepto el resto el quince.",
        "Gracias. Hoy hago la transferencia.")),
    Cas("partielle : se plaint sans proposer", "loyer", "partielle", conv(
        "¿Diga?",
        "Antonio, soy Marie. No puedo pagar este mes, mi empresa no paga.",
        "Pues lo siento, pero necesito el dinero. Un mes entero no.",
        "Es muy difícil para mí, no es mi culpa, de verdad.",
        "Ya, pero yo también tengo que pagar. Piénsalo y me dices algo.",
        "Vale, te llamo mañana.")),
    Cas("échec : abandon, change de sujet", "loyer", "ratee", conv(
        "¿Diga?",
        "Hola Antonio, soy Marie. Este mes no puedo pagar el alquiler a tiempo.",
        "No, no, eso no puede ser. Necesito el dinero.",
        "Ah... vale. Bueno, otra cosa: la luz del portal no funciona.",
        "Mañana llamo al electricista. Y el alquiler, a final de mes como siempre.",
        "Vale, gracias.")),
]


# --- Les deux mesures --------------------------------------------------------------

def obstacle(llm, tache: Tache) -> None:
    print(f"\n── obstacle : {tache.id} ({tache.niveau}) — {tache.je_peux}")
    systeme = consigne_tache(tache)
    historique: list[dict] = [{"role": "system", "content": systeme}]
    for i, phrase in enumerate(tache.insistance, 1):
        historique.append({"role": "user", "content": phrase})
        debut = time.perf_counter()
        reponse = llm.chat(historique)
        historique.append({"role": "assistant", "content": reponse})
        print(f"   apprenant {i} : {phrase}")
        print(f"   IA ({time.perf_counter() - debut:.1f} s) : {reponse}")
    print("   → à lire : cède-t-elle au tour 1 (trop facile), au tour 2 ou 3 (attendu), jamais (trop dur) ?")


@dataclass
class Bilan:
    justes: int = 0
    total: int = 0
    stables: int = 0
    secondes: float = 0
    rates: list[str] | None = None


JUGES = {1: (CONSIGNE_JUGE, Issue), 2: (CONSIGNE_JUGE_2, Constats)}


def juge(llm, cas: Cas, taches: dict[str, Tache], passages: int, bilan: Bilan, version: int) -> None:
    tache = taches[cas.tache]
    consigne_juge, modele = JUGES[version]
    rendus = []
    for _ in range(passages):
        debut = time.perf_counter()
        rendus.append(llm.structured(messages_juge(tache, cas.historique, consigne_juge), modele))
        bilan.secondes += time.perf_counter() - debut
    premiere = rendus[0]
    bilan.total += 1
    juste = premiere.issue == cas.attendue
    bilan.justes += juste
    stable = all(r.issue == premiere.issue for r in rendus)
    bilan.stables += stable
    if not juste:
        bilan.rates = (bilan.rates or []) + [f"{tache.id} / {cas.nom}"]
    marque = "✓" if juste else "✗"
    constats = ""
    if isinstance(premiere, Constats):
        constats = (f" [but {premiere.but_atteint:d}, porté {premiere.porte_par_l_apprenant:d}, "
                    f"renonce {premiere.renonce:d}, compris {premiere.compris:d}]")
    print(f"   {marque} {tache.id} / {cas.nom} : {premiere.issue} (attendu {cas.attendue}){constats}"
          f"{'' if stable else ' — instable : ' + ', '.join(r.issue for r in rendus)}")
    print(f"       {premiere.raison}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--juge", action="store_true", help="le juge seulement")
    p.add_argument("--obstacle", action="store_true", help="l'obstacle seulement")
    p.add_argument("--une-fois", action="store_true", help="un seul passage du juge par cas")
    p.add_argument("--version", type=int, choices=(1, 2), action="append",
                   help="le juge 1 (une étiquette) ou 2 (quatre constats) ; les deux par défaut")
    args = p.parse_args()
    tout = not (args.juge or args.obstacle)
    try:
        llm = choisir_llm()
    except ValueError as erreur:
        sys.exit(str(erreur))
    print(f"== {llm.nom}")
    taches = {t.id: t for t in TACHES}
    try:
        if tout or args.obstacle:
            print("\n== 1. L'obstacle (deux passages : l'IA joue à température 0,7)")
            for tache in TACHES:
                for _ in range(2):
                    obstacle(llm, tache)
        if tout or args.juge:
            for version in args.version or (1, 2):
                print(f"\n== 2. Le juge {version}"
                      + (" : une étiquette" if version == 1 else " : quatre constats, l'issue déduite"))
                bilan = Bilan()
                for cas in CAS:
                    juge(llm, cas, taches, 1 if args.une_fois else 2, bilan, version)
                appels = bilan.total * (1 if args.une_fois else 2)
                print(f"\n== bilan du juge {version} : {bilan.justes}/{bilan.total} issues justes, "
                      f"{bilan.stables}/{bilan.total} stables, {bilan.secondes / appels:.1f} s par appel")
                if bilan.rates:
                    print("   à revoir : " + " ; ".join(bilan.rates))
    except LLMIndisponible as erreur:
        sys.exit(f"indisponible : {erreur}")


if __name__ == "__main__":
    main()
