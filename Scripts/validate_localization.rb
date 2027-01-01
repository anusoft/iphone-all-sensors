#!/usr/bin/env ruby
# frozen_string_literal: true

require "set"
require "json"

ROOT = File.expand_path("..", __dir__)
LOCALIZATION_PATH = File.join(ROOT, "iPhoneSensors", "iPhoneSensors", "Services", "LocalizationManager.swift")
STRING_CATALOG_PATH = File.join(ROOT, "iPhoneSensors", "iPhoneSensors", "Resources", "Localizable.xcstrings")
SENSOR_ID_PATH = File.join(ROOT, "iPhoneSensors", "iPhoneSensors", "Models", "Logging", "SensorID.swift")
APP_SOURCE_ROOT = File.join(ROOT, "iPhoneSensors", "iPhoneSensors")
SHOW_OFF_SOURCE_ROOT = File.join(APP_SOURCE_ROOT, "Views", "ShowOff")

SCREENS_CATALOG_PATH = File.join(APP_SOURCE_ROOT, "Resources", "Screens.xcstrings")

# Unit symbols (km/h, dBm, µT, MB…) are the same in every language on these screens, so they
# stay inside the text. Only the "embeds display units" check skips the files: their words are
# checked like everywhere else, and what goes through `L`, `LF` and `LS` against Screens.xcstrings.
UNIT_SYMBOLS_IN_TEXT_PATHS = [
  "Views/Toolbox/AIToolboxView.swift",
  "Views/Toolbox/BluetoothToolboxView.swift",
  "Views/Toolbox/CameraToolboxView.swift",
  "Views/Toolbox/NetworkToolboxView.swift",
  "Views/Toolbox/NFCToolboxView.swift",
  "Views/Toolbox/AIModelsView.swift",
  "Views/Toolbox/AIPipelinesView.swift",
  "Views/Toolbox/AIProfileViews.swift",
  "Views/Toolbox/NetworkAdvancedToolsView.swift",
  "Views/Toolbox/SpeechTranslateView.swift",
  "Views/Toolbox/ToolboxHubView.swift",
  "Views/ShowOff/ARDisplays.swift",
  "Views/ShowOff/ARSensorSuite.swift",
  "Views/ShowOff/AccelerationHUD.swift",
  "Views/ShowOff/CockpitHUD.swift",
  "Views/ShowOff/ControlScale.swift",
  "Views/ShowOff/GPSActivity.swift",
  "Views/ShowOff/MagneticMap.swift",
  "Views/ShowOff/MagneticScan.swift",
  "Views/ShowOff/MotionLibrary.swift",
  "Views/ShowOff/MotionModel.swift",
  "Views/ShowOff/NavigationTarget.swift",
  "Views/ShowOff/RideCockpits.swift",
  "Views/ShowOff/RideController.swift",
  "Views/ShowOff/SceneAssets.swift",
  "Views/ShowOff/SolarFlight.swift",
  "Views/ShowOff/SOUnits.swift"
].map { |relative| File.join(APP_SOURCE_ROOT, relative) }.freeze

def unit_symbols_in_text?(path)
  UNIT_SYMBOLS_IN_TEXT_PATHS.include?(path)
end

SOURCE_USED_DYNAMIC_KEYS = %w[
  theme.system theme.light theme.dark
  network.wifi network.cellular network.ethernet network.other network.disconnected network.unknown
  category.motion category.location category.environment category.system category.connectivity category.camera category.health
  logger.format.sqlite logger.format.jsonl logger.format.csv logger.interval.everySample
  barometer.trend.rising barometer.trend.falling barometer.trend.stable
  barometer.weather.improving barometer.weather.storm barometer.weather.stable
  location.authorization.notDetermined location.authorization.restricted location.authorization.denied
  location.authorization.always location.authorization.whenInUse location.authorization.unknown
  geo.fix.quality.excellent geo.fix.quality.good geo.fix.quality.fair geo.fix.quality.poor
].freeze

