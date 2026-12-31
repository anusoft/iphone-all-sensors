import Foundation
import HealthKit

/// The recap's words. Its language is chosen apart from the app's, so it does
/// not go through `LocalizationManager`. Labels are plain nouns ("Steps",
/// "Nights recorded: 210") because many of these languages change the noun with
/// the number. One line per key, in the order of `languages`.
enum RecapText {
    static let languages: [AppLanguage] = [.english, .chinese, .hindi, .spanish, .french, .arabic, .bengali, .portuguese,
                                           .russian, .urdu, .thai, .japanese, .korean, .german, .italian]

    static func t(_ key: String, _ language: AppLanguage, _ values: [String: String] = [:]) -> String {
        guard let row = table[key], let index = languages.firstIndex(of: language) else { return key }
        return values.reduce(row[index]) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    static func locale(_ language: AppLanguage) -> Locale { Locale(identifier: language.rawValue) }
    static func isRightToLeft(_ language: AppLanguage) -> Bool { language == .arabic || language == .urdu }

    /// Every letter the recap may draw in a language, for the font check.
    static func sample(_ language: AppLanguage) -> String {
        guard let index = languages.firstIndex(of: language) else { return "" }
        return table.values.map { $0[index] }.joined() + "0123456789"
    }

    static let table: [String: [String]] = {
        var rows: [String: [String]] = [:]
        var repeated: [String] = []
        for line in source.split(separator: "\n") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == languages.count + 1 else { assertionFailure("Recap text row: \(line)"); continue }
            if rows[cells[0]] != nil { repeated.append(cells[0]) }
            rows[cells[0]] = Array(cells.dropFirst())
        }
        // A second row with the same key would silently replace the first.
        assert(repeated.isEmpty, "Recap text used twice: \(repeated)")
        return rows
    }()

