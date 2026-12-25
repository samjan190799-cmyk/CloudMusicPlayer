import Foundation

/// Кто из русскоязычных исполнителей что поёт. По языку песни жанр не узнать: Гуф и Zivert поют по-русски, но
/// на «Русском попе» нужна только Zivert. А по-английски подписаны и 50 Cent, и Big Baby Tape — и второй на
/// «Русском рэпе» нужен. Кого здесь нет, о том судит `RadioGuard`: язык песни и жанр в Apple Music
enum RussianArtists {
    struct Scene: OptionSet, Hashable {
        let rawValue: Int
        static let pop = Scene(rawValue: 1)
        static let rap = Scene(rawValue: 2)
        static let chanson = Scene(rawValue: 4)
        /// Своей станции у русского рока нет, но на поп и рэп он попадать не должен
        static let rock = Scene(rawValue: 8)
    }

    /// Что поёт исполнитель; nil — его нет в списках
    static func scene(of artist: String) -> Scene? {
        let key = key(artist)
        return key.isEmpty ? nil : scenes[key]
    }

    /// Одно имя пишут и кириллицей, и латиницей: «Моргенштерн» и «MORGENSHTERN». Сравниваем все буквы: по одним
    /// согласным Snoop Dogg — «Синяя птица», а Korn — «Корни». «Группа Краски» и «БУТЫРКА гр.» — просто «Краски» и «Бутырка»
    static func key(_ artist: String) -> String {
        var name = artist.lowercased().replacingOccurrences(of: "ё", with: "е")
        name = groupWord?.stringByReplacingMatches(in: name, range: NSRange(name.startIndex..., in: name), withTemplate: " ") ?? name
        return NameMatching.spelling(name).replacingOccurrences(of: "kh", with: "h")
    }

    private static let groupWord = try? NSRegularExpression(pattern: "\\b(группа|гр)\\b\\.?")

