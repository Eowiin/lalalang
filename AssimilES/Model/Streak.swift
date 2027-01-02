import Foundation

/// La série de jours, commune à l'accueil, aux Progrès et aux Réglages.
enum Streak {
    /// Nombre de jours consécutifs avec une séance validée, en comptant aujourd'hui,
    /// ou hier si la séance du jour n'est pas encore validée (sinon la série
    /// paraîtrait rompue tous les matins).
    ///
    /// La validation, pas le temps écouté : quelques secondes de découverte ne
    /// font pas une séance, et la série ne doit pas dire le contraire de l'accueil.
    static func current(validatedOn dates: [Date], today: Date, calendar: Calendar = .current) -> Int {
        let validated = days(validatedOn: dates, calendar: calendar)
        guard !validated.isEmpty else { return 0 }

        let start = calendar.startOfDay(for: today)
        var cursor = validated.contains(start)
            ? start
            : calendar.date(byAdding: .day, value: -1, to: start)!

        var count = 0
        while validated.contains(cursor) {
            count += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor)!
        }
        return count
    }

    /// Les dates qui comptent : les étapes de leçon finies, les révisions finies, les cycles finis de la séance
    /// adaptative, et les jours
    /// d'avant, faits sur les leçons d'Assimil (retirées de l'app). De ceux-là, il ne
    /// reste que le temps d'étude : c'est lui qui les garde dans la série.
    ///
    /// `lessons` : les étapes finies avant le 2027-01-02 n'ont pas inscrit de temps ; leur
    /// dernier jour est dans l'avancement.
    static func dates(sessions: [StudySession], events: [StudyEvent], lessons: [UnitLessonProgress]) -> [Date] {
        sessions.compactMap(\.completedAt)
            + events.filter { $0.activity == StudyEvent.Activity.assimilDaily }.map(\.startedAt)
            + events.filter { [StudyEvent.Activity.lessonDone, StudyEvent.Activity.vocabDone].contains($0.activity) }.map(\.day)
            + lessons.filter { !$0.doneSteps.isEmpty }.flatMap { [$0.updatedAt] + [$0.completedAt].compactMap(\.self) }
    }

    /// Les jours où une séance a été validée, ramenés à leur début.
    static func days(validatedOn dates: [Date], calendar: Calendar = .current) -> Set<Date> {
        Set(dates.map { calendar.startOfDay(for: $0) })
    }
}