LANGUAGES = %w[hindi bengali urdu thai chinese japanese korean spanish french german portuguese arabic italian russian].freeze
APP_LANGUAGE_CODES = %w[en hi bn ur th zh ja ko es fr de pt ar it ru].freeze
ALL_LANGUAGES = (["english"] + LANGUAGES).freeze
NON_CJK_LANGUAGES = %w[english hindi bengali urdu thai spanish french german portuguese arabic italian russian].freeze
APP_INTENT_METADATA_KEYS = [
  "Sensor",
  "Accelerometer",
  "Gyroscope",
  "Magnetometer",
  "GPS",
  "Compass",
  "Barometer",
  "Battery",
  "Get Sensor Reading",
  "Get the current value of a specific sensor.",
  "Start Sensor Recording",
  "Start recording data from a sensor.",
  "Stop Sensor Recording",
  "Stop the active sensor logging session.",
  "Export Sensor Data",
  "Export a snapshot of all current sensor readings as a CSV file.",
  "Open All Sensors and keep it in the foreground, then try again.",
  "Could not write the export file. Check available storage and try again.",
  "Start Sensor Logging Session",
  "Begin a new sensor logging session.",
  "Stop Sensor Logging Session",
  "End the current sensor logging session.",
  "Start sensor recording in ${applicationName}",
  "Start logging sensors in ${applicationName}",
  "Start Recording",
  "Stop sensor recording in ${applicationName}",
  "Stop logging sensors in ${applicationName}",
  "Stop Recording"
].freeze

SOURCE_EQUAL_PLACEHOLDER_KEYS = %w[
  network.ssid
  sensor.camera.snapshot
  sensor.connectivity.bluetoothScan
  sensor.connectivity.bluetoothState
  sensor.connectivity.cellular
  sensor.connectivity.network
  sensor.environment.audio
  sensor.environment.brightness
  sensor.environment.proximity
  sensor.environment.torch
  sensor.health.metric
  sensor.location.heading
  sensor.motion.accelerometer
  sensor.motion.activity
  sensor.motion.altimeter
  sensor.motion.deviceMotion
  sensor.motion.gyroscope
  sensor.motion.magnetometer
  sensor.motion.pedometer
  sensor.system.battery
  sensor.system.disk
  sensor.system.lowPower
  sensor.system.orientation
  sensor.system.thermal
  sensor.system.uptime
].freeze

APP_UI_LITERAL_ALLOWLIST = [
  /^$/,
  /^→$/,
  /^[A-Z]$/,
  /^[WXYZ]$/,
  /^[XYZ]$/,
  /^[0-9 .:%+\-\/°∞,]+$/,
  /^CSV$/,
  /^JSON$/,
  /^SQLite$/,
  /^GPS$/,
  /^WiFi$/,
  /^Bluetooth$/,
  /^HealthKit$/,
  /^All Sensors$/,
  /^BPM$/,
  /^HRV$/,
  /^SpO₂$/,
  /^kPa$/,
  # Symbols and HTTP methods on the Toolbox and Show-Off screens.
  /^[0-9. ]*(?:dBm|ms|m|s|g|B)$/,
  /^V\/S$/,
  /^a×4$/,
  /^(?:GET|HEAD)$/
].freeze

source = File.read(LOCALIZATION_PATH, encoding: "UTF-8")

