# Translations to check

The Toolbox, Show-Off, AR, LED Sign and sensor page texts were translated on 2026-12-31 without a native speaker. These are the choices that were uncertain. Change a text in `iPhoneSensors/iPhoneSensors/Resources/Screens.xcstrings`; the English text is the key.

## All languages

- **Apple's own names** were written from memory and not compared with iOS in that language: Look Around, Flyover, Spoken Content, Personal Voice, Live Text, Enhanced and Premium voices, Novelty voices, Camera Control, Low Data Mode, Motion & Fitness, Precise Location.
- **Wired** memory, **PROXY** (a stand-in for a value iOS doesn't give), **constituent** camera.
- **Heading, course and bearing** are not always the same words as on the older screens.
- Short state labels: **WALK, RUN, STAT, UNK**. Names of the rides.
- **LED Sign effects** (Letterpress, Kinetic type, Split-flap, Emboss, Puffy 3D, Outline stack, Retro LED) are free translations. Hindi, Bengali and Urdu write some of them by sound.
- **Parts of speech** on the Natural Language page (Determiner, Particle, Classifier) in Hindi, Bengali, Urdu and Thai.

## By language

| Language | Uncertain |
|---|---|
| German | Thermal "Wärme"; Ride "Antreiben"; DOWN/UP not translated; PIN "MARKE"; ASK "OFFEN"; NOT WALKING "KEINE SCHRITTE"; Magnitude "BETRAG" |
| French | Wired "Résidente"; STAT "IMMO"; RUN "JOGGING"; Magnitude "NORME"; state words are feminine |
| Spanish | PITCH/ROLL/YAW not translated; PROXY "SUSTITUTO"; TO FULL "PARA COMPLETAR"; Magnitude "MÓDULO" |
| Portuguese | "IA" for AI everywhere; map mode Heading "Bússola"; OVER "SUPERAQ." |
| Italian | OVER "ECCESSO"; PROXY "INDIRETTO"; DAYS HIT GOAL "GIORNI A SEGNO" |
| Russian | DOWN/UP "ЗАГРУЗКА/ОТДАЧА"; MASTER ARM; Enhanced and Premium not translated; Magnitude "МОДУЛЬ" |
| Chinese | Wired 联动; Qibla 朝拜方向 |
| Japanese | SESS 今回; Wired 固定 |
| Korean | PROXY 대체값; NET 순증감; PITCH/ROLL/YAW not translated |
| Thai | Wired ตรึงไว้; INPUT ไฟเข้า; BARO not translated |
| Hindi | FLIGHTS सीढ़ियाँ; PROXY अनुमानित; Spoken Content; Lean Mass; Magnitude परिमाण |
| Bengali | Purgeable; While Using; water জল or পানি; Magnitude মান; RAW "র ডেটা" |
| Urdu | PROXY متبادل; FLYOVER فضائی چکر; the arrow "→" inside right-to-left text |
| Arabic | Torch المصباح; threads خيوط; Heading البوصلة; units in Latin letters next to older Arabic units |

## Older tables (`LocalizationManager.swift`)

About 400 older texts were corrected on 2027-01-01, also without a native speaker. These corrections were a choice between several words, so check them first:

| Language | Chosen, and what it means |
|---|---|
| Hindi | Bearing दिशा कोण; Confidence विश्वसनीयता; Declination दिक्पात; Flights climbed चढ़ी गई सीढ़ियाँ ("stairs climbed", but it counts floors); Environment परिवेश; Orientation स्क्रीन की दिशा |
| Bengali | Confidence নিশ্চয়তা; Declination বিচ্যুতি; Flights climbed সিঁড়ি চড়া; raw র; Target this reading এই রিডিংকে গন্তব্য করুন |
| Urdu | Peak بلند ترین; Confidence اعتماد; Declination انحراف; Variants انداز ("styles"); Thermal steps زینے; Environment ماحول |
| Arabic | Attitude الوضعية; Magnitude المقدار; East on the compass is the letter ق, because ش is North |
| German | Battery level Ladestand; torch level Stufe; theme Erscheinungsbild; Magnitude Betrag |
| Italian | Heading Direzione instead of Rotta, which stays for Course; Magnitude Intensità |
| Russian | Floors climbed and descended Этажей Вверх/Вниз; Solo Ambient Соло Окружающий was not changed |
| Korean | Permission 허용됨, 허용되지 않음, 권한 없음; recording sensor data 기록 (녹화 is video) |
| Japanese | Recording sensor data 記録 (録画 is video); Authorization 認可 was kept |
| Chinese | Torch level 亮度; recording is 录制 everywhere; 记录 may be better for sensor data |
| Thai | Yaw หัน and Pitch ก้มเงย, as on the newer screens; Lean Mass มวลไร้ไขมัน |

Not changed, but doubtful:

- Bengali: steps are ধাপ ("stage") on most screens and পদক্ষেপ on some. The title of the first page translates the app name (সমস্ত সেন্সর).
- Urdu: Course is کورس ("course of study"); the compass page also says سمتِ حرکت.
- Korean: Inches of mercury 인치 수은; 수은주인치 is more usual.
- Arabic: Carrier is الشبكة or شركة الاتصالات.
