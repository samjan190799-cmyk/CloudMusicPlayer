import Foundation

/// Проверенные источники станций. Поиск плейлистов приносил чужое: по запросу «русская поп музыка хиты» четвёртым
/// шёл «Хиты 2000-х», где треть песен зарубежные, — так на «Русский поп» попал 50 Cent. Поэтому сначала станция берёт
/// песни отсюда, а плейлисты из поиска — только если этого не хватило или YouTube это не открыл
enum RadioPlaylists {
    /// Редакторские плейлисты YouTube Music (их собирает сама редакция, жанр в них чистый): первыми — самые общие
    static func curated(for stationID: String) -> [String] {
        (curatedIDs[stationID] ?? []).map { "VLRDCLAK5uy_" + $0 }
    }

    /// Песни, «похожее» на которые остаётся в жанре: редакторских плейлистов с русской музыкой у YouTube нет
    static func seeds(for stationID: String) -> [String] {
        seedIDs[stationID] ?? []
    }

    private static let curatedIDs: [String: [String]] = [
        // Хип-хоп
        "g18": [
            "kw2wIlEv9llILhO0qoMTLsBBhmjzuibAc", // Рэп-хиты всех времен
            "lBGRuQnsG37Akr1CY4SxL0VWFbPrbO4gs", // Современные хиты хип-хопа
            "n4g8XbXdlPTtik7Fwl4RU3Gij-63HBsmo", // '00s Hip Hop
            "kznivG7S3b6r3zfqDKLHvWGn16Y-InvDo", // Хип-хоп 2010-х
            "kP2172rQNb3KFXz880xp6M98R_ME5CIKA", // Хип-хоп классика
            "mpx6f-Md6iPbWSaizatzQIHfcF33fmT7E", // Essential '90s Hip Hop
            "mFEnPWt71C547zB84TE8T42ORbAQiGe1M", // Billion Views Club - Hip-Hop
            "k1VVBVsS6pu1pVkYZK2B0EWic3i4j_TY4", // Тяжелый хип-хоп
            "lK012i9pCwk6EG19BPblG5b8m2RiNalII", // The Golden Age of Gangsta Rap
            "mVTPKuxOCw9lTge4lfOCcFyzG5S6Xllp4", // Street Rap
            "lvUeByxLQXnaTEVOLg-uWJTKe0Kx50z4E", // Хип-хоп Восточного побережья
            "mU6GwWHPorAUvZLgNsRekuN-Wvltw0oZ0" // Классический хип-хоп Западного побережья
        ],
        // Поп
        "g14": [
            "nmS3YoxSwVVQk9lEQJ0UX4ZCjXsW_psU8", // Поп-хиты всех времен
            "nSq67AJ2d75MFNJ3j_4ClEtSgC-opBM84", // Поп хиты
            "npj3EI5VV_uv_GdeeNgVpsGe5n_9YwzoI", // Pop Hotlist
            "kVuz2Y7g6AUnbFdB2hLHo6EH8ieytGHbg", // Billion Views Club - Pop
            "k8QSlZPzi4R3781ftLrAKefTJJ6x7JrVA", // Величайшие поп-хиты
            "lBNUteBRencHzKelu5iDHwLF6mYqjL-JU", // Pop Certified
            "l5vsK_hF93SboJt2sqZ94fLp-aE8aO9Tw", // Самые яркие поп-хиты
            "lujIXFjDER42RK1TByRtrZSMGXoMqfMCs", // Поп-музыка 2010-х
            "k5DSSJlM3YuIZ3ib0b0PVdfnP91-M1tHs", // Pop Royalty
            "mmJfIyWtaX2HEYZlnsdRFW-5vUnodSa-U", // Pop Hits 2025
            "k1Wu8QbZASiGVqr1wmie9NIYo38aBqscQ" // Поп-музыка 80-х
        ],
        // Рок
        "g21": [
            "nLtxizvEMkzYQUrA-bFf6MnBeR4bGYWUQ", // Рок-хиты
            "nZiG9ehz_MQoWQxY5yElsLHCcG0tv9PRg", // Классический рок: величайшие хиты
            "l3PeyHeqJh1dR78WjfsMJwRHJx9ofMvvc", // Современные Рок хиты
            "k7h5535MeHE8xmgHsrZx7HOKH4lb5vAfY", // Massive Rock Hits
            "l6aLGm9YTfnptXPJCncaK3NpN_0bX3I0w", // '90s Rock
            "keb_mIiClglpMd5ycINvnTwCkoIu5Ce3k", // '00s Rock
            "m8tb7ahoXoyC82BkVgvWpJo2TUw8VnrlI", // '70s Rock
            "kk0LcEtg39w5ewQorau6igXqWzXVrbjSg", // Рок 2010-х
            "km8O-Ih1wUwDSDLdsobHb0PURoU136_5Q" // Эпические рок-гимны
        ],
        // Электроника
        "g7": [
            "k8M88-3MJRUSCbipYWLH5socYNhDI06Sc", // EDM Anthems
            "kHSavu4ofFfVIOzsA_wa4SuMS3dc76TYQ", // Billion Views Club - EDM
            "k1YZQSV3BiZVKj-vZbGJsJoNLc6LxLJV8", // Невероятная электроника
            "kIlC_He_q02_we1RKAq1_4JEYmueTqnGs", // Энергия электроники
            "mGt2vOEjyX4yUCxY4OrzVzZLR8nPXGPgE", // '10s EDM
            "lvnl-qLThmB2VUUwN33HvXwwCOesXrH1s", // Электронная музыка 2010-х
            "n3hik1j1i-ShX3hNloQZk3OEgXHiZgif0", // Dance & Electronic Hits 2025
            "m5-Ur8LO4mxLbawH6xdL4htYBw9mq-1RI", // Trance Classics
            "lyoNj0Q6ICbWoFgMJOSjLDhVxJRH6xYu4", // Electronic Euphoria
            "kLwgLlrxA4-_EchctXgTyHR4rwRaRv1wk", // House Music 2026
            "nBrLYLD4uLur0yOG-Ayla-Ig64ZzZcy7A", // Huge House Anthems
            "n3-fNPhB7TmNTTBRXDZhcnQJg2ahWDIY8" // Drum & Bass 2026
        ],
        // Дэнс
        "g17": [
            "kWiJXUNLZM9EyS3GBGznl1ku8_cOos97U", // Танцевальные хиты
            "k6PkYWus1Mt-aKrbb0Ne8SkA2BgAk1Yy4", // Дэнс-хиты
            "nE25QmHW2mSEyfGan1RwORJyb0MzZqOpI", // Pure Dance Anthems
            "kLWIr9gv1XLlPbaDS965-Db4TrBoUTxQ8", // Современные танцевальные хиты
            "mkXiaMATud8GJQ3aX7f0nCeCqvehA9wTQ", // Dance Party Hits
            "kdvxMsHE0RUWzsMvo_HxpFf4eYX0WdhxU", // Дэнс гимны 00х
            "ltlS29HmNHZb3oCsEjfXmZhIGaWpaDZck", // '90s Dance
            "m2asL1XXo0rjoclJKHRXRwbHTgGKZLOtc", // Дэнс 2010-х
            "k-4bBZpMA00LtvrMiVcRNr0caz135-Ydw", // Дэнс-поп
            "m4PlsftW0w4vkLArkk2nt3vITURqCbGZE" // Летние танцевальные хиты
        ],
        // Тех-хаус
        "ptechhouse": [
            "lGiQTUU4XxGV7l9L5YJ3sV0zomDirmZTM", // Tech House 2026
            "n64_P7t3MmbTu7jziSk48DL-oRWO98CPE", // House + Techno Hotlist
            "kLwgLlrxA4-_EchctXgTyHR4rwRaRv1wk", // House Music 2026
            "nBrLYLD4uLur0yOG-Ayla-Ig64ZzZcy7A" // Huge House Anthems
        ],
        // Техно
        "ptechno": [
            "kGkB7EEwai6x7o-GZXQm6SsZOCxkxDIt4", // Techno 2026
            "khFJzdpmtk0_MaUuWNgqYbNamuGV623kk", // Клубное техно
            "kXYktYDAnKxMWW341vMmFTmj8zEToMzLs", // Techno Trip
            "lCqtBqKkhlmGF07XjPvt1WD8B-v8gurkE", // Trance & Techno Gold
            "lRr2S1Nmk-a4qeSFpU0WoLuVETphGyBP8", // Minimal Techno Flow
            "m50Vt6DvR0QUO6YQXcQlH9fMifwz9f_i0" // Концентрируемся под техно
        ],
        // R&B
        "g15": [
            "ne3DJMol0EVIfwcuZnx2hQak0q6EbeBlY", // Основы R&B 90-х
            "kBx-sjelcdmAxRchYQcbAMna5ZWfz3qw8", // Основы R&B 00-х
            "mGVduYmr6JCg6Abgb-wB7-Mjfp2M7Jijc", // R&B 2010-х
            "ndso2vt78gMQDkqfYSBCUQ66pjngwqjws", // R&B Hits 2025
            "lQi-t2mN-swhdhGPOg4h4Zw-P5KzdwUSM", // '90s R&B
            "mu-BhJj3yO1OXEMzahs_aJVtNWJwAwFEE", // Highline R&B
            "nGZRi-an-ruqiZlNJSGhCDHucdp2FBNfI", // Новая волна R&B
            "k4QxtdDiyPtN17wezA186nbXuqO36QOiU", // Endless R&B Throwbacks
            "l9nSIU91U-FUBH_0P9wB3dVewP9gCwD2Y", // Медляки 90х
            "kdu5Q7ctozEGcywhXnp09qaLW1WYCIUsU", // Медляки 00х
            "m4Qk3CkdpdaVKmq4O7fCdVGSI5pdV4SpQ", // Kings of R&B
            "kwJTdGJj4KpaItCZogif_xkH69VyeERKw" // R&B Party
        ],
        // Альтернатива
        "g20": [
            "kuEc3lB_I49bqnoy24kbjutvsiOi9ZQe0", // Alternative Current: Hits
            "mgHrXs_5F6wPwPFA47S8yrzCfjCi4AXDE", // All-Time Alt
            "kUJkmMyOVjf-PScW63_apL17vbrYUNVeA", // '00s Alternative
            "m_h-nx7OCFaq9AlyXv78lG0AuloqW_NUA", // '90s Alternative
            "lKzckQOFXoDEdjQ1a5sTKL4aAZxWlfD_U", // Alternative All Day
            "lwta7G0QMocNKyRZMuxrZqGlXCBhxgRqg", // Alt Icons
            "nGla7fZdBfRak2-LrbYP0aHdjz8Lwv7lQ", // 20 лет инди-гимнов
            "m9Rw_g5eCJtMhuRgP1eqU3H-XW7UL6uWQ", // Indie Anthems
            "m0Nsi5Jnn_g6qbvc7fywPRhEv1qN0PcMM", // Today's Indie Hits
            "nh3v6aejB2HjZPMJa7uuCMfyIKyH2K-kw" // Heavy Stereo: Indie Rock
        ],
        // Метал
        "g1153": [
            "nbgFAZAHrA9Wh3i9EGZFjFpBMuJNN_9mU", // Metal Hits
            "k59GXAlPBRGnPK4iQupnDUUI1AIz1t6QM", // Боги Метала
            "lhO-w4BZWObj7daKVuBz_A2wORvjyBCZU", // Основы хеви-метала
            "kdLRTwcG-OLyPU48xgkWB42KGBPKdePf0", // Foundations of Metal
            "kx0d2-VPr69KAkIQOTVFq04hCBsJE9LaI", // '00s Metal
            "khMA5iC_Hy79mWTECnc3-SNeJSt5SlZGg", // '80s Metal
            "ld9n1pQQy7GLWOFtlG_yKwTDMKdQBfb2E", // Метал 90-х
            "klX-lb-R_tprKuViujvMW7iwlx_uP2c0k", // Метал 2010-х
            "lBVNxnQ9RF9ebeFNHsaLPTJdem3IPWl7o", // Классика трэш-метала
            "mRkN4u_vp9wj0JZuVOyJyjUACfjZG_3gI", // Революция ню-метала
            "mk6AmqcHgCRhyJuYsQz5CCVdCF4SRGivs" // Metal Hotlist
        ],
        // Джаз
        "g11": [
            "m7EF_vYZXBhXNuduyXmhT00DYapc8cobs", // Джаз: лучшее
            "n8797v38N8JhZdT2JJtlM0OfIpgkJ3Mkk", // Традиционный джаз
            "l3Iir9QZmCUPLjUqyR9PmYIKkkY7YEJZA", // Кул-джаз настроение
            "mdTxN0bl86mzbRbdr9gW6MEXhBJ8h-mME", // Женщины джаз-музыки
            "nRr0zn4n0C5AGQqZKdSaSzs2zmbImOIwU", // Фортепианный джаз
            "nm4NA8cldZNPqj1D0ayZxfySeY89qedRs", // Смуз-джаз
            "mQHYdV2Vf3lFugUQfkpSsiSfgGdweAV4c", // Свинг джаз
            "kJ_IDbyBg0NncOUY83KQMQw39lspfUuT4", // Джаз-гитара
            "lzki7nUlzgW62wBDmL__RL8DiBx5Xhd8o", // Джаз-фьюжн
            "kQmVjdr90p2onIIAnijgU8u9iUUAOXM2I", // Современный лёгкий джаз
            "n7hJdfgnhIUKMgZ8afb77pS4ZF1zCAI7c", // Внимание: джаз!
            "k_nVgsjkPzM50opxbtIq9DnQP9v1-1vWc", // Романтический джазовый вокал
            "neriXH6JbZPr7Pf4LOi5bGQP-_lWRZXs4", // Уютный джаз
            "n3ReXhjzPL8oUuFUb-ZIVJRonSHhk3_Fc", // Весёлый джаз
            "mKiUysCgZF2XA7o_mtki6NYjC_MGy55QM" // Энергичный джаз
        ],
        // Классика
        "g5": [
            "mv1P2oVguxLCIDXavV-jcDG1lQyukfSpo", // Азбука классики
            "mCXhWGz-gsaTHRXqbJ3SavV9rGzZ-tUtE", // Путешествие с классиками
            "mXoN6fIdNjR49OhhEHBN3Dllo1payyEzo", // Адажио
            "ldooV6iHaoPy6VKyVuHDq0DT4lh-3tRqQ", // Фортепианная музыка
            "kAoCgQ3RabL2qHs2fhXlXxjXR2nfxAHo8", // Ноктюрн
            "mS5x3haS3YiflmBHa8rK0rOZHgn0lhG0w", // Комфорт симфоний
            "lahGu6JbqItqnvE8Juv2Kh2CkvwSx5B_w", // Мастера барокко
            "mbHOHCYgimRm1xwaa_UARrX6CC3vaPd1M", // Опера всех времён
            "kzhe4thDu2Gh_HJX-PhiswAlcxHsqjvfo", // Mellow Mozart
            "lpltY4P2bGTrMXiRAysnLCp8f8HAgOyyM", // Классический ужин
            "lVHrUZ261gedwUzxmCpbGh_CdJASp7cNE", // Камерная классика
            "mIkMchlKkmo9Y6P34-sloRxLPzKKf2cGY", // Скрипачи-виртуозы
            "li40oRtkZfR06nf8rRzgRMraDx764TEN0", // Вдохновляющие виолончели
            "kfCVjCCPVWTEtmpQ8b6VfSZLuZLKJm-Yg", // Основы Оперы
            "kmK1aMjb7sJ6eWV95Co02JwJJmdi0z05M", // Классические клавишные соло
            "l3jcyafhPprVNoFpQZL02ofimw9WsO6mE" // Прекрасные клавишные
        ],
        // Регги
        "g24": [
            "lheErTnEXzx41DFOdllzXH0qFOH6I6rbo", // Основы регги
            "lyjUksO6rVkVneKO06-gGk72X4sPfVd9s", // Солнечный регги
            "kHzdoA3aH0HIVzkOih-R5OXRrtG5sNIU8", // И снова регги
            "lTN8j40AYIG_Mc9P2t7DECfqGn0A1uQo4", // Регги релакс
            "nGgzkCTUJrY6A8IWiySTH-NK_7dNOB5Bk", // Корни регги из 70-ых
            "mZDoH2_5bVDeBMfMPsO_gFHLUfJiem8-Y", // Reggae Central
            "nxD7pTGgcC3h_8950Pbgc-So8HcuU0rqE", // Регги 2010-х
            "kKSL58K7ReSqMM5jwKWS7-kAgEBWLU5CI" // Главные хиты дэнсхолла
        ],
        // Латино
        "g12": [
            "k65HGS9qxq_UK6rXM0gh6tFGXcICif1_g", // Éxitos Latinos
            "m2MpUcPSM6KRuGuqB0BiXI0MVKFKV73H4", // Billion Views Club - Latin
            "n4zzKHbXQU-ankKNLRVD-ctQmP9YsjtxA", // Latin Hits 2025
            "mFaoBNPmTUVcY51UGFuAYedXv4kXuqg5M", // Основы реггетона
            "lOAAW-PX5XUed76iQefCxkOXd6m6ZvyiM", // Latin Now
            "kV0Nh-OIcnh8LppyiFE4lhhWZEvaPQEOY", // Hot Reggaeton
            "kgnP5f5cfX5A5X2-zNFPQ914cZrtXwXH4", // Las Más Pop
            "n1fjdTc-zRtRJElUbyT4V6TUY3Eh7-4Ro", // Латиноамериканская поп-музыка 2010-х
            "m-H5tH6XKlmMxXlwyUSgwCdGC1dCpaQsk", // Classic Latin Hits
            "lk7bC42AIcIBpSBiioTBrFdJeDNLSGCyE", // Old-School Reggaeton
            "npkgrjOge0uceDgFNjxp5ymEDMdUUHQ_4" // Fiesta Latina
        ],
        // K-Pop
        "g51": [
            "lYcZ4MYVJGyRwpiW773f6tOgQGK8rqD9Q", // K-Pop: лучшее
            "l7wbVbkC-dG5fyEQQsBfjm_z3dLAhYyvo", // K-HITLIST
            "nv-tvtQSHjI9sEnN3M6QgK3m5JeaE-6zE", // K-Pop Hits 2025
            "l7K78k4EkjcFojhd1617rmUjY-aet6-t0", // K-Pop вечеринка
            "mHW5bcduhjB-PkTePAe6EoRMj1xNT8gzY", // K-Pop: Гёрл-группы
            "lxz1SeC-dOdPiaFdndgqIrhnAfwv1DohM", // K-Pop Boy Band Essentials
            "m3bDDvZXaWgtNoa1_Tf4on7Hmc1rNM6Bw", // K-Pop: Лучшие бойз-бэнды
            "me5bomWiQ5mxrvua6SYaBc-gws7r7YI2Y", // K-Pop: Лучшие гёрлз-бэнды
            "mGqpnGXDOvy6gNQuhdbZEAkjQ_gVJnbx0", // Бодрящий K-pop
            "k4RceM5BqUxVY66agjm-hru6HOUEwgi7Q", // The Hits: 10s K-Pop
            "ltlzGKYlRekORMvbjNz7WRE_LHcWiBAGY" // The Hits: 00s K-Pop
        ],
        // Саундтреки
        "g16": [
            "nixo3rhrzllo_TPCR0bOGV_Sw-dZdkuHU", // Хиты саундтреков
            "lWUgQMJH8qJHlLGqmzTY2jcIMePc8Rdi8", // Оскароносные саундтреки
            "lwuEBboC99qPJNGXs0Um80VvHYNtxSTFg", // Эпические саундтреки
            "kXvJt59314AsVv6QdJnFqHL7W75HkqtB4", // Инструментальные саундтреки
            "m7lPvSqMhf3jITap1dAptuHHpzMeeGd4Y", // Хиты из кинофильмов 80-х
            "kOsYSBxoUGcH9CVrdvMrd037xXn9e9PKc", // Presenting Hans Zimmer
            "nHUxMxyfVzTCTejkP1gnj6wR3d0RtxbqU", // Музыка из фильмов Квентина Тарантино
            "miLWNpTeijYvQSlKHp8wU6xVGhSUSR0P0", // Songs From Animated Movies
            "nwGVTzraBvAR-wPGHBPeqp4Qb139ns16Y" // 21st Century Disney
        ],
        // Спокойное
        "mchill": [
            "mYa86YJNGqE4Jl5jG7DZP9NKdflw0hQL0", // Super Chill
            "nDL8KeBrUagwyISwNmyEiSfYgz1gVCesg", // Спокойный поп
            "m_0U5VQNyyzwwH1lRi7cPAAGXqNQnAOqY", // Поп-хиты для отдыха
            "kKEOZ3x5ED4hNxb8lHXhOp5cHFW_CbwMk", // Low Key
            "np_soSTj6w3-N7Dh_xmdDpQINJ8LsVpa8", // Софт-поп
            "mPolD_J22gS1SKxufARWcTZd1UrAH_0ZI", // deep chill
            "nBE4bLuBHUXWZrF59ZrkPEToKt8M_I3Vc", // Coffee Shop Blend
            "kuj0ZF7ijSaRt3ZlJ3iv2YOWBjp9zyF1Q", // Инди в кофейне
            "mSaYvcoVvag_GrAc593WX3MoxTLvUXYT8", // Спокойный вечер
            "mdwsZFtQhJyGQPuQA612VoRPXp-OJfzx8" // Хиты в акустике
        ],
        // Бодрое
        "mworkout": [
            "l7u7RCjtiI_I3m5EgnI-V9yWAgx0RNy1E", // Энергичные поп-хиты
            "mfdqvCAl8wodlx2P2_Ai2gNkiRDAufkkI", // Позитивные поп-хиты
            "mVJ3RRi_YBfUJnZnQxLAedQQcXHujbUcg", // Pump-Up Pop
            "lV2nSIwNU8070lncN33m1P_VbWwkGKxzE", // Ultimate Happy Songs
            "nfs_t4FUu00E5ED6lveEBBX1VMYe1mFjk", // Dance Pop Bangers
            "kbqXHXB9aBQaqThDKOimGGcZEPubq3znc", // The Happiest Pop
            "nHl3QTEJsWnqZQU8pzNrBudfrbzr_kLCg", // Don't Worry Be Happy
            "kY7Uomg8uSGAGuvMIKc3HsVg_ipocKTrE", // Поп-музыка для отличного настроения
            "lb6CVU6S4uVugLVNTU9WhqfaomWAgnho4", // Кричащие поп-хиты
            "lFlKms7Zm3D734_wJr1p7ErNkAivAHGVs" // Потрясающие поп-ремиксы
        ],
        // Тренировка
        "mgym": [
            "n7AeQQ7AO_YuS1kymCjW_OgEkplisOXoA", // Музыка для тренировок
            "lVm93MPGWY2gMYbeUHn2Y5HnRNRzMbQfM", // Lose Yourself
            "nJbR-8l4mhUUclTVrykXZdK1vqjU3caCg", // Energy Boost - Pop & Dance
            "m-YJyz6cquN8dHWwbuwWJpoY7gC2dSaVo", // Потеем под EDM
            "lX24L_CGP46xH6pM4FgXpX4yNr3jX9xpU", // Cardio Hip Hop
            "kPqJ_FiGk-lbXtgM4IF42uokskSJZiVTI", // Кардио-поп
            "lzB6nj0ob7hek-ioXrT29KKMrjqyTDN5w", // Тренировка под хард-рок
            "lvhDOHjoj-PTrwErtypf8M1FMmSiVpjkI", // Спортивный данс-поп
            "n98QvXh-IJb1Oi9CiIOTZhf2D1oM_Mlrg", // Стальные мышцы: тренировка под хиты 90-х
            "lfHrWBAL48ByDno7Wbnr5PMRFOvRZpOfU", // Агрессивный рок и рэп для треньки
            "kseDBOb7scVzMwbevR36JhOBYKc7Iy6Zc" // Апперкот
        ],
        // Вечеринка
        "mparty": [
            "n4PuqfjXs63tz7E3lEs2av_rSBmuJqf-k", // Громкие хиты для вечеринок
            "nvu_HUY0DPNpbB_V0moUfs9s5zABAF8xQ", // Ultimate '90s Party
            "nZgpioZcDw6oYAp4o3oUNTWdVK0j_XyWo", // '10s Party
            "mkXiaMATud8GJQ3aX7f0nCeCqvehA9wTQ", // Dance Party Hits
            "mdFeaJL-S0sClXygtjtCC1WlP1F0-qRRk", // Хип-хоп вечеринка
            "nPdmGecdJRaqPu4e-8J_f0Hon62LgsnUs", // Ultimate Karaoke Party
            "lEJSMz3ixa8UNloLg1geQT_DsB0C9a02g", // Танцевальный марафон: дискотека 80-х
            "kVRnJPeKUO-68eZiQwF8cf9v-rPjnUM4A", // Рок-гимны для вечеринок
            "lBNUteBRencHzKelu5iDHwLF6mYqjL-JU" // Pop Certified
        ],
        // Для работы
        "mfocus": [
            "kb7EBi6y3GrtJri4_ZH56Ms786DFEimbM", // Лоу-фай хип-хоп
            "nvRGXHpFzon8qbPTZhuoSq3WO4ccYvmHM", // Полная концентрация
            "nIQ-vZjrOsAAHK2SNZZO7mJ0e1yak6baE", // Электронная музыка для работы
            "nP64-u5MXfV4txrErGCxucDQ9iyAnE9F4", // Инструментальный хип-хоп
            "nZJzoZEBYRptA2XXskbxGTvKkevapT_F4", // Вечерний лоу-фай
            "nVGlSRAJGpBoC9aVGFGOLC0aWnEFenoQs", // Работаем под джаз-хоп
            "k8GvsGbBT2D5lvGqOc6gAitzrcWVvecYI", // Инструментальные даунтемпо
            "lX29m3FBic7gGpiZ_4hhJWAzLu4Sz6OME" // Ambient Focus
        ],
        // В дорогу
        "mdrive": [
            "lFEoPERQkmQaGbKsaqcQdaKRFcJ4gIn_s", // It's a Beautiful Day
            "mGYde2Wyx9INZd6GbPcMWkxDOu6Utmedw", // Хиты 10-х
            "l2pHac-aawJYLcesgTf67gaKU-B9ekk1o", // Хиты 00-х
            "nQkPLhMF6chdzKSlWdX8NHMrLVpdci-eU", // The Hits: '90s
            "lWy02cQBnTVTlwuRauaGKeUDH3L6PXNxI", // Позитивная рок-классика
            "k4sXYMRc7kePx3BjjVv5z2fB1CePqvVDw", // Classic Feel-Good Pop
            "l5fqcqrL-bmWMGgd4Zot1VCpeU0tjtbLY", // Веселая музыка 00-х
            "muSr5invJTS52u5SQSx35KszesmY-YMWQ", // OK Commuter
            "legzBwc-1CVVWXeVLP33uP3aH_nfE_nqQ" // Oldies Out Loud
        ],
        // Романтика
        "mlove": [
            "kW-moSFMAFOKAIVYn9IDrZKWEJA3cP9UU", // Лучшие песни о любви
            "m_dpGf2z9pm_ipgNyy_0j3vSs28a1BgTo", // Поп-серенады
            "mibxs1G4XQF8vFFlnlyBimkbFP7fKUh3U", // Поп-баллады
            "nyKVppE-RpLkeCcwLct4rvN9e8AAsS_qw", // Рок-баллады
            "l1oO11DBO4FD8U7bOrqUKK5Y_PkISUMQM", // Сладкий поп о любви
            "k1KQjTt3MaexXBq8UATmtJSFaR0IDt2XA", // Rock Lovers Mixtape
            "np-ufHI4pLUbNNW8NVYznT2qZp3the3_o", // Акустические серенады
            "km8j1Msn0n8FTLRIw0krI9k2sf-t1Z4hg", // Акустические версии любовных песен
            "kfocULaE1ZmVD0lO2WZS1iTkDyo0SpxVw" // Ужин при свечах
        ],
        // Грустное
        "msad": [
            "lsdV5oBPFEC87QS1yTL1UFbqzVmKNAisE", // Клуб одиноких сердцец
            "mJJrNSdgacA-TiHICze18hg5SrcOOvIyI", // Поп-музыка для расставаний
            "mIY1OIxvwlIkS_U3MX6O5uHZXkB-LiJu8", // Sad Bangers
            "l1gMPJiNcAr_Fie2uXiJfMNvlGWMx3XU4", // When the Party's Over
            "nRFKmL13urbE-A89oJfnt1-u1hfiCLriA", // Сожги фотографии
            "lcM4s2QvgekvNoHcX6dmb0pCl2aMgFxdc", // Wallow
            "nuMpvdFFPBATWGBB1IQEokh8u3jELKnSc", // sad summer
            "lp8LtelM9GiSwRFGGQjctKaGoHcrgQVEU", // #sadforever
            "nU67GE7pONSBJf0BR9n9bb_wp517NO6wo" // yearning
        ],
        // Для сна
        "msleep": [
            "lWpivTL71XRxOpopcMR26TK35Swhkgl7A", // Песни для сна
            "naZbZR0biQkhIHsrfLLQ8bn2qNIzFy05s", // sleep
            "lbcexX19-ShfMgzXpxayVFh_9l4Dml-kg", // Медленные фортепианные соло
            "lakC34Al6Kd5kidN8Bq0jpdnGUpIw2ctQ", // Ночной эмбиент
            "ntOL7kXTRxvIvmIsrYzKQ_MEpBdIywpQc", // Акустическая музыка, которая поможет уснуть
            "kIMj6ScYWghk2sQarkFf0gLcAYL7bFKNs", // Ночная акустика
            "lsl0WiIp96sJajCIcHkUnOWtsU29tDSNg", // Нежные акустические инструменталы
            "l7nE3iR6eJpMdU08uxoNBJ7QenxwqfY0E", // Шёлковые голоса
            "k83Q0BJ_yGLX2nTNKxOXb3BP3Pb7uMIN0", // Классика для сна
            "ldooV6iHaoPy6VKyVuHDq0DT4lh-3tRqQ", // Фортепианная музыка
            "mnKbfhUjUd3pHiBjNTWyxOlPQ5FzL4Pe4", // Indie Lullaby
            "l2OjbOL4oVkkHE86UT6oQCNufuv8d0luQ" // Медитация перед сном
        ]
    ]

