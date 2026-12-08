import Foundation

public enum VaccineCity: String, CaseIterable, Identifiable, Codable, Sendable {
    case national, hangzhou, dongguan

    public var id: String { rawValue }
    public var displayName: String { displayName(in: Locale(identifier: "zh-Hans")) }

    public func displayName(in locale: Locale) -> String {
        let chinese = locale.language.languageCode?.identifier == "zh"
        switch self {
        case .national: return chinese ? "全国参考" : "China (national reference)"
        case .hangzhou: return chinese ? "杭州市" : "Hangzhou"
        case .dongguan: return chinese ? "东莞市" : "Dongguan"
        }
    }
}

public enum VaccineFunding: String, Equatable, Sendable {
    case nationalProgram, usuallySelfPay

    public var displayName: String { displayName(in: Locale(identifier: "zh-Hans")) }

    public func displayName(in locale: Locale) -> String {
        let chinese = locale.language.languageCode?.identifier == "zh"
        switch self {
        case .nationalProgram: return chinese ? "免疫规划 · 符合条件免费" : "National program · free if eligible"
        case .usuallySelfPay: return chinese ? "非国家免疫规划 · 通常自费" : "Outside the national program · usually self-paid"
        }
    }
}

public struct VaccineSource: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let versionNote: String

    fileprivate init(_ id: String, _ title: String, _ url: String, _ versionNote: String) {
        self.id = id
        self.title = title
        self.url = URL(string: url)!
        self.versionNote = versionNote
    }
}

public struct VaccineEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let purpose: String
    public let funding: VaccineFunding
    public let alternateNote: String?
    public let source: VaccineSource
    /// Evidence for the note when different from the source for the vaccine entry.
    public let alternateSource: VaccineSource?

    private let englishName: String
    private let englishPurpose: String
    private let englishAlternateNote: String?

    fileprivate init(_ id: String, _ name: String, _ englishName: String, _ purpose: String,
                     _ englishPurpose: String, _ funding: VaccineFunding, _ source: VaccineSource,
                     note: String? = nil, englishNote: String? = nil, noteSource: VaccineSource? = nil) {
        self.id = id
        self.name = name
        self.englishName = englishName
        self.purpose = purpose
        self.englishPurpose = englishPurpose
        self.funding = funding
        self.source = source
        alternateNote = note
        englishAlternateNote = englishNote
        alternateSource = noteSource
    }

    public func name(in locale: Locale) -> String {
        locale.language.languageCode?.identifier == "zh" ? name : englishName
    }

    public func purpose(in locale: Locale) -> String {
        locale.language.languageCode?.identifier == "zh" ? purpose : englishPurpose
    }

    public func alternateNote(in locale: Locale) -> String? {
        locale.language.languageCode?.identifier == "zh" ? alternateNote : (englishAlternateNote ?? alternateNote)
    }
}

public struct VaccinePlannedDose: Identifiable, Equatable, Sendable {
    /// Permanent schedule key; independent of city, vaccine display name, and reference date.
    public let id: String
    public let entry: VaccineEntry
    public let doseNumber: Int
    public let referenceDate: Date
    public let referenceAgeMonths: Int
    /// Informational milestone shared by multiple products; not a linkable dose.
    public let isStartingAgeOnly: Bool
}

public struct VaccineCatalog: Sendable {
    public let city: VaccineCity
    public static let verifiedOn = "2026-11-30"

    public init(city: VaccineCity = .national) { self.city = city }

    public var localSources: [VaccineSource] {
        switch city {
        case .national: return []
        case .hangzhou: return [Self.hangzhouDirectory]
        case .dongguan: return [Self.dongguanDirectory, Self.guangdongGuide]
        }
    }

    public var sources: [VaccineSource] {
        var added = Set<String>()
        return (localSources + [Self.nationalSchedule] + entries.flatMap { entry in
            [entry.source] + (entry.alternateSource.map { [$0] } ?? [])
        }).filter { added.insert($0.id).inserted }
    }

    /// An offline selection of common childhood vaccines, not a citywide inventory or eligibility lookup.
    public var entries: [VaccineEntry] {
        Self.programEntries + Self.optionalEntries + (city == .dongguan ? Self.guangdongEntries : [])
    }

