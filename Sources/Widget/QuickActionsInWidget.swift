/// Нажатия выполняет приложение (см. `QuickButtonIntents`), и настоящие `QuickActions` лежат в нём.
/// Здесь то же имя без дела: без него намерения не собрались бы в расширении. В таргет приложения файл не входит
@MainActor
enum QuickActions {
    static func run(_ button: QuickButton) async {}
    static func previous() async {}
    static func dislike(trackID: String, removesMark: Bool) async {}
}
