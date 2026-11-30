extends Node
## Tiny localization service. We load one JSON dictionary per locale, turn each
## into a Translation, and let the rest of the game ask for keys or inline text.

signal language_changed(locale: String)

const LOCALES: Array[String] = ["en", "ja"]
const TRANSLATIONS_PATH := "res://localization/"

var language: String = "en"

func _ready() -> void:
	_load_translations()
	set_language(language)

## Read en.json, ja.json, and friends into TranslationServer. Missing files are
## skipped so a half-translated build still boots.
func _load_translations() -> void:
	for locale in LOCALES:
		var path := TRANSLATIONS_PATH + locale + ".json"
		if not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		file.close()
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		var translation := Translation.new()
		translation.locale = locale
		for key in parsed:
			translation.add_message(str(key), str(parsed[key]))
		TranslationServer.add_translation(translation)

## Switch locale and let listeners refresh any text they own.
func set_language(locale: String) -> void:
	if locale not in LOCALES:
		locale = "en"
	language = locale
	TranslationServer.set_locale(locale)
	language_changed.emit(locale)

## Look up a translation key, falling back to caller-provided text when the key
## is missing or untranslated.
func t(key: StringName, fallback: String = "") -> String:
	if key.is_empty():
		return fallback
	var translated := TranslationServer.translate(String(key))
	if translated == String(key) or translated.is_empty():
		return fallback
	return translated

## Inline translations used by barks and dialogue. Prefer the current language,
## then English, then any non-empty value so something always appears.
func translate_dict(translations: Dictionary) -> String:
	if translations.is_empty():
		return ""
	var text := str(translations.get(language, ""))
	if text.is_empty():
		text = str(translations.get("en", ""))
	if text.is_empty():
		for value in translations.values():
			text = str(value)
			if not text.is_empty():
				break
	return text
