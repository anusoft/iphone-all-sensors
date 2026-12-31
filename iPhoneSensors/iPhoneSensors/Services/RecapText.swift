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
        for line in source.split(separator: "\n") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == languages.count + 1 else { assertionFailure("Recap text row: \(line)"); continue }
            rows[cells[0]] = Array(cells.dropFirst())
        }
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
    nights|Nights recorded: {n}|已记录夜晚：{n}|दर्ज रातें: {n}|Noches registradas: {n}|Nuits enregistrées : {n}|الليالي المسجلة: {n}|নথিভুক্ত রাত: {n}|Noites registradas: {n}|Записано ночей: {n}|ریکارڈ شدہ راتیں: {n}|คืนที่บันทึกไว้: {n}|記録した夜：{n}|기록된 밤: {n}|Erfasste Nächte: {n}|Notti registrate: {n}
    heart|Resting heart rate, per minute|静息心率（每分钟）|विश्राम हृदय गति, प्रति मिनट|Pulso en reposo, por minuto|Pouls au repos, par minute|نبض الراحة في الدقيقة|বিশ্রামকালীন হৃদস্পন্দন, প্রতি মিনিটে|Pulso em repouso, por minuto|Пульс в покое, в минуту|آرام کی دھڑکن، فی منٹ|ชีพจรขณะพัก ต่อนาที|安静時心拍数（毎分）|안정 시 심박수(분당)|Ruhepuls, pro Minute|Battito a riposo, al minuto
    monthly|Average for each month|每月平均值|हर महीने का औसत|Media de cada mes|Moyenne de chaque mois|المعدل لكل شهر|প্রতি মাসের গড়|Média de cada mês|Среднее за каждый месяц|ہر مہینے کا اوسط|ค่าเฉลี่ยแต่ละเดือน|月ごとの平均|월별 평균|Durchschnitt je Monat|Media di ogni mese
    change|Compared with {year}|与 {year} 年相比|{year} की तुलना में|Comparado con {year}|Par rapport à {year}|مقارنة بعام {year}|{year} সালের তুলনায়|Comparado com {year}|По сравнению с {year}|{year} کے مقابلے میں|เทียบกับปี {year}|{year}年とくらべて|{year}년과 비교하면|Verglichen mit {year}|Rispetto al {year}
    stepsDay|Steps a day|每日步数|रोज़ के कदम|Pasos al día|Pas par jour|خطوات في اليوم|দৈনিক পদক্ষেপ|Passos por dia|Шагов в день|روزانہ قدم|ก้าวต่อวัน|1日の歩数|하루 걸음|Schritte pro Tag|Passi al giorno
    sleepNight|Sleep a night|每晚睡眠|हर रात की नींद|Sueño por noche|Sommeil par nuit|النوم في الليلة|প্রতি রাতের ঘুম|Sono por noite|Сон за ночь|ہر رات کی نیند|การนอนต่อคืน|一晩の睡眠|하룻밤 수면|Schlaf pro Nacht|Sonno a notte
    end|That was {year}|这就是 {year}|ऐसा रहा {year}|Así fue {year}|C’était {year}|هكذا كان {year}|এমনই ছিল {year}|Assim foi {year}|Таким был {year}|ایسا رہا {year}|นี่คือปี {year} ของคุณ|{year}年、おつかれさま|{year}년, 수고했어요|Das war {year}|Questo è stato il {year}
    made|Made on this device|在本设备上制作|इसी डिवाइस पर बना|Hecho en este dispositivo|Créé sur cet appareil|صُنع على هذا الجهاز|এই ডিভাইসেই তৈরি|Feito neste dispositivo|Создано на этом устройстве|اسی ڈیوائس پر بنایا گیا|สร้างบนอุปกรณ์เครื่องนี้|このデバイスで作成|이 기기에서 제작|Auf diesem Gerät erstellt|Creato su questo dispositivo
    sample|Sample data|示例数据|नमूना डेटा|Datos de ejemplo|Données d’exemple|بيانات تجريبية|নমুনা তথ্য|Dados de exemplo|Пример данных|نمونہ ڈیٹا|ข้อมูลตัวอย่าง|サンプルデータ|샘플 데이터|Beispieldaten|Dati di esempio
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
    ui.askNote|The recap reads steps, distance, energy, workouts, rings, sleep and resting heart rate. The video is made on this device and nothing is uploaded.|回顾会读取步数、距离、能量、体能训练、圆环、睡眠和静息心率。视频在本设备上制作，不会上传任何内容。|यह झलक कदम, दूरी, ऊर्जा, वर्कआउट, रिंग, नींद और विश्राम हृदय गति पढ़ती है। वीडियो इसी डिवाइस पर बनता है और कुछ भी अपलोड नहीं होता।|El resumen lee pasos, distancia, energía, entrenos, círculos, sueño y pulso en reposo. El video se crea en este dispositivo y no se sube nada.|Le bilan lit les pas, la distance, l’énergie, les exercices, les anneaux, le sommeil et le pouls au repos. La vidéo est créée sur cet appareil et rien n’est envoyé.|يقرأ الملخص الخطوات والمسافة والطاقة والتمارين والحلقات والنوم ونبض الراحة. يُصنع الفيديو على هذا الجهاز ولا يُرفع أي شيء.|সারসংক্ষেপটি পদক্ষেপ, দূরত্ব, শক্তি, ওয়ার্কআউট, রিং, ঘুম ও বিশ্রামকালীন হৃদস্পন্দন পড়ে। ভিডিও এই ডিভাইসেই তৈরি হয়, কিছুই আপলোড হয় না।|O resumo lê passos, distância, energia, treinos, círculos, sono e pulso em repouso. O vídeo é feito neste dispositivo e nada é enviado.|Итоги используют шаги, дистанцию, энергию, тренировки, кольца, сон и пульс в покое. Видео создается на этом устройстве, ничего не отправляется.|یہ جھلک قدم، فاصلہ، توانائی، ورک آؤٹس، رنگز، نیند اور آرام کی دھڑکن پڑھتی ہے۔ ویڈیو اسی ڈیوائس پر بنتی ہے اور کچھ اپ لوڈ نہیں ہوتا۔|สรุปนี้อ่านจำนวนก้าว ระยะทาง พลังงาน การออกกำลังกาย วงแหวน การนอน และชีพจรขณะพัก วิดีโอสร้างบนเครื่องนี้และไม่มีการอัปโหลดใด ๆ|歩数、距離、エネルギー、ワークアウト、リング、睡眠、安静時心拍数を読み取ります。動画はこのデバイスで作成し、何もアップロードしません。|걸음, 거리, 에너지, 운동, 링, 수면, 안정 시 심박수를 읽습니다. 동영상은 이 기기에서 만들며 아무것도 업로드하지 않습니다.|Der Rückblick liest Schritte, Strecke, Energie, Trainings, Ringe, Schlaf und Ruhepuls. Das Video entsteht auf diesem Gerät, nichts wird hochgeladen.|Il riepilogo legge passi, distanza, energia, allenamenti, anelli, sonno e battito a riposo. Il video viene creato su questo dispositivo e nulla viene caricato.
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
    """
}

/// Workout kinds as the recap names them: close relatives share one name.
enum RecapSport: String, CaseIterable, Sendable {
    case walk, run, cycle, swim, hike, strength, yoga, cardio, dance, racket, ball, other

    init(activity: UInt) {
        switch HKWorkoutActivityType(rawValue: activity) {
        case .walking, .wheelchairWalkPace: self = .walk
        case .running, .wheelchairRunPace, .trackAndField: self = .run
        case .cycling, .handCycling: self = .cycle
        case .swimming, .waterFitness, .waterPolo: self = .swim
        case .hiking, .climbing: self = .hike
        case .functionalStrengthTraining, .traditionalStrengthTraining, .coreTraining: self = .strength
        case .yoga, .pilates, .flexibility, .mindAndBody, .taiChi, .barre, .cooldown, .preparationAndRecovery: self = .yoga
        case .highIntensityIntervalTraining, .elliptical, .rowing, .stairClimbing, .stairs, .stepTraining, .mixedCardio, .jumpRope, .crossTraining: self = .cardio
        case .cardioDance, .socialDance, .danceInspiredTraining: self = .dance
        case .tennis, .tableTennis, .badminton, .squash, .racquetball, .pickleball: self = .racket
        case .soccer, .basketball, .volleyball, .baseball, .americanFootball, .australianFootball, .rugby, .handball, .softball: self = .ball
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
