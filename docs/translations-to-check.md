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
| Arabic | Torch المصباح here, الفلاش on the older screens; threads خيوط here, سلاسل there; Heading البوصلة; units in Latin letters next to older Arabic units |

## Wrong words in the older tables

These were there before and were not changed. They are in `LocalizationManager.swift`.

- Hindi: Bearing असर ("effect"), Batt लड़ाई ("fight"), Temp अस्थायी ("temporary"), On पर ("on top of"), live जीना ("to live"), Torch मशाल ("burning torch"), Device युक्ति, Memory स्मृति.
- Compass page: Bearing is a machine part in Arabic (المحمل), "carrying a load" in Bengali (ভারবহন). Heading is a headline in Hindi (शीर्षक), Bengali (শিরোনাম) and Urdu (سرخی).
- Hindi, Bengali and Urdu: Free Bytes is "free of charge" (मुफ़्त, বিনামূল্যে, مفت).
- German: "Level" for the battery charge is English (Ladestand would be clearer). Chinese: Level on the torch page is 电量 ("battery charge").
- Bengali: live বাস ("bus"), Denied অস্বীকার করেছে ("has refused").
