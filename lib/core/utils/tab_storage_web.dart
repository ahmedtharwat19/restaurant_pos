import 'dart:js_interop';

@JS('window.sessionStorage.getItem')
external JSString? _sessionGet(String key);

@JS('window.sessionStorage.setItem')
external void _sessionSet(String key, String value);

String? getTabSession(String key) {
  try {
    return _sessionGet(key)?.toDart;
  } catch (_) {
    return null;
  }
}

void setTabSession(String key, String value) {
  try {
    _sessionSet(key, value);
  } catch (_) {}
}