# Each group of strings is either one dictionary literal keyed by language
# (`static let name: [AppLanguage: …] = [`) or a struct with one private table per
# language (`struct NameTable { … private static let thai: … }`), which compiles faster.
# Both become { "thai" => "<the lines of that table>", … }.
def inline_tables(source, name)
  body = source[/^    static let #{name}: \[AppLanguage: \[String: String\]\] = \[\n(.*?)\n    \]\n/m, 1]
  abort "Could not parse Translations.#{name}" unless body
  tables = body.scan(/^        \.(\w+): \[\n(.*?)\n        \]/m).to_h
  abort "Could not parse the languages of Translations.#{name}" if tables.empty?
  tables
end

def struct_tables(source, name, builder: nil)
  body = source[/^    struct #{name} \{\n(.*?)\n    \}\n/m, 1]
  abort "Could not parse Translations.#{name}" unless body
  opening = builder ? "#{builder}([" : "["
  tables = body.scan(/^        private static let (\w+): \[String: String\] = #{Regexp.escape(opening)}\n(.*?)\n        \]/m).to_h
  missing = ALL_LANGUAGES - tables.keys
  abort "Could not parse Translations.#{name}: #{missing.join(', ')}" unless missing.empty?
  tables
end

# The oldest tables sit directly in `Translations`, so they are not `private`.
def main_tables(source)
  tables = source.scan(/^ *static let (\w+): \[String: String\] = \[\n(.*?)\n    \]$/m).to_h
  missing = ALL_LANGUAGES - tables.keys
  abort "Could not parse the main table: #{missing.join(', ')}" unless missing.empty?
  tables
end

SCREENS = JSON.parse(File.read(SCREENS_CATALOG_PATH, encoding: "UTF-8")).fetch("strings")

MAIN_TABLES = main_tables(source)
EXTRAS_TABLES = struct_tables(source, "ExtrasTable")
SCREENSHOT_TABLES = struct_tables(source, "ScreenshotExtrasTable")
SHOW_OFF_VARIANT_TABLES = struct_tables(source, "ShowOffVariantExtrasTable", builder: "showOffVariantTable")
SHOW_OFF_TABLES = struct_tables(source, "ShowOffExtrasTable", builder: "showOffTable")
AR_TABLES = inline_tables(source, "arExtras")
COPY_KIT_TABLES = inline_tables(source, "copyKitExtras")

SHOW_OFF_ENTRY = /^\s*\("([^"]+)",\s*"((?:\\.|[^"])*)",\s*"((?:\\.|[^"])*)",\s*\[([^\]]*)\]\),/
show_off_entries = SHOW_OFF_TABLES.fetch("english").scan(SHOW_OFF_ENTRY)
show_off_variant_indexes = show_off_entries.each_with_object({}) do |(id, _title, _short, variants), acc|
  acc[id] = variants.scan(/"(?:\\.|[^"])*"/).each_index.to_a
end

SHOW_OFF_LITERAL_ALLOWLIST = [
  /^[A-Z]$/,
  /^[XYZ] TURNS$/,
  /^\\\(.*\)$/,
  /^[CG]\(.*\)$/,
  /^\(.*\)$/,
  /^[0-9 .:%+\-\/A-ZHzmskp]+$/,
  /^ [A-Za-z\/]+$/,
  /^g$/,
  /^m$/,
  /^C\\\(.*\)$/,
  /^AB:CD:/,
  /^21\.4225/,
  /^HH:MM:SS$/,
  /^P \(kPa\)$/,
  /^ALT Δm?$/,
  /^\|B\|$/,
  /^T0$/,
  /^PDOP$/,
  /^SATS$/,
  /^H\.ACC$/,
  /^V\.ACC$/,
  /^G[xyz]$/,
  /^SR$/,
  /^CH$/,
  /^MAJ$/,
  /^UUID$/,
  /^BRG:/,
  /^RNG:/,
  /^SWP:/,
  /^ACC ±/,
  /^FLR ·/,
  /^\d+°[EW]$/,
  /^-?\d+ h$/,
].freeze

# Labels that read like English in the Show-Off table are translated in Screens.xcstrings.
SHOW_OFF_SOURCE_EQUAL_VALUE_ALLOWLIST = [
  /^RMS Δ$/,
  /^\|B\| μT$/,
  /^FIX · ISO 8601$/
].freeze

def show_off_literal_allowed?(literal)
  SHOW_OFF_LITERAL_ALLOWLIST.any? { |pattern| literal.match?(pattern) }
end

def show_off_source_equal_value_allowed?(literal)
  SHOW_OFF_SOURCE_EQUAL_VALUE_ALLOWLIST.any? { |pattern| literal.match?(pattern) }
end

def app_ui_literal_allowed?(literal)
  visible_literal = text_outside_swift_interpolation(literal)
  APP_UI_LITERAL_ALLOWLIST.any? { |pattern| literal.match?(pattern) || visible_literal.match?(pattern) }
end

def table_entries(body)
  (body || "").scan(/^\s*"([^"]+)"\s*:\s*"((?:\\.|[^"])*)"/).to_h
end

def swift_unescaped(literal)
  literal.gsub(/\\(?:u\{(\h+)\}|(.))/) do
    code = Regexp.last_match(1)
    code ? [code.hex].pack("U") : { "n" => "\n", "t" => "\t", "r" => "\r" }.fetch(Regexp.last_match(2), Regexp.last_match(2))
  end
end

def text_outside_swift_interpolation(literal)
  output = +""
  index = 0
  while index < literal.length
    if literal[index, 2] == "\\("
      depth = 1
      index += 2
      while index < literal.length && depth.positive?
        char = literal[index]
        if char == "("
          depth += 1
        elsif char == ")"
          depth -= 1
        end
        index += 1
      end
    else
      output << literal[index]
      index += 1
    end
  end
  output
end

def show_off_literal_translatable?(literal)
  visible_literal = text_outside_swift_interpolation(literal)
  visible_literal.match?(/[A-Za-z]/) && !show_off_literal_allowed?(literal) && !show_off_literal_allowed?(visible_literal)
end

def show_off_variant_literals
  literals = Set.new
  Dir.glob(File.join(SHOW_OFF_SOURCE_ROOT, "ShowOffVariants_*.swift")).sort.each do |path|
    text = File.read(path, encoding: "UTF-8")
    [
      /SOLabel\(text:\s*"((?:\\.|[^"])*)"/,
      /SOAnno\(text:\s*"((?:\\.|[^"])*)"/,
      /\.init\(label:\s*"((?:\\.|[^"])*)"/,
      /SORadialGauge\([^\n]*label:\s*"((?:\\.|[^"])*)"/,
      /SOTextLabel\("((?:\\.|[^"])*)"\)/,
      /SOFormattedLabel\(format:\s*"((?:\\.|[^"])*)"/,
      /SOFormattedText\("((?:\\.|[^"])*)"/,
      /SOFormattedTextLabel\(format:\s*"((?:\\.|[^"])*)"/
    ].each do |pattern|
      text.scan(pattern) do |match|
        literal = match.first
        next unless show_off_literal_translatable?(literal)

        literals << literal
      end
    end
  end
  literals