    /// A general reference chart, not a booking date, catch-up plan, or automatic record reconciliation.
    /// Leave past, unlinked reference rows unconfirmed; they need not represent missed doses.
    /// Product-dependent series show only a shared starting age, where available.
    /// Eligibility-dependent programs remain in the information catalog.
    public func plannedDoses(birthDate: Date, excluding completedDoseIDs: Set<String> = [],
                             calendar: Calendar = .current) -> [VaccinePlannedDose] {
        // The clinical chart uses civil Gregorian months. Retain the caller's timezone for date-only handling.
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let birthday = civil.startOfDay(for: birthDate)
        let byID = Dictionary(uniqueKeysWithValues: Self.programEntries.map { ($0.id, $0) })
        let doses = Self.referenceDoses.compactMap { product, component, number, months -> VaccinePlannedDose? in
            let id = "nip.\(component).\(number)"
            guard !completedDoseIDs.contains(id), let entry = byID[product],
                  let date = civil.date(byAdding: .month, value: months, to: birthday) else { return nil }
            return VaccinePlannedDose(id: id, entry: entry, doseNumber: number, referenceDate: date,
                                      referenceAgeMonths: months, isStartingAgeOnly: false)
        }
        let milestones = Self.referenceStarts.compactMap { product, months -> VaccinePlannedDose? in
            guard let entry = byID[product],
                  let date = civil.date(byAdding: .month, value: months, to: birthday) else { return nil }
            return VaccinePlannedDose(id: "start.\(product)", entry: entry, doseNumber: 1, referenceDate: date,
                                      referenceAgeMonths: months, isStartingAgeOnly: true)
        }
        return (doses + milestones).sorted { ($0.referenceDate, $0.id) < ($1.referenceDate, $1.id) }
    }

    private static let nationalSchedule = VaccineSource(
        "china-nip-2026", "国家疾控局 / 国家卫生健康委：儿童免疫程序及说明",
        "https://www.ndcpa.gov.cn/jbkzzx/c100014/common/content/content_2073005020766703616.html", "2026 年版")
    private static let cdcOverview = VaccineSource(
        "china-cdc-optional", "中国疾控中心：不同年龄段的疫苗科普",
        "https://www.chinacdc.cn/jkkp/mygh/ymyf/202408/t20240824_295552.html", "中国疾控中心免疫中心")
    private static let varicellaGuide = VaccineSource(
        "china-cdc-varicella", "中国疾控中心：水痘疫苗免疫预防",
        "https://www.chinacdc.cn/jkyj/mygh02/ymkyfjb/sd/202606/t20260622_1837288.html", "2026 年 6 月")
    private static let pneumococcalGuide = VaccineSource(
        "china-cdc-pcv", "中国疾控中心：疫苗类型与作用",
        "https://www.chinacdc.cn/jkkp/mygh/ymyf/202511/t20251103_313236.html", "2025 年 11 月")
    private static let ev71Guide = VaccineSource(
        "china-cdc-ev71", "中国疾控中心：EV71 灭活疫苗使用技术指南",
        "https://www.chinacdc.cn/jkyj/crb2/bl/grxfxb/jswj_fxb/202409/P020240907592483972395.pdf", "使用技术指南")
    private static let hangzhouDirectory = VaccineSource(
        "hangzhou-clinics", "杭州市卫健委：疫苗接种单位开放数据",
        "https://data.hangzhou.gov.cn/dop/tpl/dataOpen/dataDetail.html?source_code=eeiYN%2F20210528113543728407&source_id=29571&source_type=DATA&source_type_str=A&version=2",
        "公开数据；门诊信息可能变动")
    private static let dongguanDirectory = VaccineSource(
        "dongguan-clinics", "东莞市卫生健康局：预防接种单位一览",
        "https://dghb.dg.gov.cn/zwfw/wsjsjg/content/post_4520109.html", "2026 年 11 月")
    private static let guangdongGuide = VaccineSource(
        "guangdong-optional", "广东省疾控：非免疫规划疫苗接种方案（2026 年版）",
        "https://cdcp.gd.gov.cn/zwgk/tzgg/content/post_4921212.html", "2026 年版；具体产品与门诊供应需核实")