    private static let source = """
    open|Your year in motion|你的运动之年|गतिशील रहा आपका साल|Tu año en movimiento|Votre année en mouvement|عامك في حركة|আপনার গতিময় বছর|Seu ano em movimento|Ваш год в движении|آپ کا متحرک سال|ปีแห่งการเคลื่อนไหวของคุณ|動きつづけた一年|움직임으로 채운 한 해|Dein Jahr in Bewegung|Il tuo anno in movimento
    steps|Steps|步数|कदम|Pasos|Pas|الخطوات|পদক্ষেপ|Passos|Шаги|قدم|จำนวนก้าว|歩数|걸음 수|Schritte|Passi
    average|Daily average: {n}|日均：{n}|दैनिक औसत: {n}|Media diaria: {n}|Moyenne par jour : {n}|المعدل اليومي: {n}|দৈনিক গড়: {n}|Média diária: {n}|В среднем за день: {n}|روزانہ اوسط: {n}|เฉลี่ยต่อวัน: {n}|1日平均：{n}|하루 평균: {n}|Tagesdurchschnitt: {n}|Media al giorno: {n}
    distance|Walking and running distance|步行和跑步距离|चलने और दौड़ने की दूरी|Distancia a pie y corriendo|Distance de marche et de course|مسافة المشي والجري|হাঁটা ও দৌড়ের দূরত্ব|Distância andando e correndo|Дистанция ходьбы и бега|چلنے اور دوڑنے کا فاصلہ|ระยะทางเดินและวิ่ง|歩いて走った距離|걷고 달린 거리|Geh- und Laufstrecke|Distanza a piedi e di corsa
    marathons|In marathons: {n}|相当于马拉松：{n}|मैराथन में: {n}|En maratones: {n}|En marathons : {n}|بعدد الماراثونات: {n}|ম্যারাথনের হিসাবে: {n}|Em maratonas: {n}|В марафонах: {n}|میراتھن کے حساب سے: {n}|เทียบเท่ามาราธอน: {n}|フルマラソン換算：{n}|마라톤으로 환산: {n}|In Marathons: {n}|In maratone: {n}
    energy|Active energy|活动能量|सक्रिय ऊर्जा|Energía activa|Énergie active|الطاقة النشطة|সক্রিয় শক্তি|Energia ativa|Активная энергия|فعال توانائی|พลังงานจากการเคลื่อนไหว|アクティブエネルギー|활동 에너지|Aktivitätsenergie|Energia attiva
    best|Most steps in one day|单日最多步数|एक दिन में सबसे ज़्यादा कदम|Más pasos en un día|Record de pas en un jour|أكثر خطوات في يوم واحد|এক দিনে সর্বাধিক পদক্ষেপ|Mais passos em um dia|Больше всего шагов за день|ایک دن میں سب سے زیادہ قدم|ก้าวมากที่สุดในหนึ่งวัน|一日の最多歩数|하루 최다 걸음|Meiste Schritte an einem Tag|Più passi in un giorno
    streak|Longest streak, in days|最长连续天数|सबसे लंबा सिलसिला, दिनों में|Racha más larga, en días|Plus longue série, en jours|أطول سلسلة بالأيام|দীর্ঘতম ধারা, দিনে|Maior sequência, em dias|Самая длинная серия, дней|طویل ترین سلسلہ، دنوں میں|ทำต่อเนื่องนานที่สุด (วัน)|最長連続日数|최장 연속 일수|Längste Serie, in Tagen|Serie più lunga, in giorni
    goal|Daily steps: {n} or more|每天步数：{n} 或以上|रोज़ के कदम: {n} या अधिक|Pasos al día: {n} o más|Pas par jour : {n} ou plus|الخطوات اليومية: {n} أو أكثر|দৈনিক পদক্ষেপ: {n} বা বেশি|Passos por dia: {n} ou mais|Шагов в день: {n} и больше|روزانہ قدم: {n} یا زیادہ|ก้าวต่อวัน: {n} ขึ้นไป|1日の歩数：{n}以上|하루 걸음: {n} 이상|Schritte pro Tag: {n} oder mehr|Passi al giorno: {n} o più
    rings|Days with every ring closed|圆环全部合上的天数|सभी रिंग पूरी होने के दिन|Días con todos los círculos completos|Jours avec tous les anneaux bouclés|أيام إغلاق كل الحلقات|সব রিং পূর্ণ হওয়ার দিন|Dias com todos os círculos completos|Дни, когда закрыты все кольца|تمام رنگز مکمل ہونے کے دن|วันที่ปิดวงแหวนครบ|すべてのリングを完成した日数|모든 링을 채운 날|Tage mit allen Ringen geschlossen|Giorni con tutti gli anelli chiusi
    moveRing|Days with the Move ring closed|“活动”圆环合上的天数|मूव रिंग पूरी होने के दिन|Días con el círculo Moverse completo|Jours avec l’anneau Bouger bouclé|أيام إغلاق حلقة الحركة|মুভ রিং পূর্ণ হওয়ার দিন|Dias com o círculo Movimento completo|Дни, когда закрыто кольцо «Подвижность»|حرکت رنگ مکمل ہونے کے دن|วันที่ปิดวงแหวนเคลื่อนไหว|ムーブリングを完成した日数|움직이기 링을 채운 날|Tage mit geschlossenem Bewegen-Ring|Giorni con l’anello Movimento chiuso
    move|Move|活动|मूव|Moverse|Bouger|الحركة|মুভ|Movimento|Подвижность|حرکت|เคลื่อนไหว|ムーブ|움직이기|Bewegen|Movimento
    exercise|Exercise|锻炼|व्यायाम|Ejercicio|M’entraîner|التمرين|ব্যায়াম|Exercício|Упражнения|ورزش|ออกกำลังกาย|エクササイズ|운동하기|Trainieren|Esercizio
    stand|Stand|站立|खड़े रहना|Pararse|Me lever|الوقوف|দাঁড়ানো|Ficar em pé|С подъемом|کھڑے ہونا|ยืน|スタンド|일어서기|Stehen|In piedi
    workouts|Workouts|体能训练|वर्कआउट|Entrenos|Exercices|التمارين|ওয়ার্কআউট|Treinos|Тренировки|ورک آؤٹس|การออกกำลังกาย|ワークアウト|운동|Trainings|Allenamenti
    hours|Hours in all: {n}|总小时数：{n}|कुल घंटे: {n}|Horas en total: {n}|Heures au total : {n}|مجموع الساعات: {n}|মোট ঘণ্টা: {n}|Total de horas: {n}|Всего часов: {n}|کل گھنٹے: {n}|รวมชั่วโมง: {n}|合計時間：{n}|총 시간: {n}|Stunden insgesamt: {n}|Ore in totale: {n}
    sports|Your favourite workouts|你最爱的训练|आपके पसंदीदा वर्कआउट|Tus entrenos favoritos|Vos exercices préférés|تمارينك المفضلة|আপনার প্রিয় ওয়ার্কআউট|Seus treinos favoritos|Любимые тренировки|آپ کے پسندیدہ ورک آؤٹس|การออกกำลังกายที่คุณชอบ|お気に入りのワークアウト|가장 즐긴 운동|Deine Lieblingstrainings|I tuoi allenamenti preferiti
    sleep|Hours of sleep a night|每晚睡眠小时数|हर रात नींद के घंटे|Horas de sueño por noche|Heures de sommeil par nuit|ساعات النوم في الليلة|প্রতি রাতে ঘুমের ঘণ্টা|Horas de sono por noite|Часов сна за ночь|ہر رات نیند کے گھنٹے|ชั่วโมงนอนต่อคืน|一晩の睡眠時間|하룻밤 수면 시간|Stunden Schlaf pro Nacht|Ore di sonno a notte
    nightCount|Nights recorded: {n}|已记录夜晚：{n}|दर्ज रातें: {n}|Noches registradas: {n}|Nuits enregistrées : {n}|الليالي المسجلة: {n}|নথিভুক্ত রাত: {n}|Noites registradas: {n}|Записано ночей: {n}|ریکارڈ شدہ راتیں: {n}|คืนที่บันทึกไว้: {n}|記録した夜：{n}|기록된 밤: {n}|Erfasste Nächte: {n}|Notti registrate: {n}
    heart|Resting heart rate, per minute|静息心率（每分钟）|विश्राम हृदय गति, प्रति मिनट|Pulso en reposo, por minuto|Pouls au repos, par minute|نبض الراحة في الدقيقة|বিশ্রামকালীন হৃদস্পন্দন, প্রতি মিনিটে|Pulso em repouso, por minuto|Пульс в покое, в минуту|آرام کی دھڑکن، فی منٹ|ชีพจรขณะพัก ต่อนาที|安静時心拍数（毎分）|안정 시 심박수(분당)|Ruhepuls, pro Minute|Battito a riposo, al minuto
    monthly|Average for each month|每月平均值|हर महीने का औसत|Media de cada mes|Moyenne de chaque mois|المعدل لكل شهر|প্রতি মাসের গড়|Média de cada mês|Среднее за каждый месяц|ہر مہینے کا اوسط|ค่าเฉลี่ยแต่ละเดือน|月ごとの平均|월별 평균|Durchschnitt je Monat|Media di ogni mese
    change|Compared with {year}|与 {year} 年相比|{year} की तुलना में|Comparado con {year}|Par rapport à {year}|مقارنة بعام {year}|{year} সালের তুলনায়|Comparado com {year}|По сравнению с {year}|{year} کے مقابلے میں|เทียบกับปี {year}|{year}年とくらべて|{year}년과 비교하면|Verglichen mit {year}|Rispetto al {year}
    stepsDay|Steps a day|每日步数|रोज़ के कदम|Pasos al día|Pas par jour|خطوات في اليوم|দৈনিক পদক্ষেপ|Passos por dia|Шагов в день|روزانہ قدم|ก้าวต่อวัน|1日の歩数|하루 걸음|Schritte pro Tag|Passi al giorno
    sleepNight|Sleep a night|每晚睡眠|हर रात की नींद|Sueño por noche|Sommeil par nuit|النوم في الليلة|প্রতি রাতের ঘুম|Sono por noite|Сон за ночь|ہر رات کی نیند|การนอนต่อคืน|一晩の睡眠|하룻밤 수면|Schlaf pro Nacht|Sonno a notte
    end|That was {year}|这就是 {year}|ऐसा रहा {year}|Así fue {year}|C’était {year}|هكذا كان {year}|এমনই ছিল {year}|Assim foi {year}|Таким был {year}|ایسا رہا {year}|นี่คือปี {year} ของคุณ|{year}年、おつかれさま|{year}년, 수고했어요|Das war {year}|Questo è stato il {year}
    made|Made on this device|在本设备上制作|इसी डिवाइस पर बना|Hecho en este dispositivo|Créé sur cet appareil|صُنع على هذا الجهاز|এই ডিভাইসেই তৈরি|Feito neste dispositivo|Создано на этом устройстве|اسی ڈیوائس پر بنایا گیا|สร้างบนอุปกรณ์เครื่องนี้|このデバイスで作成|이 기기에서 제작|Auf diesem Gerät erstellt|Creato su questo dispositivo
    sample|Sample data|示例数据|नमूना डेटा|Datos de ejemplo|Données d’exemple|بيانات تجريبية|নমুনা তথ্য|Dados de exemplo|Пример данных|نمونہ ڈیٹا|ข้อมูลตัวอย่าง|サンプルデータ|샘플 데이터|Beispieldaten|Dati di esempio
    effort|Exercise minutes|锻炼分钟数|व्यायाम के मिनट|Minutos de ejercicio|Minutes d’exercice|دقائق التمرين|ব্যায়ামের মিনিট|Minutos de exercício|Минуты упражнений|ورزش کے منٹ|นาทีที่ออกกำลังกาย|エクササイズの分数|운동 시간(분)|Trainingsminuten|Minuti di esercizio
    climb|Flights climbed|已爬楼层|चढ़ी गई मंज़िलें|Pisos subidos|Étages montés|الطوابق المصعودة|ওঠা তলার সংখ্যা|Lances de escada subidos|Пройдено этажей вверх|چڑھی گئی منزلیں|จำนวนชั้นที่ขึ้น|上った階数|오른 층수|Gestiegene Stockwerke|Piani saliti
    everest|Height of Everest, times: {n}|相当于珠穆朗玛峰高度的倍数：{n}|एवरेस्ट की ऊँचाई के गुना: {n}|Veces la altura del Everest: {n}|Fois la hauteur de l’Everest : {n}|عدد مرات ارتفاع إيفرست: {n}|এভারেস্টের উচ্চতার গুণ: {n}|Vezes a altura do Everest: {n}|В высотах Эвереста: {n}|ایورسٹ کی اونچائی کے گنا: {n}|เทียบความสูงเอเวอเรสต์ (เท่า): {n}|エベレストの高さの倍数：{n}|에베레스트 높이의 배수: {n}|Mal die Höhe des Everest: {n}|Volte l’altezza dell’Everest: {n}
    week|Your week in steps|你一周的步数|कदमों में आपका हफ़्ता|Tu semana en pasos|Votre semaine en pas|أسبوعك بالخطوات|পদক্ষেপে আপনার সপ্তাহ|Sua semana em passos|Ваша неделя в шагах|قدموں میں آپ کا ہفتہ|ก้าวเดินในแต่ละวันของสัปดาห์|曜日ごとの歩数|요일별 걸음 수|Deine Woche in Schritten|La tua settimana in passi
    clock|When you work out|你的训练时段|आपके वर्कआउट का समय|A qué hora entrenas|Vos heures d’exercice|أوقات تمرينك|আপনার ওয়ার্কআউটের সময়|Quando você treina|Когда вы тренируетесь|آپ کی ورزش کا وقت|ช่วงเวลาที่คุณออกกำลังกาย|ワークアウトの時間帯|운동하는 시간대|Deine Trainingszeiten|Quando ti alleni
    busiest|Most active: {n}|最活跃：{n}|सबसे सक्रिय: {n}|Más actividad: {n}|Le plus actif : {n}|الأكثر نشاطًا: {n}|সবচেয়ে সক্রিয়: {n}|Mais ativo: {n}|Больше всего активности: {n}|سب سے زیادہ سرگرم: {n}|เคลื่อนไหวมากที่สุด: {n}|最も活発：{n}|가장 활발: {n}|Am aktivsten: {n}|Più attività: {n}
    distances|Distance by sport|各项运动的距离|हर खेल की दूरी|Distancia por deporte|Distance par sport|المسافة حسب الرياضة|খেলা অনুযায়ী দূরত্ব|Distância por esporte|Дистанция по видам спорта|کھیل کے لحاظ سے فاصلہ|ระยะทางแยกตามกีฬา|スポーツ別の距離|종목별 거리|Distanz nach Sportart|Distanza per sport
    walkRun|Walking and running|步行和跑步|चलना और दौड़ना|A pie y corriendo|Marche et course|المشي والجري|হাঁটা ও দৌড়|Caminhada e corrida|Ходьба и бег|چلنا اور دوڑنا|เดินและวิ่ง|ウォーキングとランニング|걷기 및 달리기|Gehen und Laufen|Camminata e corsa
    records|Your records|你的最佳纪录|आपके रिकॉर्ड|Tus récords|Vos records|أرقامك القياسية|আপনার রেকর্ড|Seus recordes|Ваши рекорды|آپ کے ریکارڈ|สถิติที่ดีที่สุดของคุณ|自己ベスト|나의 최고 기록|Deine Rekorde|I tuoi record
    rec.long|Longest workout|最长训练|सबसे लंबा वर्कआउट|Entreno más largo|Plus long exercice|أطول تمرين|দীর্ঘতম ওয়ার্কআউট|Treino mais longo|Самая долгая тренировка|سب سے لمبی ورزش|ออกกำลังกายนานที่สุด|最長ワークアウト|가장 긴 운동|Längstes Training|Allenamento più lungo
    rec.run|Longest run|最长跑步|सबसे लंबी दौड़|Carrera más larga|Plus longue course|أطول جري|দীর্ঘতম দৌড়|Corrida mais longa|Самый длинный забег|سب سے لمبی دوڑ|วิ่งไกลที่สุด|最長ランニング|가장 긴 달리기|Längster Lauf|Corsa più lunga
    rec.ride|Longest ride|最长骑行|सबसे लंबी राइड|Ruta en bici más larga|Plus longue sortie à vélo|أطول ركوب للدراجة|দীর্ঘতম সাইকেল যাত্রা|Pedalada mais longa|Самая длинная велопоездка|سب سے لمبی سائیکل سواری|ปั่นไกลที่สุด|最長サイクリング|가장 긴 자전거 주행|Längste Radfahrt|Uscita in bici più lunga
    rec.swim|Longest swim|最长游泳|सबसे लंबी तैराकी|Nado más largo|Plus longue nage|أطول سباحة|দীর্ঘতম সাঁতার|Nado mais longo|Самый длинный заплыв|سب سے لمبی تیراکی|ว่ายไกลที่สุด|最長スイミング|가장 긴 수영|Längstes Schwimmen|Nuotata più lunga
    rec.walk|Longest walk|最长步行|सबसे लंबी सैर|Caminata más larga|Plus longue marche|أطول مشي|দীর্ঘতম হাঁটা|Caminhada mais longa|Самая длинная прогулка|سب سے لمبی چہل قدمی|เดินไกลที่สุด|最長ウォーキング|가장 긴 걷기|Längster Spaziergang|Camminata più lunga
    rec.pace|Best running pace|最快跑步配速|दौड़ की सबसे तेज़ गति|Mejor ritmo de carrera|Meilleure allure de course|أفضل وتيرة جري|দৌড়ের সেরা গতি|Melhor ritmo de corrida|Лучший темп бега|دوڑ کی بہترین رفتار|เพซวิ่งที่ดีที่สุด|最速ランニングペース|최고 달리기 페이스|Bestes Lauftempo|Miglior passo di corsa
    rec.energy|Most energy in a workout|单次训练最多能量|एक वर्कआउट में सबसे ज़्यादा ऊर्जा|Más energía en un entreno|Plus d’énergie en un exercice|أكثر طاقة في تمرين|এক ওয়ার্কআউটে সর্বাধিক শক্তি|Mais energia em um treino|Больше всего энергии за тренировку|ایک ورزش میں سب سے زیادہ توانائی|ใช้พลังงานมากที่สุดในครั้งเดียว|1回の最大エネルギー|한 번에 가장 많은 에너지|Meiste Energie in einem Training|Più energia in un allenamento
    rec.pulse|Highest workout heart rate|训练最高心率|वर्कआउट में सर्वाधिक हृदय गति|Pulso máximo al entrenar|Pouls maximal à l’exercice|أعلى نبض أثناء التمرين|ওয়ার্কআউটে সর্বোচ্চ হৃদস্পন্দন|Maior pulso no treino|Максимальный пульс на тренировке|ورزش میں سب سے تیز دھڑکن|หัวใจเต้นสูงสุดขณะออกกำลังกาย|運動中の最高心拍数|운동 중 최고 심박수|Höchster Trainingspuls|Battito massimo in allenamento
    fitness|Cardio fitness, VO₂ max|有氧适能（最大摄氧量）|कार्डियो फ़िटनेस, VO₂ max|Capacidad cardiovascular, VO₂ máx.|Capacité cardio, VO₂ max|اللياقة القلبية، VO₂ max|কার্ডিও ফিটনেস, VO₂ max|Capacidade cardiorrespiratória, VO₂ máx.|Кардиовыносливость, VO₂ max|کارڈیو فٹنس، VO₂ max|ความฟิตของหัวใจ VO₂ max|心肺機能、VO₂ max|심폐 체력, VO₂ max|Cardiofitness, VO₂ max|Capacità cardio, VO₂ max
    vitals|Your averages|你的身体平均值|आपके औसत|Tus promedios|Vos moyennes|معدلاتك|আপনার গড়|Suas médias|Ваши средние показатели|آپ کی اوسط|ค่าเฉลี่ยของร่างกายคุณ|からだの平均値|나의 평균 수치|Deine Durchschnittswerte|Le tue medie
    vit.variability|Heart rate variability|心率变异性|हृदय गति परिवर्तनशीलता|Variabilidad del pulso|Variabilité cardiaque|تباين نبض القلب|হৃদস্পন্দনের তারতম্য|Variabilidade cardíaca|Вариабельность пульса|دھڑکن کا اتار چڑھاؤ|ความแปรปรวนของหัวใจ|心拍変動|심박 변이|Herzfrequenzvariabilität|Variabilità cardiaca
    vit.walking|Walking heart rate|步行心率|चलते समय हृदय गति|Pulso al caminar|Pouls à la marche|النبض أثناء المشي|হাঁটার সময় হৃদস্পন্দন|Pulso ao caminhar|Пульс при ходьбе|چلتے وقت دھڑکن|หัวใจขณะเดิน|歩行時の心拍数|걷기 심박수|Puls beim Gehen|Battito in cammino
    vit.workout|Workout heart rate|训练心率|वर्कआउट में हृदय गति|Pulso al entrenar|Pouls à l’exercice|النبض أثناء التمرين|ওয়ার্কআউটে হৃদস্পন্দন|Pulso no treino|Пульс на тренировке|ورزش میں دھڑکن|หัวใจขณะออกกำลังกาย|運動中の心拍数|운동 심박수|Trainingspuls|Battito in allenamento
    vit.breathing|Breaths per minute|每分钟呼吸次数|प्रति मिनट साँसें|Respiraciones por minuto|Respirations par minute|الأنفاس في الدقيقة|প্রতি মিনিটে শ্বাস|Respirações por minuto|Вдохов в минуту|فی منٹ سانسیں|ลมหายใจต่อนาที|1分間の呼吸数|분당 호흡수|Atemzüge pro Minute|Respiri al minuto
    vit.oxygen|Blood oxygen|血氧|ब्लड ऑक्सीजन|Oxígeno en sangre|Oxygène sanguin|أكسجين الدم|রক্তের অক্সিজেন|Oxigênio no sangue|Кислород в крови|خون میں آکسیجن|ออกซิเจนในเลือด|血中酸素|혈중 산소|Blutsauerstoff|Ossigeno nel sangue
    daylight|Hours in daylight|日照时长（小时）|दिन की रोशनी में घंटे|Horas de luz natural|Heures à la lumière du jour|ساعات في ضوء النهار|দিনের আলোয় ঘণ্টা|Horas à luz do dia|Часов при дневном свете|دن کی روشنی میں گھنٹے|ชั่วโมงกลางแสงแดด|日光の下で過ごした時間|햇빛을 받은 시간|Stunden im Tageslicht|Ore alla luce del giorno
    mindful|Mindful minutes|正念分钟数|माइंडफ़ुल मिनट|Minutos de atención plena|Minutes de pleine conscience|دقائق اليقظة الذهنية|মননশীলতার মিনিট|Minutos de atenção plena|Минуты осознанности|ذہنی سکون کے منٹ|นาทีแห่งสติ|マインドフルネスの分数|마음챙기기 시간(분)|Achtsame Minuten|Minuti di consapevolezza
    badges|What you achieved|你的成就|आपकी उपलब्धियाँ|Lo que lograste|Vos réussites|ما أنجزته|আপনার অর্জন|O que você conquistou|Ваши достижения|آپ کی کامیابیاں|สิ่งที่คุณทำสำเร็จ|達成したこと|이뤄낸 것들|Das hast du geschafft|I tuoi traguardi
    b.bigDays|Days with 10,000 steps|万步天数|10,000 कदमों वाले दिन|Días con 10 000 pasos|Jours à 10 000 pas|أيام بلغت 10,000 خطوة|১০,০০০ পদক্ষেপের দিন|Dias com 10.000 passos|Дней с 10 000 шагов|10,000 قدموں والے دن|วันที่เดินครบ 10,000 ก้าว|1万歩を達成した日数|1만 보 달성일|Tage mit 10.000 Schritten|Giorni con 10.000 passi
    b.workoutDays|Days with a workout|有训练的天数|वर्कआउट वाले दिन|Días con entreno|Jours avec exercice|أيام فيها تمرين|ওয়ার্কআউটের দিন|Dias com treino|Дней с тренировкой|ورزش والے دن|วันที่ออกกำลังกาย|ワークアウトをした日数|운동한 날|Tage mit Training|Giorni con allenamento
    b.workoutWeeks|Weeks in a row with a workout|连续训练周数|लगातार वर्कआउट वाले हफ़्ते|Semanas seguidas con entreno|Semaines d’exercice d’affilée|أسابيع متتالية من التمرين|টানা ওয়ার্কআউটের সপ্তাহ|Semanas seguidas com treino|Недель подряд с тренировкой|مسلسل ورزش والے ہفتے|สัปดาห์ที่ออกกำลังกายติดต่อกัน|連続ワークアウト週数|연속 운동 주|Trainingswochen in Folge|Settimane di fila con allenamento
    b.moveStreak|Move ring streak, in days|“活动”圆环连续天数|मूव रिंग का सिलसिला, दिनों में|Racha del círculo Moverse, en días|Série de l’anneau Bouger, en jours|سلسلة حلقة الحركة بالأيام|মুভ রিং-এর ধারা, দিনে|Sequência do círculo Movimento, em dias|Серия кольца «Подвижность», дней|مسلسل حرکت رِنگ، دنوں میں|ปิดวงเคลื่อนไหวติดต่อกัน (วัน)|ムーブリング連続日数|움직이기 링 연속 일수|Bewegen-Ring in Folge, in Tagen|Serie dell’anello Movimento, in giorni
    sport.wheelchair|Wheelchair|轮椅运动|व्हीलचेयर|Silla de ruedas|Fauteuil roulant|الكرسي المتحرك|হুইলচেয়ার|Cadeira de rodas|На коляске|وہیل چیئر|วีลแชร์|車いす|휠체어|Rollstuhl|Sedia a rotelle
    sport.snow|Snow sports|雪上运动|बर्फ़ के खेल|Deportes de nieve|Sports de neige|رياضات الثلج|তুষার খেলা|Esportes de neve|Зимние виды спорта|برف کے کھیل|กีฬาหิมะ|スノースポーツ|스노우 스포츠|Schneesport|Sport sulla neve
    sport.skate|Skating|滑冰与轮滑|स्केटिंग|Patinaje|Patinage|التزلج|স্কেটিং|Patinação|Коньки и ролики|اسکیٹنگ|สเก็ต|スケート|스케이팅|Skaten|Pattinaggio
    sport.water|Rowing and water sports|划船与水上运动|रोइंग और जल क्रीड़ा|Remo y deportes acuáticos|Aviron et sports nautiques|التجديف والرياضات المائية|রোয়িং ও জলক্রীড়া|Remo e esportes aquáticos|Гребля и водный спорт|کشتی رانی اور آبی کھیل|พายเรือและกีฬาทางน้ำ|ローイングと水上スポーツ|로잉 및 수상 스포츠|Rudern und Wassersport|Canottaggio e sport acquatici
    sport.combat|Martial arts|搏击与武术|मार्शल आर्ट|Artes marciales|Arts martiaux|الفنون القتالية|মার্শাল আর্ট|Artes marciais|Единоборства|مارشل آرٹس|ศิลปะการต่อสู้|武道・格闘技|무술|Kampfsport|Arti marziali
    sport.golf|Golf|高尔夫|गोल्फ़|Golf|Golf|الجولف|গলফ|Golfe|Гольф|گالف|กอล์ฟ|ゴルフ|골프|Golf|Golf
    weight|Weight|体重|वज़न|Peso|Poids|الوزن|ওজন|Peso|Вес|وزن|น้ำหนัก|体重|체중|Gewicht|Peso
    weightChange|Change over the year: {n}|全年变化：{n}|साल भर में बदलाव: {n}|Cambio en el año: {n}|Évolution sur l’année : {n}|التغير خلال العام: {n}|বছরজুড়ে পরিবর্তন: {n}|Mudança no ano: {n}|Изменение за год: {n}|سال بھر میں تبدیلی: {n}|เปลี่ยนแปลงตลอดปี: {n}|1年の変化：{n}|한 해 동안의 변화: {n}|Veränderung im Jahr: {n}|Variazione nell’anno: {n}
    body|Body composition|身体成分|शरीर की संरचना|Composición corporal|Composition corporelle|تكوين الجسم|শরীরের গঠন|Composição corporal|Состав тела|جسم کی ساخت|องค์ประกอบร่างกาย|体組成|체성분|Körperzusammensetzung|Composizione corporea
    body.fat|Body fat|体脂率|शरीर की वसा|Grasa corporal|Masse grasse|دهون الجسم|শরীরের চর্বি|Gordura corporal|Жир в организме|جسمانی چربی|ไขมันในร่างกาย|体脂肪率|체지방률|Körperfett|Grasso corporeo
    body.lean|Lean body mass|去脂体重|दुबला शरीर द्रव्यमान|Masa magra|Masse maigre|كتلة الجسم الخالية من الدهون|চর্বিহীন ওজন|Massa magra|Безжировая масса тела|چربی کے بغیر وزن|มวลกายไร้ไขมัน|除脂肪体重|제지방량|Fettfreie Masse|Massa magra
    body.bmi|Body mass index|体重指数|बॉडी मास इंडेक्स|Índice de masa corporal|Indice de masse corporelle|مؤشر كتلة الجسم|বডি মাস ইনডেক্স|Índice de massa corporal|Индекс массы тела|باڈی ماس انڈیکس|ดัชนีมวลกาย|BMI|체질량 지수|Body-Mass-Index|Indice di massa corporea
    nights|Your average night|你的平均一夜|आपकी औसत रात|Tu noche promedio|Votre nuit moyenne|ليلتك في المتوسط|আপনার গড় রাত|Sua noite média|Ваша средняя ночь|آپ کی اوسط رات|ค่ำคืนโดยเฉลี่ยของคุณ|平均的な夜|나의 평균적인 밤|Deine Durchschnittsnacht|La tua notte media
    night.deep|Deep sleep|深度睡眠|गहरी नींद|Sueño profundo|Sommeil profond|النوم العميق|গভীর ঘুম|Sono profundo|Глубокий сон|گہری نیند|หลับลึก|深い睡眠|깊은 수면|Tiefschlaf|Sonno profondo
    night.rem|REM sleep|快速眼动睡眠|REM नींद|Sueño REM|Sommeil paradoxal|نوم حركة العين السريعة|REM ঘুম|Sono REM|Быстрый сон|REM نیند|หลับฝัน (REM)|レム睡眠|렘 수면|REM-Schlaf|Sonno REM
    night.core|Core sleep|核心睡眠|मुख्य नींद|Sueño esencial|Sommeil lent léger|النوم الأساسي|মূল ঘুম|Sono essencial|Основной сон|بنیادی نیند|หลับหลัก|コア睡眠|코어 수면|Kernschlaf|Sonno essenziale
    night.long|Longest night|睡得最久的一晚|सबसे लंबी नींद|Noche más larga|Nuit la plus longue|أطول ليلة نوم|দীর্ঘতম ঘুম|Noite mais longa|Самый долгий сон|سب سے لمبی نیند|คืนที่นอนนานที่สุด|最長の睡眠|가장 오래 잔 밤|Längste Nacht|Notte più lunga
    night.bed|Usual bedtime|平均入睡时间|सोने का औसत समय|Hora habitual de dormir|Heure de coucher habituelle|وقت النوم المعتاد|ঘুমের সাধারণ সময়|Hora habitual de dormir|Обычное время отхода ко сну|سونے کا عام وقت|เวลาเข้านอนโดยเฉลี่ย|平均就寝時刻|평균 취침 시각|Übliche Schlafenszeit|Ora abituale in cui dormi
    night.wake|Usual wake-up|平均起床时间|जागने का औसत समय|Hora habitual de despertar|Heure de réveil habituelle|وقت الاستيقاظ المعتاد|জাগার সাধারণ সময়|Hora habitual de acordar|Обычное время подъема|جاگنے کا عام وقت|เวลาตื่นโดยเฉลี่ย|平均起床時刻|평균 기상 시각|Übliche Aufwachzeit|Ora abituale di risveglio
    moves|How you move|你的运动方式|आप कैसे चलते हैं|Cómo te mueves|Votre façon de bouger|كيف تتحرك|আপনার চলার ধরন|Como você se move|Как вы двигаетесь|آپ کیسے حرکت کرتے ہیں|การเคลื่อนไหวของคุณ|あなたの動き|나의 움직임|So bewegst du dich|Come ti muovi
    move.walk|Walking speed|步行速度|चलने की गति|Velocidad al caminar|Vitesse de marche|سرعة المشي|হাঁটার গতি|Velocidade ao caminhar|Скорость ходьбы|چلنے کی رفتار|ความเร็วในการเดิน|歩行速度|걷기 속도|Gehtempo|Velocità di camminata
    move.step|Step length|步长|कदम की लंबाई|Longitud del paso|Longueur de pas|طول الخطوة|পদক্ষেপের দৈর্ঘ্য|Comprimento do passo|Длина шага|قدم کی لمبائی|ความยาวก้าว|歩幅|보폭|Schrittlänge|Lunghezza del passo
    move.run|Running speed|跑步速度|दौड़ने की गति|Velocidad al correr|Vitesse de course|سرعة الجري|দৌড়ের গতি|Velocidade de corrida|Скорость бега|دوڑنے کی رفتار|ความเร็วในการวิ่ง|ランニング速度|달리기 속도|Laufgeschwindigkeit|Velocità di corsa
    move.runPower|Running power|跑步功率|दौड़ने की शक्ति|Potencia al correr|Puissance de course|قوة الجري|দৌড়ের শক্তি|Potência de corrida|Мощность бега|دوڑنے کی قوت|กำลังในการวิ่ง|ランニングパワー|달리기 파워|Laufleistung|Potenza di corsa
    move.ride|Cycling speed|骑行速度|साइकिल की गति|Velocidad en bici|Vitesse à vélo|سرعة ركوب الدراجة|সাইকেলের গতি|Velocidade de ciclismo|Скорость на велосипеде|سائیکل کی رفتار|ความเร็วในการปั่น|サイクリング速度|자전거 속도|Radgeschwindigkeit|Velocità in bici
    move.ridePower|Cycling power|骑行功率|साइकिल की शक्ति|Potencia en bici|Puissance à vélo|قوة ركوب الدراجة|সাইকেলের শক্তি|Potência de ciclismo|Мощность на велосипеде|سائیکل کی قوت|กำลังในการปั่น|サイクリングパワー|자전거 파워|Radleistung|Potenza in bici
    vit.pulse|Average heart rate|平均心率|औसत हृदय गति|Pulso medio|Pouls moyen|متوسط النبض|গড় হৃদস্পন্দন|Pulso médio|Средний пульс|اوسط دھڑکن|อัตราการเต้นหัวใจเฉลี่ย|平均心拍数|평균 심박수|Durchschnittspuls|Battito medio
    vit.recovery|Heart rate recovery|心率恢复|हृदय गति की रिकवरी|Recuperación del pulso|Récupération cardiaque|تعافي النبض|হৃদস্পন্দনের পুনরুদ্ধার|Recuperação do pulso|Восстановление пульса|دھڑکن کی بحالی|การฟื้นตัวของหัวใจ|心拍数の回復|심박수 회복|Pulserholung|Recupero cardiaco
    vit.temperature|Wrist temperature|手腕温度|कलाई का तापमान|Temperatura de la muñeca|Température du poignet|درجة حرارة المعصم|কবজির তাপমাত্রা|Temperatura do pulso|Температура запястья|کلائی کا درجہ حرارت|อุณหภูมิข้อมือ|手首の温度|손목 온도|Handgelenktemperatur|Temperatura del polso
    habits|Your habits|你的习惯|आपकी आदतें|Tus hábitos|Vos habitudes|عاداتك|আপনার অভ্যাস|Seus hábitos|Ваши привычки|آپ کی عادتیں|นิสัยประจำวันของคุณ|毎日の習慣|나의 습관|Deine Gewohnheiten|Le tue abitudini
    hab.stand|Hours on your feet|站立小时数|खड़े रहने के घंटे|Horas de pie|Heures debout|ساعات الوقوف|দাঁড়িয়ে থাকার ঘণ্টা|Horas em pé|Часов на ногах|کھڑے رہنے کے گھنٹے|ชั่วโมงที่ยืน|立っていた時間|서 있던 시간|Stunden auf den Beinen|Ore in piedi
    hab.headphones|Headphone volume|耳机音量|हेडफ़ोन का वॉल्यूम|Volumen de auriculares|Volume du casque|مستوى صوت السماعات|হেডফোনের ভলিউম|Volume dos fones|Громкость наушников|ہیڈفون کی آواز|ระดับเสียงหูฟัง|ヘッドフォン音量|헤드폰 음량|Kopfhörerlautstärke|Volume delle cuffie
    hab.surroundings|Sound around you|环境音量|आसपास की आवाज़|Sonido a tu alrededor|Bruit autour de vous|الصوت من حولك|চারপাশের শব্দ|Som ao seu redor|Шум вокруг|اردگرد کی آواز|เสียงรอบตัว|周囲の音量|주변 소리|Umgebungslautstärke|Suoni intorno a te
    hab.hands|Hands washed|洗手次数|हाथ धोए|Lavados de manos|Lavages des mains|مرات غسل اليدين|হাত ধোয়া|Lavagens das mãos|Мытье рук|ہاتھ دھوئے|จำนวนครั้งที่ล้างมือ|手洗いの回数|손 씻은 횟수|Hände gewaschen|Lavaggi delle mani
    hab.teeth|Teeth brushed|刷牙次数|दाँत साफ़ किए|Cepillados de dientes|Brossages de dents|مرات تنظيف الأسنان|দাঁত মাজা|Escovações de dentes|Чистка зубов|دانت صاف کیے|จำนวนครั้งที่แปรงฟัน|歯みがきの回数|양치 횟수|Zähne geputzt|Lavaggi dei denti
    hab.strokes|Swimming strokes|划水次数|तैराकी के स्ट्रोक|Brazadas|Mouvements de nage|ضربات السباحة|সাঁতারের স্ট্রোক|Braçadas|Гребки|تیراکی کے اسٹروک|จำนวนสโตรกว่ายน้ำ|泳いだストローク数|수영 스트로크|Schwimmzüge|Bracciate
    hab.pushes|Wheelchair pushes|轮椅推动次数|व्हीलचेयर के पुश|Impulsos en silla de ruedas|Poussées en fauteuil|دفعات الكرسي المتحرك|হুইলচেয়ারের ঠেলা|Impulsos na cadeira de rodas|Толчки коляски|وہیل چیئر کے دھکے|จำนวนครั้งที่เข็นวีลแชร์|車いすのプッシュ数|휠체어 밀기 횟수|Rollstuhlstöße|Spinte in sedia a rotelle
    intake|Food and drink|饮食|खाना और पीना|Comida y bebida|Repas et boissons|الطعام والشراب|খাবার ও পানীয়|Comida e bebida|Еда и напитки|کھانا اور پینا|อาหารและเครื่องดื่ม|食事と飲み物|음식과 음료|Essen und Trinken|Cibo e bevande
    in.water|Water all year|全年饮水|साल भर का पानी|Agua en el año|Eau sur l’année|ماء العام كله|সারা বছরের পানি|Água no ano|Вода за год|سال بھر کا پانی|น้ำดื่มตลอดปี|1年間の水分|한 해 동안 마신 물|Wasser im Jahr|Acqua nell’anno
    in.food|Energy eaten a day|每日摄入能量|रोज़ खाई गई ऊर्जा|Energía ingerida al día|Énergie consommée par jour|الطاقة المتناولة يوميًا|দৈনিক গৃহীত শক্তি|Energia ingerida por dia|Энергия из еды за день|روزانہ لی گئی توانائی|พลังงานที่กินต่อวัน|1日の摂取エネルギー|하루 섭취 에너지|Aufgenommene Energie pro Tag|Energia assunta al giorno
    in.protein|Protein a day|每日蛋白质|रोज़ का प्रोटीन|Proteínas al día|Protéines par jour|البروتين يوميًا|দৈনিক প্রোটিন|Proteína por dia|Белок за день|روزانہ پروٹین|โปรตีนต่อวัน|1日のたんぱく質|하루 단백질|Eiweiß pro Tag|Proteine al giorno
    in.caffeine|Caffeine a day|每日咖啡因|रोज़ का कैफ़ीन|Cafeína al día|Caféine par jour|الكافيين يوميًا|দৈনিক ক্যাফেইন|Cafeína por dia|Кофеин за день|روزانہ کیفین|คาเฟอีนต่อวัน|1日のカフェイン|하루 카페인|Koffein pro Tag|Caffeina al giorno
    sport.walk|Walking|步行|पैदल चलना|Caminata|Marche|المشي|হাঁটা|Caminhada|Ходьба|پیدل چلنا|เดิน|ウォーキング|걷기|Gehen|Camminata
    sport.run|Running|跑步|दौड़ना|Carrera|Course|الجري|দৌড়|Corrida|Бег|دوڑنا|วิ่ง|ランニング|달리기|Laufen|Corsa
    sport.cycle|Cycling|骑行|साइकिलिंग|Ciclismo|Vélo|ركوب الدراجة|সাইক্লিং|Ciclismo|Велосипед|سائیکلنگ|ปั่นจักรยาน|サイクリング|자전거|Radfahren|Ciclismo
    sport.swim|Swimming|游泳|तैराकी|Natación|Natation|السباحة|সাঁতার|Natação|Плавание|تیراکی|ว่ายน้ำ|スイミング|수영|Schwimmen|Nuoto
    sport.hike|Hiking|徒步|हाइकिंग|Senderismo|Randonnée|المشي الجبلي|হাইকিং|Trilha|Поход|ہائیکنگ|เดินป่า|ハイキング|하이킹|Wandern|Escursionismo
    sport.strength|Strength|力量训练|स्ट्रेंथ|Fuerza|Renforcement|تمارين القوة|শক্তি প্রশিক্ষণ|Musculação|Силовая|طاقت کی ورزش|เวทเทรนนิ่ง|筋トレ|근력 운동|Krafttraining|Forza
    sport.yoga|Yoga and stretching|瑜伽与拉伸|योग और स्ट्रेचिंग|Yoga y estiramientos|Yoga et étirements|اليوغا والتمدد|যোগ ও স্ট্রেচিং|Ioga e alongamento|Йога и растяжка|یوگا اور اسٹریچنگ|โยคะและยืดเหยียด|ヨガとストレッチ|요가와 스트레칭|Yoga und Dehnen|Yoga e stretching
    sport.cardio|Cardio|有氧运动|कार्डियो|Cardio|Cardio|الكارديو|কার্ডিও|Cardio|Кардио|کارڈیو|คาร์ดิโอ|有酸素運動|유산소 운동|Cardio|Cardio
    sport.dance|Dance|舞蹈|नृत्य|Baile|Danse|الرقص|নাচ|Dança|Танцы|رقص|เต้น|ダンス|댄스|Tanzen|Danza
    sport.racket|Racket sports|球拍运动|रैकेट खेल|Deportes de raqueta|Sports de raquette|رياضات المضرب|র‍্যাকেট খেলা|Esportes de raquete|Игры с ракеткой|ریکٹ کے کھیل|กีฬาใช้แร็กเกต|ラケットスポーツ|라켓 스포츠|Schlägersport|Sport con racchetta
    sport.ball|Ball games|球类运动|गेंद वाले खेल|Deportes de pelota|Sports de balle|ألعاب الكرة|বল খেলা|Esportes com bola|Игры с мячом|گیند کے کھیل|กีฬาประเภทบอล|球技|구기 종목|Ballsport|Sport con la palla
    sport.other|Other workouts|其他训练|अन्य वर्कआउट|Otros entrenos|Autres exercices|تمارين أخرى|অন্যান্য ওয়ার্কআউট|Outros treinos|Другие тренировки|دیگر ورک آؤٹس|อื่น ๆ|その他|기타 운동|Andere Trainings|Altri allenamenti
    ui.title|Yearly Recap|年度回顾|सालाना झलक|Resumen del año|Bilan de l’année|ملخص العام|বছরের সারসংক্ষেপ|Resumo do ano|Итоги года|سالانہ جھلک|สรุปทั้งปี|一年のまとめ|연간 요약|Jahresrückblick|Riepilogo dell’anno
    ui.lead|Turn your year in Apple Health into a video|把你在“健康”中的一年变成视频|Apple Health के साल को वीडियो बनाएँ|Convierte tu año en Salud en un video|Transformez votre année dans Santé en vidéo|حوّل عامك في تطبيق صحتي إلى فيديو|Apple Health-এর বছরকে ভিডিওতে রূপ দিন|Transforme seu ano no app Saúde em vídeo|Превратите год из «Здоровья» в видео|Apple Health کے سال کو ویڈیو بنائیں|เปลี่ยนทั้งปีในแอปสุขภาพเป็นวิดีโอ|ヘルスケアの一年を動画に|건강 앱의 한 해를 동영상으로|Mach aus deinem Jahr in Health ein Video|Trasforma il tuo anno in Salute in un video
    ui.askTitle|Your year in Apple Health|你在“健康”中的一年|Apple Health में आपका साल|Tu año en Salud|Votre année dans Santé|عامك في تطبيق صحتي|Apple Health-এ আপনার বছর|Seu ano no app Saúde|Ваш год в «Здоровье»|Apple Health میں آپ کا سال|หนึ่งปีของคุณในแอปสุขภาพ|ヘルスケアで見る一年|건강 앱에 담긴 한 해|Dein Jahr in Health|Il tuo anno in Salute
    ui.askNote|The recap reads the Health data you allow, such as activity, workouts, sleep, heart, weight and nutrition. The video is made on this device and nothing is uploaded.|回顾会读取你允许的“健康”数据，例如活动、体能训练、睡眠、心脏、体重和营养。视频在本设备上制作，不会上传任何内容。|यह झलक Health का वही डेटा पढ़ती है जिसकी आप अनुमति देते हैं, जैसे गतिविधि, वर्कआउट, नींद, हृदय, वज़न और पोषण। वीडियो इसी डिवाइस पर बनता है और कुछ भी अपलोड नहीं होता।|El resumen lee los datos de Salud que permitas, como actividad, entrenos, sueño, corazón, peso y nutrición. El video se crea en este dispositivo y no se sube nada.|Le bilan lit les données de Santé que vous autorisez : activité, exercice, sommeil, cœur, poids et nutrition, par exemple. La vidéo est créée sur cet appareil et rien n’est envoyé.|يقرأ الملخص بيانات تطبيق صحتي التي تسمح بها، مثل النشاط والتمارين والنوم والقلب والوزن والتغذية. يُصنع الفيديو على هذا الجهاز ولا يُرفع أي شيء.|এই সারসংক্ষেপ Health-এর সেই তথ্যই পড়ে যার অনুমতি আপনি দেন, যেমন অ্যাক্টিভিটি, ওয়ার্কআউট, ঘুম, হৃদয়, ওজন ও পুষ্টি। ভিডিও এই ডিভাইসেই তৈরি হয় এবং কিছুই আপলোড হয় না।|O resumo lê os dados do app Saúde que você permitir, como atividade, treinos, sono, coração, peso e nutrição. O vídeo é feito neste dispositivo e nada é enviado.|Итоги используют данные «Здоровья», которые вы разрешите: активность, тренировки, сон, сердце, вес, питание. Видео создается на этом устройстве, ничего не отправляется.|یہ جھلک Health کا وہی ڈیٹا پڑھتی ہے جس کی آپ اجازت دیں، جیسے سرگرمی، ورزش، نیند، دل، وزن اور غذائیت۔ ویڈیو اسی ڈیوائس پر بنتی ہے اور کچھ بھی اپ لوڈ نہیں ہوتا۔|สรุปนี้อ่านข้อมูลสุขภาพที่คุณอนุญาต เช่น กิจกรรม การออกกำลังกาย การนอน หัวใจ น้ำหนัก และโภชนาการ วิดีโอสร้างบนอุปกรณ์นี้และไม่มีการอัปโหลดใด ๆ|アクティビティ、ワークアウト、睡眠、心臓、体重、栄養など、許可されたヘルスケアデータを読み取ります。動画はこのデバイス上で作成され、何もアップロードされません。|활동, 운동, 수면, 심장, 체중, 영양 등 허용한 건강 데이터를 읽습니다. 동영상은 이 기기에서 만들어지며 아무것도 업로드되지 않습니다.|Der Rückblick liest die Health-Daten, die du erlaubst, etwa Aktivität, Trainings, Schlaf, Herz, Gewicht und Ernährung. Das Video entsteht auf diesem Gerät, nichts wird hochgeladen.|Il riepilogo legge i dati di Salute che consenti, come attività, allenamenti, sonno, cuore, peso e nutrizione. Il video viene creato su questo dispositivo e non viene caricato nulla.
    ui.continue|Continue|继续|जारी रखें|Continuar|Continuer|متابعة|চালিয়ে যান|Continuar|Продолжить|جاری رکھیں|ดำเนินการต่อ|続ける|계속|Weiter|Continua
    ui.loading|Reading your year|正在读取你的一年|आपका साल पढ़ा जा रहा है|Leyendo tu año|Lecture de votre année|جارٍ قراءة عامك|আপনার বছর পড়া হচ্ছে|Lendo seu ano|Читаем ваш год|آپ کا سال پڑھا جا رہا ہے|กำลังอ่านข้อมูลทั้งปี|一年を読み込み中|한 해를 읽는 중|Dein Jahr wird gelesen|Lettura del tuo anno
    ui.empty|Nothing to show for {year}|{year} 年没有可显示的内容|{year} के लिए दिखाने को कुछ नहीं|Nada que mostrar de {year}|Rien à afficher pour {year}|لا شيء لعرضه لعام {year}|{year} সালের জন্য দেখানোর কিছু নেই|Nada para mostrar em {year}|Нет данных за {year}|{year} کے لیے دکھانے کو کچھ نہیں|ไม่มีข้อมูลของปี {year}|{year}年のデータがありません|{year}년 데이터가 없습니다|Nichts für {year} vorhanden|Niente da mostrare per il {year}
    ui.emptyNote|Health has no data for this year on this device, or access is off. Check Settings, Health, Data Access.|此设备的“健康”中没有这一年的数据，或访问权限已关闭。请查看“设置”>“健康”>“数据访问”。|इस डिवाइस के Health में इस साल का डेटा नहीं है, या ऐक्सेस बंद है। सेटिंग्स में Health देखें।|Salud no tiene datos de este año en este dispositivo o el acceso está desactivado. Revisa Ajustes, Salud.|Santé n’a pas de données pour cette année sur cet appareil, ou l’accès est désactivé. Vérifiez Réglages, Santé.|لا توجد بيانات لهذا العام في تطبيق صحتي على هذا الجهاز، أو أن الوصول متوقف. راجع الإعدادات ثم صحتي.|এই ডিভাইসের Health-এ এ বছরের তথ্য নেই, অথবা অ্যাক্সেস বন্ধ। সেটিংসে Health দেখুন।|O app Saúde não tem dados deste ano neste dispositivo ou o acesso está desativado. Veja Ajustes, Saúde.|В «Здоровье» на этом устройстве нет данных за год, или доступ выключен. Проверьте Настройки, Здоровье.|اس ڈیوائس کے Health میں اس سال کا ڈیٹا نہیں، یا رسائی بند ہے۔ سیٹنگز میں Health دیکھیں۔|แอปสุขภาพในเครื่องนี้ไม่มีข้อมูลของปีนี้ หรือปิดการเข้าถึงอยู่ ตรวจสอบที่ การตั้งค่า > สุขภาพ|このデバイスのヘルスケアにこの年のデータがないか、アクセスがオフです。「設定」の「ヘルスケア」を確認してください。|이 기기의 건강 앱에 올해 데이터가 없거나 접근이 꺼져 있습니다. 설정의 건강을 확인하세요.|Health hat auf diesem Gerät keine Daten für dieses Jahr, oder der Zugriff ist aus. Siehe Einstellungen, Health.|Salute non ha dati per quest’anno su questo dispositivo, oppure l’accesso è disattivato. Controlla Impostazioni, Salute.
    ui.limited|Health shares only the days since {date} with this app. To include the whole year, allow all recorded data in Settings, Health.|“健康”只与本 App 共享 {date} 以来的数据。要包含全年，请在“设置”>“健康”中允许所有已记录的数据。|Health इस ऐप के साथ केवल {date} से अब तक का डेटा शेयर करता है। पूरे साल के लिए सेटिंग्स में Health खोलकर रिकॉर्ड किए गए सारे डेटा की अनुमति दें।|Salud solo comparte con esta app los datos desde el {date}. Para incluir todo el año, permite todos los datos registrados en Ajustes, Salud.|Santé ne partage avec cette app que les données depuis le {date}. Pour toute l’année, autorisez toutes les données enregistrées dans Réglages, Santé.|يشارك تطبيق صحتي مع هذا التطبيق البيانات منذ {date} فقط. لتضمين العام كله، اسمح بكل البيانات المسجلة من الإعدادات ثم صحتي.|Health এই অ্যাপের সঙ্গে শুধু {date} থেকে তথ্য শেয়ার করে। পুরো বছরের জন্য সেটিংসে Health খুলে রেকর্ড করা সব তথ্যের অনুমতি দিন।|O app Saúde compartilha com este app somente os dados desde {date}. Para incluir o ano todo, permita todos os dados registrados em Ajustes, Saúde.|«Здоровье» передаёт этому приложению данные только с {date} Чтобы охватить весь год, разрешите доступ ко всем записанным данным: Настройки, Здоровье.|Health اس ایپ کے ساتھ صرف {date} سے اب تک کا ڈیٹا شیئر کرتا ہے۔ پورے سال کے لیے سیٹنگز میں Health کھول کر تمام ریکارڈ شدہ ڈیٹا کی اجازت دیں۔|แอปสุขภาพแชร์ข้อมูลกับแอปนี้ตั้งแต่ {date} เท่านั้น หากต้องการทั้งปี ให้อนุญาตข้อมูลที่บันทึกไว้ทั้งหมดที่ การตั้งค่า > สุขภาพ|ヘルスケアがこのアプリと共有しているのは{date}以降のデータだけです。1年分を含めるには、「設定」の「ヘルスケア」で記録済みのすべてのデータを許可してください。|건강 앱이 {date} 이후의 데이터만 이 앱과 공유합니다. 한 해 전체를 포함하려면 설정의 건강에서 기록된 모든 데이터를 허용하세요.|Health teilt mit dieser App nur Daten ab dem {date}. Für das ganze Jahr erlaube alle aufgezeichneten Daten unter Einstellungen, Health.|Salute condivide con questa app solo i dati dal {date}. Per includere tutto l’anno, consenti tutti i dati registrati in Impostazioni, Salute.
    ui.unavailable|Apple Health is not available on this device|此设备不支持“健康”|इस डिवाइस पर Apple Health उपलब्ध नहीं है|Salud no está disponible en este dispositivo|Santé n’est pas disponible sur cet appareil|تطبيق صحتي غير متاح على هذا الجهاز|এই ডিভাইসে Apple Health নেই|O app Saúde não está disponível neste dispositivo|«Здоровье» недоступно на этом устройстве|اس ڈیوائس پر Apple Health دستیاب نہیں|เครื่องนี้ใช้แอปสุขภาพไม่ได้|このデバイスではヘルスケアを使えません|이 기기에서는 건강 앱을 사용할 수 없습니다|Health ist auf diesem Gerät nicht verfügbar|Salute non è disponibile su questo dispositivo
    ui.sample|Watch a sample|观看示例|नमूना देखें|Ver un ejemplo|Voir un exemple|شاهد مثالاً|নমুনা দেখুন|Ver um exemplo|Посмотреть пример|نمونہ دیکھیں|ดูตัวอย่าง|サンプルを見る|샘플 보기|Beispiel ansehen|Guarda un esempio
    ui.retry|Try again|重试|फिर कोशिश करें|Reintentar|Réessayer|إعادة المحاولة|আবার চেষ্টা করুন|Tentar de novo|Повторить|دوبارہ کوشش کریں|ลองอีกครั้ง|再試行|다시 시도|Erneut versuchen|Riprova
    ui.year|Year|年份|साल|Año|Année|السنة|বছর|Ano|Год|سال|ปี|年|연도|Jahr|Anno
    ui.style|Style|风格|स्टाइल|Estilo|Style|النمط|স্টাইল|Estilo|Стиль|انداز|สไตล์|スタイル|스타일|Stil|Stile
    ui.colours|Colours|颜色|रंग|Colores|Couleurs|الألوان|রং|Cores|Цвета|رنگ|สี|カラー|색상|Farben|Colori
    ui.font|Font|字体|फ़ॉन्ट|Tipografía|Police|الخط|ফন্ট|Fonte|Шрифт|فونٹ|แบบอักษร|フォント|서체|Schrift|Font
    ui.language|Language|语言|भाषा|Idioma|Langue|اللغة|ভাষা|Idioma|Язык|زبان|ภาษา|言語|언어|Sprache|Lingua
    ui.shape|Shape|画面比例|आकार|Formato|Format|الأبعاد|আকার|Formato|Формат|شکل|สัดส่วนภาพ|画面の形|화면 비율|Format|Formato
    ui.scenes|Scenes|场景|दृश्य|Escenas|Scènes|المشاهد|দৃশ্য|Cenas|Сцены|مناظر|ฉาก|シーン|장면|Szenen|Scene
    ui.hide|Hide numbers|隐藏数字|संख्याएँ छिपाएँ|Ocultar números|Masquer les nombres|إخفاء الأرقام|সংখ্যা লুকান|Ocultar números|Скрыть числа|اعداد چھپائیں|ซ่อนตัวเลข|数字を隠す|숫자 숨기기|Zahlen ausblenden|Nascondi i numeri
    ui.make|Make video|制作视频|वीडियो बनाएँ|Crear video|Créer la vidéo|إنشاء الفيديو|ভিডিও তৈরি করুন|Criar vídeo|Создать видео|ویڈیو بنائیں|สร้างวิดีโอ|動画を作成|동영상 만들기|Video erstellen|Crea video
    ui.making|Making your video|正在制作视频|वीडियो बन रहा है|Creando tu video|Création de la vidéo|جارٍ إنشاء الفيديو|ভিডিও তৈরি হচ্ছে|Criando seu vídeo|Создаем видео|ویڈیو بن رہی ہے|กำลังสร้างวิดีโอ|動画を作成中|동영상을 만드는 중|Video wird erstellt|Creazione del video
    ui.cancel|Cancel|取消|रद्द करें|Cancelar|Annuler|إلغاء|বাতিল|Cancelar|Отменить|منسوخ کریں|ยกเลิก|キャンセル|취소|Abbrechen|Annulla
    ui.save|Save to Photos|存储到“照片”|Photos में सहेजें|Guardar en Fotos|Enregistrer dans Photos|حفظ في الصور|Photos-এ সংরক্ষণ করুন|Salvar no Fotos|Сохранить в Фото|تصاویر میں محفوظ کریں|บันทึกลงแอปรูปภาพ|写真に保存|사진에 저장|In Fotos sichern|Salva in Foto
    ui.saved|Saved to Photos|已存储到“照片”|Photos में सहेजा गया|Guardado en Fotos|Enregistré dans Photos|حُفظ في الصور|Photos-এ সংরক্ষিত|Salvo no Fotos|Сохранено в Фото|تصاویر میں محفوظ ہو گیا|บันทึกแล้ว|写真に保存しました|사진에 저장됨|In Fotos gesichert|Salvato in Foto
    ui.share|Share|分享|शेयर करें|Compartir|Partager|مشاركة|শেয়ার করুন|Compartilhar|Поделиться|شیئر کریں|แชร์|共有|공유|Teilen|Condividi
    ui.failed|The video could not be made|无法制作视频|वीडियो नहीं बन सका|No se pudo crear el video|La vidéo n’a pas pu être créée|تعذر إنشاء الفيديو|ভিডিও তৈরি করা যায়নি|Não foi possível criar o vídeo|Не удалось создать видео|ویڈیو نہیں بن سکی|สร้างวิดีโอไม่สำเร็จ|動画を作成できませんでした|동영상을 만들 수 없습니다|Das Video konnte nicht erstellt werden|Impossibile creare il video
    ui.saveFailed|The video could not be saved. Check Photos access in Settings.|无法存储视频。请在“设置”中检查照片权限。|वीडियो सहेजा नहीं जा सका। सेटिंग्स में Photos ऐक्सेस देखें।|No se pudo guardar el video. Revisa el acceso a Fotos en Ajustes.|La vidéo n’a pas pu être enregistrée. Vérifiez l’accès à Photos dans Réglages.|تعذر حفظ الفيديو. تحقق من إذن الصور في الإعدادات.|ভিডিও সংরক্ষণ করা যায়নি। সেটিংসে Photos অ্যাক্সেস দেখুন।|Não foi possível salvar o vídeo. Veja o acesso ao Fotos em Ajustes.|Не удалось сохранить видео. Проверьте доступ к Фото в Настройках.|ویڈیو محفوظ نہیں ہو سکی۔ سیٹنگز میں تصاویر کی رسائی دیکھیں۔|บันทึกวิดีโอไม่สำเร็จ ตรวจสอบสิทธิ์รูปภาพในการตั้งค่า|動画を保存できませんでした。「設定」で写真へのアクセスを確認してください。|동영상을 저장할 수 없습니다. 설정에서 사진 접근을 확인하세요.|Das Video konnte nicht gesichert werden. Prüfe den Fotozugriff in den Einstellungen.|Impossibile salvare il video. Controlla l’accesso a Foto in Impostazioni.
    ui.private|Your recap stays on this device until you save or share it.|在你存储或分享之前，回顾只保留在本设备上。|सहेजने या शेयर करने तक आपकी झलक इसी डिवाइस पर रहती है।|Tu resumen se queda en este dispositivo hasta que lo guardes o compartas.|Votre bilan reste sur cet appareil tant que vous ne l’enregistrez ou ne le partagez pas.|يبقى ملخصك على هذا الجهاز حتى تحفظه أو تشاركه.|সংরক্ষণ বা শেয়ার না করা পর্যন্ত সারসংক্ষেপ এই ডিভাইসেই থাকে।|Seu resumo fica neste dispositivo até você salvar ou compartilhar.|Итоги остаются на этом устройстве, пока вы их не сохраните или не отправите.|محفوظ یا شیئر کرنے تک آپ کی جھلک اسی ڈیوائس پر رہتی ہے۔|สรุปนี้อยู่ในเครื่องจนกว่าคุณจะบันทึกหรือแชร์|保存または共有するまで、まとめはこのデバイス内にとどまります。|저장하거나 공유하기 전까지 요약은 이 기기에만 있습니다.|Dein Rückblick bleibt auf diesem Gerät, bis du ihn sicherst oder teilst.|Il riepilogo resta su questo dispositivo finché non lo salvi o condividi.
    ui.play|Play|播放|चलाएँ|Reproducir|Lire|تشغيل|চালান|Reproduzir|Воспроизвести|چلائیں|เล่น|再生|재생|Abspielen|Riproduci
    ui.pause|Pause|暂停|रोकें|Pausar|Pause|إيقاف مؤقت|থামান|Pausar|Пауза|روکیں|หยุดชั่วคราว|一時停止|일시 정지|Pause|Pausa
    ui.found|Found in Apple Health|在“健康”中找到的数据|Apple Health में मिला|Encontrado en Salud|Trouvé dans Santé|الموجود في تطبيق صحتي|Apple Health-এ পাওয়া গেছে|Encontrado no app Saúde|Найдено в «Здоровье»|Apple Health میں ملا|ข้อมูลที่พบในแอปสุขภาพ|ヘルスケアで見つかったデータ|건강 앱에서 찾은 데이터|In Health gefunden|Trovato in Salute
    ui.days|Days: {n}|天数：{n}|दिन: {n}|Días: {n}|Jours : {n}|الأيام: {n}|দিন: {n}|Dias: {n}|Дней: {n}|دن: {n}|วัน: {n}|日数：{n}|일수: {n}|Tage: {n}|Giorni: {n}
    ui.readAgain|Read Health again|重新读取“健康”|Health को फिर से पढ़ें|Volver a leer Salud|Relire Santé|قراءة بيانات صحتي مجددًا|Health আবার পড়ুন|Ler o app Saúde novamente|Прочитать «Здоровье» снова|Health دوبارہ پڑھیں|อ่านข้อมูลสุขภาพอีกครั้ง|ヘルスケアを再読み込み|건강 데이터 다시 읽기|Health erneut lesen|Rileggi Salute
    ui.foundNote|Something missing? Check that your watch’s app saves to Health, and allow every type in Settings, Health, Data Access. Older days can take a while to arrive: open that app, then come back.|缺少数据？请确认手表的 App 会存储到“健康”，并在“设置”>“健康”>“数据访问”中允许所有类型。较早的数据可能需要一段时间才会同步：打开该 App，然后返回此处。|कुछ कम है? देखें कि आपकी घड़ी का ऐप Health में सहेजता है, और सेटिंग्स > Health > डेटा ऐक्सेस में हर प्रकार की अनुमति दें। पुराने दिन आने में समय लग सकता है: वह ऐप खोलें, फिर यहाँ लौटें।|¿Falta algo? Comprueba que la app de tu reloj guarde en Salud y permite todos los tipos en Ajustes, Salud, Acceso a datos. Los días anteriores pueden tardar en llegar: abre esa app y vuelve aquí.|Il manque des données ? Vérifiez que l’app de votre montre enregistre dans Santé et autorisez tous les types dans Réglages, Santé, Accès aux données. Les jours plus anciens peuvent mettre du temps à arriver : ouvrez cette app, puis revenez ici.|هل ينقص شيء؟ تأكد أن تطبيق ساعتك يحفظ في تطبيق صحتي، واسمح بكل الأنواع في الإعدادات ثم صحتي ثم الوصول إلى البيانات. قد يستغرق وصول الأيام الأقدم بعض الوقت: افتح ذلك التطبيق ثم عد إلى هنا.|কিছু বাদ পড়েছে? আপনার ঘড়ির অ্যাপ Health-এ সংরক্ষণ করে কি না দেখুন এবং সেটিংস > Health > ডেটা অ্যাক্সেসে সব ধরনের অনুমতি দিন। পুরোনো দিনের তথ্য আসতে সময় লাগতে পারে: সেই অ্যাপটি খুলুন, তারপর এখানে ফিরে আসুন।|Falta algo? Veja se o app do seu relógio salva no Saúde e permita todos os tipos em Ajustes, Saúde, Acesso aos Dados. Os dias mais antigos podem demorar a chegar: abra esse app e volte aqui.|Чего-то не хватает? Проверьте, что приложение часов сохраняет данные в «Здоровье», и разрешите все типы в «Настройки» > «Здоровье» > «Доступ к данным». Более ранние дни могут появиться не сразу: откройте это приложение и вернитесь сюда.|کچھ کم ہے؟ دیکھیں کہ آپ کی گھڑی کی ایپ Health میں محفوظ کرتی ہے، اور سیٹنگز، Health، ڈیٹا تک رسائی میں ہر قسم کی اجازت دیں۔ پرانے دنوں کا ڈیٹا آنے میں وقت لگ سکتا ہے: وہ ایپ کھولیں، پھر یہاں واپس آئیں۔|ข้อมูลไม่ครบใช่ไหม ตรวจสอบว่าแอปของนาฬิกาบันทึกลงแอปสุขภาพ และอนุญาตทุกประเภทในการตั้งค่า > สุขภาพ > การเข้าถึงข้อมูล ข้อมูลวันเก่า ๆ อาจใช้เวลาสักพักกว่าจะมาถึง: เปิดแอปนั้นไว้ แล้วกลับมาที่นี่|足りないデータがありますか？ウォッチのアプリがヘルスケアに保存しているか確認し、設定の「ヘルスケア」の「データアクセス」ですべての種類を許可してください。過去の日のデータは届くまで時間がかかることがあります。そのアプリを開いてから、ここに戻ってください。|빠진 데이터가 있나요? 시계 앱이 건강 앱에 저장하는지 확인하고, 설정 > 건강 > 데이터 접근에서 모든 유형을 허용하세요. 이전 날짜의 데이터는 도착하는 데 시간이 걸릴 수 있습니다. 해당 앱을 연 다음 여기로 돌아오세요.|Fehlt etwas? Prüfe, ob die App deiner Uhr in Health sichert, und erlaube alle Arten unter Einstellungen, Health, Datenzugriff. Ältere Tage kommen oft erst nach und nach an: Öffne diese App und komm dann hierher zurück.|Manca qualcosa? Controlla che l’app del tuo orologio salvi in Salute e consenti tutti i tipi in Impostazioni, Salute, Accesso ai dati. I giorni più vecchi possono richiedere tempo: apri quell’app, poi torna qui.
    """
}