end

def unlocalized_show_off_text_literals
  literals = Set.new
  Dir.glob(File.join(SHOW_OFF_SOURCE_ROOT, "ShowOffVariants_*.swift")).sort.each do |path|
    File.read(path, encoding: "UTF-8").scan(/(?<![A-Za-z])Text\("((?:\\.|[^"])*)"/) do |match|
      literal = match.first
      next unless show_off_literal_translatable?(literal)

      literals << literal
    end
  end
  literals
end

# The older Show-Off screens hand plain English to `SOText`, which looks in the Show-Off
# table first and then in Screens.xcstrings. Everything in these files that has words must be
# in one of them, except what is never shown (formats, identifiers) or is the same everywhere.
SHOW_OFF_NOT_TRANSLATED = [
  /^(?:HH:mm|HH:mm:ss|EEEEE|EEEdMMM|mapPage|hourglass|location|track|hi|N\/A)$/, # not shown
  /^(?:gpsmap|com\.allsensors|magaccuracy|activity|network|compass|lens|detail|label|value|unit)\./,
  /^(?:walk|run|cycl|bicycle|station)$/, # compared with the activity state
  /^(?:IPv4|IPv6|DNS|DD|DMS|UUID|SSID|SR|CH|MAJ|GPS|LAT|LON|TrueDepth|G[xyz]|RMS Δ)$/,
  /^(?:H:MM:SS|M:SS|FIX · ISO 8601)$/,
  /^OK · /
].freeze

def show_off_untranslated_literals(translated)
  literals = Set.new
  Dir.glob(File.join(SHOW_OFF_SOURCE_ROOT, "ShowOffVariants_*.swift")).sort.each do |path|
    File.foreach(path, encoding: "UTF-8").with_index(1) do |line, number|
      next if line.match?(%r{^\s*//})

      line.sub(%r{\s//\s.*}, "").scan(/(.*?)#{SWIFT_LITERAL}/) do |before, literal|
        next if before.match?(/(?<![A-Za-z])LF?\($|(?:systemName|systemImage|icon|sensor|identifier|meaning): ?$|String\(format: ?$|\bt\($/)
        next if literal.match?(/\A[a-z0-9]+(?:\.[a-z0-9]+)+\z/) || SHOW_OFF_NOT_TRANSLATED.any? { |pattern| literal.match?(pattern) }

        words = text_outside_swift_interpolation(literal).gsub(/%[-+#0]*\d*(?:\.\d+)?l*[a-zA-Z@]/, "")
        next unless words.match?(/[A-Za-z]{2}/)
        next if words.scan(/[A-Za-z]{2,}/).all? { |word| %w[dBm Hz ms Wi Fi].include?(word) }
        next if translated.call(swift_unescaped(literal))

        literals << "#{File.basename(path)}:#{number}: #{literal}"
      end
    end
  end
  literals
end

def app_ui_literal_translatable?(literal)
  visible_literal = text_outside_swift_interpolation(literal)
  visible_literal.match?(/[A-Za-z]/) && !app_ui_literal_allowed?(literal)
end

def unlocalized_app_ui_text_literals
  literals = Set.new
  roots = [File.join(APP_SOURCE_ROOT, "App"), File.join(APP_SOURCE_ROOT, "Views")]
  roots.each do |root|
    Dir.glob(File.join(root, "**", "*.swift")).sort.each do |path|
      next if path.include?(File.join("Views", "ShowOff", "ShowOffVariants_"))

      text = File.read(path, encoding: "UTF-8")
      patterns = [
        /\b(?:Text|Label|Button|Picker|Section|Toggle|Menu|Link|TextField|ShareLink|ContentUnavailableView)\(\s*"((?:\\.|[^"])*)"/,
        /\b(?:navigationTitle|confirmationDialog|alert|help|accessibilityLabel|accessibilityHint)\(\s*"((?:\\.|[^"])*)"/,
        /\b(?:DataRow|SensorCard|CircularGauge|GaugeView|ProgressCard|MetricPill|QuickActionTile|CategoryGlyphTile|EmptyStatePanel)\([^\n]*\b(?:title|label|text|message|subtitle):\s*"((?:\.|[^"])*)"/,
        /\b(?:DataRow|SensorCard|CircularGauge|GaugeView|ProgressCard|MetricPill|QuickActionTile|CategoryGlyphTile|EmptyStatePanel)\([^\n]*\bvalue:\s*"((?:\.|[^"])*)"/,
        /\b(?:HeroHeader|HeroStatTile|HeroMiniStat|HeroSectionTitle|HeroRing)\([^\n]*\b(?:eyebrow|title|subtitle|trend|centerBottom|text):\s*"((?:\\.|[^"])*)"/,
        /HeroLoggerRow\(name:\s*"((?:\\.|[^"])*)"/
      ]

      patterns.each do |pattern|
        text.scan(pattern) do |match|
          literal = match.first
          literals << "#{path.sub(ROOT + '/', '')}: #{literal}" if app_ui_literal_translatable?(literal)
        end
      end
    end
  end
  literals
