extends RefCounted
## Translate an authored display template before filling in values.


static func line(source: String) -> String:
	return String(TranslationServer.translate(source))