    private static let polioNote = "符合说明书并经门诊核对的含 IPV 成分疫苗，可计入相应脊灰剂次。按免疫程序接种满 4 剂含 IPV 的疫苗后，不再接种 bOPV。"
    private static let polioNoteEN = "IPV-containing vaccines given per prescribing instructions and verified by the clinic can count toward the corresponding polio doses. After 4 IPV-containing doses on schedule, bOPV is no longer given."
    private static let dtapNote = "适龄儿童按产品说明书接种含百日咳成分的非免疫规划疫苗后，门诊可核对并计入相应百白破剂次。"
    private static let dtapNoteEN = "When age-eligible children receive a non-program pertussis-containing vaccine per instructions, the clinic can verify and count it toward the corresponding DTaP doses."
    private static let meningNote = "未满 24 月龄儿童按流脑结合疫苗说明书完成规定剂次后，门诊可核对是否计入 A 群流脑剂次。3 岁和 6 岁接种含 A、C 群成分的疫苗，可由门诊核对相应 A 群 C 群剂次。"
    private static let meningNoteEN = "For children under 24 months who complete a meningococcal conjugate series per instructions, the clinic can verify whether it counts toward group A doses. Vaccines containing groups A and C at ages 3 and 6 can be verified by the clinic toward the corresponding A+C doses."

    private static let programEntries: [VaccineEntry] = [
        .init("hepb", "乙肝疫苗", "Hepatitis B vaccine", "预防乙型肝炎病毒感染。", "Protects against hepatitis B virus infection.", .nationalProgram, nationalSchedule),
        .init("bcg", "卡介苗", "BCG vaccine", "预防儿童重症结核病，如结核性脑膜炎。", "Protects children against severe tuberculosis, including tuberculous meningitis.", .nationalProgram, nationalSchedule),
        .init("ipv", "脊灰灭活疫苗（IPV）", "Inactivated polio vaccine (IPV)", "预防脊髓灰质炎。", "Protects against polio.", .nationalProgram, nationalSchedule, note: polioNote, englishNote: polioNoteEN),
        .init("bopv", "二价脊灰减毒活疫苗（bOPV）", "Bivalent oral polio vaccine (bOPV)", "预防脊髓灰质炎。", "Protects against polio.", .nationalProgram, nationalSchedule, note: polioNote, englishNote: polioNoteEN),
        .init("dtap", "百白破疫苗", "DTaP vaccine", "预防百日咳、白喉和破伤风。", "Protects against pertussis, diphtheria and tetanus.", .nationalProgram, nationalSchedule, note: dtapNote, englishNote: dtapNoteEN),
        .init("mmr", "麻腮风疫苗", "MMR vaccine", "预防麻疹、流行性腮腺炎和风疹。", "Protects against measles, mumps and rubella.", .nationalProgram, nationalSchedule),
        .init("men-a", "A 群流脑多糖疫苗", "Meningococcal group A polysaccharide vaccine", "预防 A 群脑膜炎球菌引起的流行性脑脊髓膜炎。", "Protects against meningococcal disease caused by group A.", .nationalProgram, nationalSchedule, note: meningNote, englishNote: meningNoteEN),
        .init("men-ac", "A 群 C 群流脑多糖疫苗", "Meningococcal groups A and C polysaccharide vaccine", "预防 A 群和 C 群脑膜炎球菌引起的流行性脑脊髓膜炎。", "Protects against meningococcal disease caused by groups A and C.", .nationalProgram, nationalSchedule, note: meningNote, englishNote: meningNoteEN),
        .init("je", "乙脑疫苗", "Japanese encephalitis vaccine", "预防流行性乙型脑炎。", "Protects against Japanese encephalitis.", .nationalProgram, nationalSchedule,
              note: "减毒活与灭活疫苗的剂次数和间隔不同，请由门诊确认所用产品和接种安排。",
              englishNote: "Live-attenuated and inactivated products use different dose counts and intervals. Confirm the product and schedule with your clinic."),
        .init("hepa", "甲肝疫苗", "Hepatitis A vaccine", "预防甲型病毒性肝炎。", "Protects against hepatitis A virus infection.", .nationalProgram, nationalSchedule,
              note: "减毒活与灭活疫苗有不同的免疫程序。接种 2 剂或以上含灭活甲肝成分的疫苗后，门诊可核对是否已完成程序。",
              englishNote: "Live-attenuated and inactivated vaccines follow different schedules. After 2 or more doses containing inactivated hepatitis A, the clinic can verify series completion."),
        .init("hpv2", "双价 HPV 疫苗", "Bivalent HPV vaccine", "预防疫苗覆盖的 HPV 型别感染，降低相关宫颈癌风险。", "Protects against the covered HPV types and lowers related cervical cancer risk.", .nationalProgram, nationalSchedule,
              note: "国家免疫规划适用于符合条件的 13 周岁女孩；其他情形的疫苗品种和费用由门诊确认。",
              englishNote: "The national program applies to eligible 13-year-old girls; for other situations, confirm available products and cost with your clinic."),
    ]