end

def unlocalized_runtime_service_values
  offenders = Set.new
  roots = [File.join(APP_SOURCE_ROOT, "App"), File.join(APP_SOURCE_ROOT, "Views")]
  raw_service_patterns = {
    /\bvalue:\s*[^,\n]*\.authorizationDescription\b/ => "authorizationDescription",
    /Text\(point\.networkType\)/ => "point.networkType",
    /Text\(motion\.activityState(?:\.[^)]*)?\)/ => "motion.activityState",
    /Text\(conn\.networkType(?:\.[^)]*)?\)/ => "conn.networkType",
    /\bvalue:\s*conn\.networkType\b/ => "conn.networkType value"
  }
  roots.each do |root|
    Dir.glob(File.join(root, "**", "*.swift")).sort.each do |path|
      next if path.include?(File.join("Views", "Screenshots"))

      text = File.read(path, encoding: "UTF-8")
      raw_service_patterns.each do |pattern, label|
        text.scan(pattern) do
          offenders << "#{path.sub(ROOT + "/", "")}: #{label}"
        end
      end
    end
  end
  source_defaults = File.read(File.join(APP_SOURCE_ROOT, "Services", "MotionSensorManager.swift"), encoding: "UTF-8")
  if source_defaults.match?(/activityState:\s*String\s*=\s*"Unknown"/)
    offenders << "Services/MotionSensorManager.swift: activityState"
  end
  offenders
end

def format_literal_embeds_unit?(literal)
  visible = literal
    .gsub(/%%/, "")
    .gsub(/%[-+#0 ]*(?:\*|\d+)?(?:\.(?:\*|\d+))?(?:hh|h|ll|l|L|z|j|t)?[A-Za-z@]/, "")
  visible.match?(/[A-Za-zµ]/)
end

def unlocalized_display_unit_values
  offenders = Set.new
  roots = [File.join(APP_SOURCE_ROOT, "App"), File.join(APP_SOURCE_ROOT, "Views")]
  roots.each do |root|
    Dir.glob(File.join(root, "**", "*.swift")).sort.each do |path|
      next if path.include?(File.join("Views", "ShowOff", "ShowOffVariants_"))
      next if path.include?(File.join("Views", "Screenshots"))
      next if unit_symbols_in_text?(path)

      relative_path = path.sub(ROOT + "/", "")
      File.readlines(path, encoding: "UTF-8").each_with_index do |line, index|
        line.scan(/String\(format:\s*"((?:\.|[^"])*)"/) do |match|
          if format_literal_embeds_unit?(match.first)
            offenders << "#{relative_path}:#{index + 1}: String(format:) embeds display unit text"
          end
        end
        if line.match?(/\b(?:CircularGauge|ThreeAxisView|SensorChartView|SingleValueChartView)\([^\n]*\bunit:\s*"(?!°")[^"]*[A-Za-zµ][^"]*"/)
          offenders << "#{relative_path}:#{index + 1}: component unit should use a localized unit key"
        end
        if line.match?(/Text\(".*String\(format:.*\)\s*[A-Za-zµ]+.*"\)/)
          offenders << "#{relative_path}:#{index + 1}: Text interpolation embeds display unit text"
        end
        line.scan(/"((?:\\.|[^"])*)"/) do |match|
          literal = match.first
          visible_literal = text_outside_swift_interpolation(literal)
          if literal.include?("\\(") && visible_literal.match?(/\b(?:KB|MB|GB|ms|bpm|br\/min|kcal|mmHg|kg|mbar|inHg|hPa|ft|rad\/s|µT|Hz|steps\/s|s\/m|m\/s)\b/)
            offenders << "#{relative_path}:#{index + 1}: string interpolation embeds display unit text"
          end
        end
      end
    end
  end
  offenders
