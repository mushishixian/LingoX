import 'package:web/web.dart' as web;

String crashOsVersion() {
  try {
    return web.window.navigator.userAgent;
  } catch (_) {
    return '';
  }
}