    private static let optionalEntries: [VaccineEntry] = [
        .init("pcv13", "13 价肺炎球菌结合疫苗", "13-valent pneumococcal conjugate vaccine", "预防疫苗覆盖型别的肺炎球菌疾病，不预防所有肺炎。", "Protects against the covered pneumococcal types, not all pneumonia.", .usuallySelfPay, pneumococcalGuide),
        .init("rotavirus", "轮状病毒疫苗", "Rotavirus vaccine", "预防疫苗覆盖的轮状病毒所致胃肠炎。", "Protects against gastroenteritis from the covered rotavirus types.", .usuallySelfPay, cdcOverview,
              note: "不同产品的年龄限制和剂次不同，请以产品说明书和门诊核对为准。",
              englishNote: "Age limits and dose counts vary by product. Follow the product label and confirm with your clinic."),
        .init("hib", "Hib 疫苗", "Hib vaccine", "预防 b 型流感嗜血杆菌相关的侵袭性疾病，不是流感疫苗。", "Protects against invasive Haemophilus influenzae type b disease, not influenza.", .usuallySelfPay, cdcOverview),
        .init("influenza", "流感疫苗", "Influenza vaccine", "预防季节性流感；并非普通感冒疫苗。", "Protects against seasonal influenza, not the common cold.", .usuallySelfPay, cdcOverview),
        .init("varicella", "水痘疫苗", "Varicella vaccine", "预防水痘。", "Protects against chickenpox.", .usuallySelfPay, varicellaGuide),
        .init("ev71", "EV71 手足口病疫苗", "EV71 vaccine", "预防 EV71 引起的手足口病，不能预防其他病毒引起的手足口病。", "Protects against hand, foot and mouth disease caused by EV71, not other viruses.", .usuallySelfPay, ev71Guide),
    ]

    private static let guangdongEntries: [VaccineEntry] = [
        .init("pentavalent", "百白破-脊灰-Hib 五联疫苗", "DTaP-IPV-Hib combination vaccine",
              "覆盖百日咳、白喉、破伤风、脊髓灰质炎和 b 型流感嗜血杆菌相关疾病。",
              "Covers pertussis, diphtheria, tetanus, polio and Haemophilus influenzae type b disease.",
              .usuallySelfPay, guangdongGuide,
              note: "按该产品说明书接种且经门诊核对后，可计入相应百白破、脊灰剂次；不自动替换或标记已接种。",
              englishNote: "When given per product instructions and verified by the clinic, this can count toward corresponding DTaP and polio doses; it does not automatically replace or mark them complete.",
              noteSource: nationalSchedule),
        .init("men-conjugate", "流脑结合疫苗", "Meningococcal conjugate vaccine",
              "预防产品覆盖菌群所致的脑膜炎球菌疾病，不同产品覆盖的菌群可能不同。",
              "Protects against meningococcal disease caused by the groups included in the product.",
              .usuallySelfPay, guangdongGuide, note: meningNote, englishNote: meningNoteEN, noteSource: nationalSchedule),
    ]

    private static let referenceStarts: [(String, Int)] = [
        ("je", 8), ("hepa", 18),
    ]

    private static let referenceDoses: [(String, String, Int, Int)] = [
        // (catalog entry, stable series component, dose number, nationally recommended age in months)
        ("hepb", "hepb", 1, 0), ("hepb", "hepb", 2, 1), ("hepb", "hepb", 3, 6),
        ("bcg", "bcg", 1, 0),
        ("ipv", "polio", 1, 2), ("ipv", "polio", 2, 3),
        ("bopv", "polio", 3, 4), ("bopv", "polio", 4, 48),
        ("dtap", "dtap", 1, 2), ("dtap", "dtap", 2, 4), ("dtap", "dtap", 3, 6),
        ("dtap", "dtap", 4, 18), ("dtap", "dtap", 5, 72),
        ("mmr", "mmr", 1, 8), ("mmr", "mmr", 2, 18),
        ("men-a", "meningococcal", 1, 6), ("men-a", "meningococcal", 2, 9),
        ("men-ac", "meningococcal", 3, 36), ("men-ac", "meningococcal", 4, 72),
    ]
}