end

def show_off_variant_entries(language)
  SHOW_OFF_VARIANT_TABLES.fetch(language).scan(/^\s*\("((?:\\.|[^"])*)",\s*"((?:\\.|[^"])*)"\),/)
end

def show_off_variant_source_equal_values(language)
  show_off_variant_entries(language)
    .select { |source_text, value| source_text == value && !SCREENS.key?(swift_unescaped(source_text)) && !show_off_source_equal_value_allowed?(source_text) }
    .map(&:first)
end

# "key: value" tables only, in the order `Translations.get` overrides them.
def merged_table_values(language)
  [MAIN_TABLES, SCREENSHOT_TABLES, EXTRAS_TABLES, COPY_KIT_TABLES, AR_TABLES]
    .map { |tables| table_entries(tables[language]) }
    .reduce(:merge)
end

def table_keys(language)
  keys = Set.new(merged_table_values(language).keys)
  SHOW_OFF_TABLES.fetch(language).scan(SHOW_OFF_ENTRY) do |id, _title, _short, variants|
    keys << "showoff.sensor.#{id}.title" << "showoff.sensor.#{id}.short"
    variants.scan(/"(?:\\.|[^"])*"/).each_index { |index| keys << "showoff.sensor.#{id}.variant.#{index}" }
  end
  # Filled in by `showOffTable(_:shortcuts:)`, which the compiler checks.
  keys << "showoff.3d.title" << "showoff.3d.models" << "showoff.3d.magneticMap"
  show_off_variant_entries(language).each { |text, _value| keys << "showoff.variant.#{show_off_key_for(text)}" }
  keys
end

used_keys = Set.new(SOURCE_USED_DYNAMIC_KEYS)
ENGLISH_KEYS = Set.new(merged_table_values("english").keys).freeze

Dir.glob(File.join(APP_SOURCE_ROOT, "**", "*.swift")).sort.each do |path|
  text = File.read(path, encoding: "UTF-8")
  text.scan(/(?:locManager|localization)\.t\("([^"]+)"\)/) do |match|
    key = match.first
    used_keys << key unless key.include?("\\(") || key.include?("+")
  end
  text.scan(/Translations\.get\("([^"]+)"/) { |match| used_keys << match.first unless match.first.include?("\\(") }
  # A key can also arrive in a variable or a default value, such as `startTitleKey = "logger.start"`.
  next if path == LOCALIZATION_PATH

  text.scan(/"([a-z]\w*(?:\.\w+)+)"/) { |match| used_keys << match.first if ENGLISH_KEYS.include?(match.first) }
end

File.read(SENSOR_ID_PATH, encoding: "UTF-8").scan(/case\s+\w+\s*=\s*"([^"]+)"/) do |match|
  used_keys << "sensor.#{match.first}"
end

show_off_variant_indexes.each_key do |id|
  used_keys << "showoff.sensor.#{id}.title"
  used_keys << "showoff.sensor.#{id}.short"
  show_off_variant_indexes.fetch(id, []).each do |index|
    used_keys << "showoff.sensor.#{id}.variant.#{index}"
  end
end

def show_off_key_for(text)
  text
    .gsub(/[^[:alnum:]]+/, "-")
    .downcase
    .gsub(/^-|-$/, "")
end

show_off_variant_literals.each do |literal|
  used_keys << "showoff.variant.#{show_off_key_for(literal)}"
end

failed = false

unless File.exist?(STRING_CATALOG_PATH)
  failed = true
  warn "Missing Localizable.xcstrings for App Intent metadata"