/// Workout kinds as the recap names them: close relatives share one name.
enum RecapSport: String, CaseIterable, Sendable {
    case walk, run, cycle, swim, hike, strength, yoga, cardio, dance, racket, ball, wheelchair, snow, skate, water, combat, golf, other

    init(activity: UInt) {
        switch HKWorkoutActivityType(rawValue: activity) {
        case .walking: self = .walk
        case .running, .trackAndField: self = .run
        case .cycling, .handCycling: self = .cycle
        case .swimming, .waterFitness, .waterPolo: self = .swim
        case .hiking, .climbing: self = .hike
        case .functionalStrengthTraining, .traditionalStrengthTraining, .coreTraining: self = .strength
        case .yoga, .pilates, .flexibility, .mindAndBody, .taiChi, .barre, .cooldown, .preparationAndRecovery: self = .yoga
        case .highIntensityIntervalTraining, .elliptical, .stairClimbing, .stairs, .stepTraining, .mixedCardio, .jumpRope, .crossTraining: self = .cardio
        case .cardioDance, .socialDance, .danceInspiredTraining: self = .dance
        case .tennis, .tableTennis, .badminton, .squash, .racquetball, .pickleball: self = .racket
        case .soccer, .basketball, .volleyball, .baseball, .americanFootball, .australianFootball, .rugby, .handball, .softball: self = .ball
        case .wheelchairWalkPace, .wheelchairRunPace: self = .wheelchair
        case .downhillSkiing, .crossCountrySkiing, .snowboarding, .snowSports: self = .snow
        case .skatingSports: self = .skate
        case .rowing, .paddleSports, .surfingSports, .sailing, .waterSports, .underwaterDiving: self = .water
        case .boxing, .kickboxing, .martialArts, .wrestling, .fencing: self = .combat
        case .golf: self = .golf
        default: self = .other
        }
    }

    var symbol: String {
        switch self {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "figure.outdoor.cycle"
        case .swim: return "figure.pool.swim"
        case .hike: return "figure.hiking"
        case .strength: return "figure.strengthtraining.traditional"
        case .yoga: return "figure.yoga"
        case .cardio: return "figure.highintensity.intervaltraining"
        case .dance: return "figure.dance"
        case .racket: return "figure.tennis"
        case .ball: return "figure.basketball"
        case .wheelchair: return "figure.roll"
        case .snow: return "figure.skiing.downhill"
        case .skate: return "figure.skating"
        case .water: return "figure.surfing"
        case .combat: return "figure.martial.arts"
        case .golf: return "figure.golf"
        case .other: return "figure.mixed.cardio"
        }
    }
}

extension RecapStory {
    var sports: [(sport: RecapSport, count: Int)] {
        Dictionary(grouping: activities) { RecapSport(activity: $0.activity) }
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.count }) }
            .sorted { ($0.1, $1.0.rawValue) > ($1.1, $0.0.rawValue) }
    }
}