    private static let seedIDs: [String: [String]] = [
        // Русский поп
        "rrupop": [
            "Cf2ASJCa_Iw", // ANNA ASTI — По барам
            "sfd2xj9xtN0", // Люся Чеботина — Солнце Монако
            "9LtaOKsbhBk", // Zivert — Life
            "XnrXCpHBor8", // Artik & Asti — Грустный дэнс
            "x105Z3X-NK0", // HammAli & Navai — Птичка
            "yM1QjdoLmxQ", // JONY — Комета
            "u2XDNUHL_JM", // Ваня Дмитриенко — Венера-Юпитер
            "xSgT4ZtT5M0", // NILETTO — Любимка
            "aqsgyOhrRMY", // Dabro — Юность
            "xfT645b6l0s", // Клава Кока — Покинула чат
            "1jCQ1q-c7NI", // Мари Краймбрери — Океан
            "j_LrXZbOAWQ", // Дима Билан — Держи
            "Q8WJz-DmPVg", // МакSим — Знаешь ли ты
            "J_xdcq0vZw0", // Звери — Просто такая сильная любовь
            "U0vduC21YwI", // Ёлка — Прованс
            "Hxab_Sr132o", // Руки Вверх! — 18 мне уже
            "rFvV5_UnSeM", // SEREBRO — Мама Люба
            "6gCbAkqMKYg", // LOBODA — Твои глаза
            "bFHak21e230", // Егор Крид — Самая самая
            "fou72UMdG0k", // Градусы — Голая
            "oDSuwebHbKo", // Винтаж — Ева
            "fT8ElbZTGdg", // Полина Гагарина — Спектакль окончен
            "p6BH7lIoEY0", // IOWA — Улыбайся
            "FAAM7wdtXmg", // Дора — Втюрилась
            "1y4Xdx2pBO0" // ELMAN, MONA — Чёрная любовь
        ],
        // Русский рэп
        "rrurap": [
            "iMTczje7GCI", // MACAN — red flag
            "A_zY_lmPQDw", // A.V.G, MACAN — Спой
            "xRFhd_YfF4Y", // Miyagi & Эндшпиль — Vector
            "x1ZtIVuHph0", // Miyagi & Andy Panda — Kosandra
            "iHK-v2KCdEQ", // Баста, Гуф — Самурай
            "pRn05UWBXBY", // Скриптонит — не расслабляйся
            "ucgAi6WIbg4", // Big Baby Tape, Aarne, Toxi$ — Ameli
            "XBleNfmkScA", // Oxxxymiron — Город под подошвой
            "8zHjanBzZt8", // Каста — Вокруг шум
            "S8VuUv4hwEo", // Noize MC — Выдыхай
            "_zwH08PxxJY", // Guf — Ice Baby
            "ui6J7jmgvBw", // Кравц — Обнуляй
            "unrs1wnz0r4", // ЛСП — Монетка
            "yfF0RBxY1PY", // FACE — Бургер
            "l7v8DAbIOx0", // PHARAOH — Дико, например
            "6RY8RIRyYwU", // Каспийский Груз, Guf — Всё за 1$
            "pZwsi_LJM_M", // ICEGERGERT, OBLADAET — Irkutsk Power
            "-7n4t0cbVD4", // MORGENSHTERN, Элджей — Cadillac
            "EsX-0VBb0j0", // Макс Корж — Жить в кайф
            "wOBnq0Ewz5k", // Элджей, Feduk — Розовое вино
            "wj00r8IiJ7w", // Хаски — Я боюсь
            "1rLTy3HKgoU" // SLIMUS, Словетский — Азимут
        ],
        // Шансон
        "schanson": [
            "_wnQ3Ow02yQ", // Михаил Круг — Владимирский централ
            "TdFXoMDnqgs", // Бутырка — А для вас я никто
            "Kv-tbdVOuOA", // Михаил Шуфутинский — Третье сентября
            "5dIeWvWjzIE", // Ирина Круг, Виктор Королёв — Букет из белых роз
            "nZ3BSjI26y8", // Жека — Кукушка
            "O36ChTvHRfY", // Сергей Наговицын — Без проституток и воров
            "w8qYJmuTRq8", // Иван Кучин — На чёрных ресницах
            "n0QsKa-Km2o", // Воровайки — Мотыльки
            "NSivYYE2j_8", // Лесоповал — Я куплю тебе дом
            "tk-pojQwgG0", // Любовь Успенская — Кабриолет
            "dN4-3_z69_4", // Вилли Токарев — Небоскрёбы
            "NpqeL01fp-U", // Александр Новиков — Вези меня, извозчик
            "xBMFvVMmF-w", // Александр Розенбаум — Вальс-бостон
            "3dJxre6LNyI", // Елена Ваенга — Курю
            "CnuHq9krFH4", // Сергей Трофимов — Город Сочи
            "E0XwqhyjIt0", // Аркадий Кобяков — Всё позади
            "n_bJ4VpD-yQ", // Петлюра — Скорый поезд
            "ZaehHXPs8D8", // Владимир Ждамиров — В чужие края
            "IYSbW3ma7Lw", // Александр Дюмин — Зараза, брось
            "4gSizchxkLc", // Андрей Бандера — Не любить невозможно
            "R6JsNEKvfuU", // Григорий Лепс — Рюмка водки на столе
            "0A93B1pTHcs", // Вика Цыганова, Михаил Круг — Лебеди
            "YL8Q8So3MUk" // Рождество — Так хочется жить
        ]
    ]
}