else
  catalog = JSON.parse(File.read(STRING_CATALOG_PATH, encoding: "UTF-8"))
  strings = catalog.fetch("strings", {})
  APP_INTENT_METADATA_KEYS.each do |key|
    localizations = strings.dig(key, "localizations") || {}
    missing_languages = APP_LANGUAGE_CODES.select do |language_code|
      value = localizations.dig(language_code, "stringUnit", "value")
      value.nil? || value.empty?
    end
    next if missing_languages.empty?

    failed = true
    warn "App Intent string catalog entry is missing localizations for #{key.inspect}: #{missing_languages.join(', ')}"
  end
end

LANGUAGES.each do |language|
  missing = (used_keys - table_keys(language)).to_a.sort
  next if missing.empty?

  failed = true
  warn "#{language} is missing localization keys:"
  warn missing.map { |key| "  #{key}" }.join("\n")
end

LANGUAGES.each do |language|
  untranslated = show_off_variant_source_equal_values(language).sort
  next if untranslated.empty?

  failed = true
  warn "#{language} has source-equal Show-Off variant translations:"
  warn untranslated.map { |literal| "  #{literal}" }.join("\n")
end

unlocalized_show_off_text = unlocalized_show_off_text_literals
unless unlocalized_show_off_text.empty?
  failed = true
  warn "Show-Off variant UI contains hard-coded translatable text:"
  warn unlocalized_show_off_text.to_a.sort.map { |literal| "  #{literal}" }.join("\n")
end

unlocalized_app_ui_text = unlocalized_app_ui_text_literals
unless unlocalized_app_ui_text.empty?
  failed = true
  warn "Runtime SwiftUI contains hard-coded translatable text:"
  warn unlocalized_app_ui_text.to_a.sort.map { |literal| "  #{literal}" }.join("\n")
end

unlocalized_service_values = unlocalized_runtime_service_values
unless unlocalized_service_values.empty?
  failed = true
  warn "Runtime SwiftUI renders raw service text that needs localization:"
  warn unlocalized_service_values.to_a.sort.map { |offender| "  #{offender}" }.join("\n")
end

unlocalized_unit_values = unlocalized_display_unit_values
unless unlocalized_unit_values.empty?
  failed = true
  warn "Runtime SwiftUI embeds display units instead of localized unit keys:"
  warn unlocalized_unit_values.to_a.sort.map { |offender| "  #{offender}" }.join("\n")
end

english_values = merged_table_values("english")
LANGUAGES.each do |language|
  values = merged_table_values(language)
  source_equal_placeholders = SOURCE_EQUAL_PLACEHOLDER_KEYS.select do |key|
    english_value = english_values[key]
    value = values[key]
    !english_value.nil? && value == english_value
  end
  next if source_equal_placeholders.empty?

  failed = true
  warn "#{language} has source-equal placeholder localizations:"
  warn source_equal_placeholders.map { |key| "  #{key}=#{values[key]}" }.join("\n")
end

# Screens.xcstrings: the texts that go through `L`, `LF` and `LS` (Services/ScreenText.swift).
SCREENS_PLACEHOLDER = /%(?:(\d+)\$)?([-+0#]*\d*(?:\.\d+)?l*[a-zA-Z@]|%)/
SWIFT_LITERAL = /"((?:\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\\[^(]|[^"\\\n])*)"/

def screens_placeholders(text)
  position = 0
  text.scan(SCREENS_PLACEHOLDER).map do |number, type|
    next "%" if type == "%"

    position += 1
    "#{number || position}#{type}"
  end.sort
end

# The values are passed in the English order. A text that swaps `%@` and `%.2f` without numbering them
# (`%2$@`) crashes when it is shown.
LANGUAGES.each do |language|
  other = merged_table_values(language).select do |key, value|
    english_values[key] && screens_placeholders(english_values[key]) != screens_placeholders(value)
  end
  other = other.to_a + show_off_variant_entries(language).to_a.reject { |text, value| screens_placeholders(text) == screens_placeholders(value) }
  next if other.empty?

  failed = true
  warn "#{language} has other placeholders, or the same in another order:"
  warn other.map { |key, value| "  #{key}=#{value}" }.join("\n")
end

# `L("\(count) devices")` is stored as "%lld devices". The type isn't visible in the source,
# so both are compared with a mark in place of each value.
def screens_shape(text)
  text.gsub("%%", "\u0001").gsub(SCREENS_PLACEHOLDER, "\u0000").gsub("%", "\u0001")
end