    private static let scenes: [String: Scene] = {
        let lists: [(scene: Scene, names: String)] = [
            (.pop, pop), ([.pop, .rap], popAndRap), (.rap, rap), (.chanson, chanson), ([.chanson, .pop], chansonAndPop),
            (.rock, rock), ([.rock, .pop], rockAndPop)
        ]
        var result: [String: Scene] = [:]
        for (scene, names) in lists {
            for name in names.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
                let key = key(name.trimmingCharacters(in: .whitespaces))
                if !key.isEmpty { result[key] = scene }
            }
        }
        return result
    }()

    private static let pop = """
        Zivert, Зиверт, JONY, HammAli, Navai, HammAli & Navai, Artik & Asti, Artik, Asti, ANNA ASTI, Артём Качер, Дима Билан, Сергей Лазарев
        Полина Гагарина, Ёлка, Elka, МакSим, Максим, Руки Вверх, Сергей Жуков, Мари Краймбрери, LOBODA, Светлана Лобода, NILETTO, Нилетто
        Люся Чеботина, SEREBRO, Серебро, НЮША, NYUSHA, IOWA, Айова, MBAND, Dabro, Rauf & Faik, Rauf, Faik, The Limba, MIA BOYKA, Клава Кока, Klava Koka
        Ольга Бузова, Филипп Киркоров, Алла Пугачёва, Валерия, Ани Лорак, Вера Брежнева, ВИА Гра, Потап и Настя, Потап, Настя Каменских
        Время и Стекло, Винтаж, Анна Плетнёва, Градусы, 5sta Family, 5ivesta Family, Банд'Эрос, Фабрика, Корни, Иванушки International, Иванушки Int
        Отпетые мошенники, Блестящие, Жанна Фриске, REFLEX, Рефлекс, Дискотека Авария, Hi-Fi, Тату, t.A.T.u., Глюк'oZa, Глюкоза, Согдиана, Алсу
        Юлия Савичева, Виктория Дайнеко, Стас Пьеха, Dan Balan, Дан Балан, Ирина Дубцова, Слава, Жасмин, Николай Басков, Валерий Меладзе
        Леонид Агутин, Анжелика Варум, Владимир Пресняков, Кристина Орбакайте, Наташа Королёва, Татьяна Буланова, Андрей Губин, Натали
        Игорь Николаев, Игорь Крутой, Александр Серов, Олег Газманов, Ласковый май, Юрий Шатунов, Андрей Разин, Мираж, Маргарита Суханкина
        Комбинация, Алёна Апина, На-На, Технология, Кар-Мэн, Богдан Титомир, Шура, Гости из будущего, Ева Польна, Оксана Почепа, Акула, Демо
        Вирус, Краски, Тутси, Чай вдвоём, Стас Костюшкин, Премьер-министр, Smash, Смэш, EMIN, Эмин, А'Студио, A'Studio, Burito, Братья Грим
        Юлианна Караулова, Ханна, Миша Марвин, Бьянка, Open Kids, MONATIK, Макс Барских, Max Barskih, Иван Дорн, Quest Pistols, Quest Pistols Show
        Little Big, Cream Soda, Артур Пирожков, Александр Ревва, Хабиб, Galibri & Mavik, Galibri, Mavik, Gayazov$ Brother$, Filatov & Karas
        DJ SMASH, Руслан Добрый, ELMAN, Andro, TONI, MONA, JANAGA, Akmal', Idris & Leos, Leos, Ваня Дмитриенко, Дора, DEAD BLONDE
        DJ Грув, DJ Groove, Enjoykin, Асия, ASIYA, Betsy, Мария Янковская, Аня Пересильд, Wallem, SABI, By Индия, MIROLYBOVA, SHAMI
        Sevak, Севак Ханагян, Jazzdauren, Jambul, Kamazz, Денис Розыскул, Амирчик, Ramil', Рамиль, Lx24, Олег Майами, DAVA, ANIVAR, MIRAVI, BEARWOLF
        Травма, Angel Vox, Братство Атома, Татьяна Куртукова, AY YOLA, IVAN VALEEV, daryana, GAVRILINA, Elsen Pro, RASA, 2Маши
        CHEPIKK, ENZRO, Mr.Credo, Максим Фадеев, Наргиз, Игорь Тальков, Нэнси, Комиссар, Вадим Усланов, Сергей Васюта, Сладкий Сон
        Андрей Державин, Игорь Корнелюк, Михаил Боярский, Юрий Антонов, София Ротару, Лев Лещенко, Валерий Леонтьев, Лайма Вайкуле
        Вячеслав Добрынин, Верасы, ВИА Верасы, Самоцветы, Песняры, Форум, Виктор Салтыков, Фристайл, Вадим Казаченко, Женя Белоусов, Влад Сташевский
        Ирина Понаровская, Михаил Муромов, Электроклуб, Анне Вески, Яак Йоала, Земляне, Весёлые ребята, Синяя птица, Пламя, Цветы, Интонация
        DOROFEEVA, Дорофеева, KAZKA, MOLLY, Ольга Серябкина, Катя Лель, Лолита, Пропаганда, Непара, Те100стерон, Тестостерон, Пицца, HENSY, 5УТРА
        QP Show, MACHETE, TARAS, Алексей Воробьёв, Сати Казанова, Alexander Rybak, Елена Терлеева, Фактор-2, Faktor-2, HOLLYFLAME
        Мария Ржевская, Монокини, КУЧЕР, Марина Журавлёва, Кай Метов, Сергей Беликов, Александр Барыкин, Владимир Кузьмин, Дюна, МГК
        Профессор Лебединский, Русский размер, Лара Фабиан, Игорь Саруханов, Ольга Кормухина, Божья коровка
        """

    /// И поп, и рэп: их ставят и на поп-радио. Какая именно песня — подскажет жанр в Apple Music
    private static let popAndRap = """
        Баста, MACAN, Xcho, Jakone, Kiliana, SCIRENA, YASMI, Егор Крид, Egor Kreed, Мот, Джиган, Geegun, Тимати, Doni, Элджей, Allj, Feduk, Jah Khalib, MATRANG
        T-Fest, Макс Корж, Тима Белорусских, Леша Свик, HOMIE, GAZIROVKA, Мэйби Бэйби, Maybe Baby, INSTASAMKA, Slava Marlow, Rakhim, Bahh Tee, VERBEE, НЛО
        V $ X V PRiNCE, V $ X V PRINCE, Kavabanga Depo Kolibri, kavabanga, Depo, kolibri, Nebezao, ЛСП, Скруджи, GANVEST, Джарахов, Кравц, MORGENSHTERN
        """

    private static let rap = """
        Ноггано, Гуф, GUF, Centr, Птаха, Ptaha, Slim, SLIMUS, QП, Каста, Влади, Смоки Мо, Красное Дерево, АК-47, Витя АК, Триагрутрика, ТГК
        Словетский, Каспийский Груз, Рем Дигга, 25/17, Грот, Noize MC, Oxxxymiron, Markul, ATL, i61, Thomas Mraz, LOQIEMEAN, Jeembo, PHARAOH
        Boulevard Depo, Скриптонит, Skryptonite, Scriptonite, 104, Niman, Miyagi, Miyagi & Эндшпиль, Miyagi & Andy Panda, Andy Panda, Эндшпиль, TumaniYO, HLOY
        масло черного тмина, Big Baby Tape, Kizaru, OG Buda, MAYOT, SALUKI, OBLADAET, Toxi$, Aarne, BUSHIDO ZHO, FRIENDLY THUG 52 NGG
        ICEGERGERT, A-This 52, SODA LUV, Платина, 163ONMYNECK, Lovv66, Scally Milano, uglystephan, Yanix, FACE, GONE.Fludd, Хаски, Husky, Слава КПСС
        Замай, Джизус, Lizer, Кишлак, A.V.G, Гио Пика, Честный, Эсчевский, BODIEV, JAMIK, VILLIAN, madk1d, 9mice, Темный принц, Kai Angel
        BLAGO WHITE, THRILL PILL, ST, L'One, Лигалайз, Bad Balance, Децл, Мальчишник, Дельфин, Многоточие, Дымовая завеса, Триада, Типси Тип
        Адвайта, Murovei, Rigos, hatikoali, HAUNTED FAMILY, Heronwater, ALBLAK 52, FORTUNA 812, Moreart, Krbk, Fike & Jambazi, Fike, Jambazi
        """

    private static let chanson = """
        Михаил Круг, Ирина Круг, Бутырка, Владимир Ждамиров, Сергей Наговицын, Иван Кучин, Жека, Евгений Григорьев, Воровайки
        Михаил Шуфутинский, Вилли Токарев, Любовь Успенская, Александр Новиков, Александр Розенбаум, Лесоповал, Петлюра, Юрий Барабаш
        Катя Огонёк, Вика Цыганова, Елена Ваенга, Трофим, Сергей Трофимов, Виктор Королёв, Гера Грач, Рождество, Геннадий Селезнёв, Бумер
        Александр Дюмин, Аркадий Кобяков, Геннадий Жаров, Анатолий Полотно, Евгений Кемеровский, Игорь Слуцкий, Слава Медяник, Аркадий Северный
        Владимир Высоцкий, Ярослав Сумишевский, Сергей Любавин, Инна Вальтер, Ваграм Вазян, Арсен Шахунц, Рустам Нахушев, Зульфия Чотчаева
        Антиреспект, Запретка, Андрей Бандера, Алексей Брянцев, Ефрем Амирамов, Михаил Гулько, Рада Рай, Афина, Татьяна Тишинская, Беломорканал
        Пятилетка, Золото Шансона, Радио Шансон, Русский Шансон
        """

    private static let chansonAndPop = """
        Григорий Лепс, Стас Михайлов, Ирина Аллегрова, Султан Лагучев, Ислам Итляшев, Любэ, Николай Расторгуев, Arkadi Dumikyan, Аркадий Думикян
        Валерий Залкин, Андрей Картавцев
        """

    private static let rock = """
        Кино, Виктор Цой, ДДТ, Алиса, Аквариум, Наутилус Помпилиус, Агата Кристи, Король и Шут, Ария, Кипелов, Сектор Газа, Гражданская оборона
        Чайф, Чиж, Чиж & Co, Пикник, Lumen, Порнофильмы, Пилот, Тараканы, Слот, Louna, Эпидемия, Машина времени, Крематорий
        """

    private static let rockAndPop = """
        Звери, Земфира, Мумий Тролль, Город 312, Сплин, Би-2, Нервы, Три дня дождя, Ленинград, Uma2rman, Жуки, Бумбокс, Танцы Минус
        Вячеслав Быков, Александр Иванов, Рондо, Високосный год, Смысловые галлюцинации, Братья Карамазовы, ЧИ-ЛЛИ, Дети Фелини
        """
}