# The source and, on lines of their own, the code inside every `\(…)`, which can hold more texts.
def with_interpolated_code(text)
  inner = text.scan(SWIFT_LITERAL).flatten.flat_map { |literal| literal.scan(/\\\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)/) }.flatten
  inner = inner.select { |code| code.include?('"') }
  inner.empty? ? text : "#{text}\n#{with_interpolated_code(inner.join("\n"))}"
end

def screens_shape_of_literal(literal)
  shape = literal.gsub("%", "\u0001").gsub(/\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/, "\u0000")
  swift_unescaped(shape)
end

screens = SCREENS
screens_problems = []
screens.each do |key, entry|
  (APP_LANGUAGE_CODES - ["en"]).each do |code|
    value = entry.dig("localizations", code, "stringUnit", "value")
    if value.nil? || value.strip.empty?
      screens_problems << "#{code} is missing #{key.inspect}"
      next
    end
    screens_problems << "#{code} has other placeholders: #{key.inspect} -> #{value.inspect}" if screens_placeholders(key) != screens_placeholders(value)
    if key.start_with?(" ") != value.start_with?(" ") || key.end_with?(" ") != value.end_with?(" ")
      screens_problems << "#{code} loses the space at an end: #{key.inspect} -> #{value.inspect}"
    end
    if !%w[zh ja ko].include?(code) && value.match?(/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/)
      screens_problems << "#{code} is in another script: #{key.inspect} -> #{value.inspect}"
    end
  end
end

screens_shapes = screens.keys.to_set { |key| screens_shape(key) }
literals_in_source = Set.new
Dir.glob(File.join(APP_SOURCE_ROOT, "**", "*.swift")).sort.each do |path|
  next if path.end_with?("ScreenText.swift")

  text = with_interpolated_code(File.read(path, encoding: "UTF-8").gsub(%r{^\s*//.*$}, ""))
  name = File.basename(path)
  text.scan(/(?<![A-Za-z])(?:L|words)\(\s*#{SWIFT_LITERAL}(?:, meaning: "([^"]+)")?/) do |literal, meaning|
    shape = screens_shape_of_literal(literal)
    shape += " [#{meaning}]" if meaning
    literals_in_source << shape
    screens_problems << "#{name}: L(#{literal.inspect}) isn't in Screens.xcstrings" unless screens_shapes.include?(shape)
  end
  text.scan(/(?<![A-Za-z])LF\(\s*#{SWIFT_LITERAL}/) do |(literal)|
    literals_in_source << screens_shape(swift_unescaped(literal))
    screens_problems << "#{name}: LF(#{literal.inspect}) isn't in Screens.xcstrings" unless screens.key?(swift_unescaped(literal))
  end
  text.scan(SWIFT_LITERAL) { |(literal)| literals_in_source << screens_shape(swift_unescaped(literal)) }
end
# A renamed enum value or note would show up in English again without this.
screens.each_key do |key|
  screens_problems << "Screens.xcstrings: nothing uses #{key.inspect}" unless literals_in_source.include?(screens_shape(key))
end

show_off_texts = LANGUAGES.map { |language| show_off_variant_entries(language).to_set { |text, _| swift_unescaped(text).downcase } }
untranslated_show_off = show_off_untranslated_literals(lambda do |text|
  screens.key?(text) || show_off_texts.all? { |texts| texts.include?(text.downcase) }
end)
unless untranslated_show_off.empty?
  failed = true
  warn "Show-Off screens show text without a translation:"
  warn untranslated_show_off.to_a.map { |literal| "  #{literal}" }.join("\n")
end

unless screens_problems.empty?
  failed = true
  warn "Screens.xcstrings doesn't match the app (#{screens_problems.size}):"
  warn screens_problems.first(80).map { |problem| "  #{problem}" }.join("\n")
end

CJK = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/
NON_CJK_LANGUAGES.each do |language|
  mismatches = merged_table_values(language).select { |_key, value| value.match?(CJK) }.to_a
  mismatches += show_off_variant_entries(language).select { |_text, value| value.match?(CJK) }
  mismatches += SHOW_OFF_TABLES.fetch(language).scan(/"((?:\\.|[^"])*)"/).flatten
    .select { |value| value.match?(CJK) }.map { |value| ["showoff.table", value] }
  next if mismatches.empty?

  failed = true
  warn "#{language} contains CJK-script localization values:"
  warn mismatches.map { |key, value| "  #{key}=#{value}" }.join("\n")
end

exit 1 if failed

puts "Localization coverage OK"
